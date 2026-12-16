import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'content.dart';
import 'exchange.dart';

/// Why an exchange could not finish.
class TapException implements Exception {
  const TapException(this.message, {this.declined = false});
  final String message;

  /// True if the other person said no.
  final bool declined;

  @override
  String toString() => 'TapException: $message';
}

/// What the other person is about to share, known before it is sent.
@immutable
class OfferedItem {
  const OfferedItem({
    required this.kind,
    required this.name,
    required this.size,
  });

  /// `contact`, `text`, `link`, `wifi`, `file` or `data`.
  final String kind;

  /// A file's name or a [TapData] type. Otherwise empty.
  final String name;

  /// Size in bytes.
  final int size;
}

/// An encrypted link to the phone that was touched.
///
/// Call [exchange] or [decline] once. Nothing is sent until both people have
/// chosen. Afterwards the link stays open for [send] and [messages] until
/// [close], for things like games or synced playback.
class TapConnection {
  @internal
  TapConnection({
    required this.touch,
    required this._transmit,
    required this._disconnect,
    Directory? receiveFolder,
  }) : _receiveFolder = receiveFolder ?? Directory.systemTemp {
    _offer.future.ignore();
    _peerDone.future.ignore();
    _received.future.ignore();
  }

  /// Largest single message for [send].
  static const maxMessageSize = 60 * 1024;

  /// Largest item that is not a file.
  static const maxItemSize = 4 * 1024 * 1024;
  static const _maxItems = 500;

  static const _choice = 1, _chunk = 2, _done = 3, _app = 4, _decline = 5;

  /// The touch that created this connection.
  final Touch touch;
  final Future<void> Function(Uint8List) _transmit;
  final void Function() _disconnect;
  final Directory _receiveFolder;

  final _offer = Completer<List<OfferedItem>>();
  final _received = Completer<List<TapContent>>();
  final _peerDone = Completer<void>();
  final _closed = Completer<String?>();
  final _messages = StreamController<Uint8List>();
  var _chosen = false;
  var _ended = false;
  var _receiving = false;

  // The other phone's items, as they arrive.
  var _expected = const <OfferedItem>[];
  final _items = <TapContent>[];
  final _early = <Uint8List>[];
  var _got = 0;
  var _itemGot = 0;
  BytesBuilder? _buffer;
  RandomAccessFile? _file;
  File? _path;
  Directory? _folder;
  void Function(double)? _onProgress;
  var _sentBytes = 0;
  var _sendTotal = 0;

  /// What the other person chose to share. Empty if they only want to receive.
  /// Fails with [TapException] if they decline or the link is lost.
  Future<List<OfferedItem>> get peerOffer => _offer.future;

  /// Messages the other app sent with [send].
  Stream<Uint8List> get messages => _messages.stream;

  /// Completes when the link ends, with a reason if it was not closed normally.
  Future<String?> get closed => _closed.future;

  /// Approves the exchange: shares [share] (nothing means "receive only") and
  /// returns what the other person shared. [onProgress] goes from 0 to 1.
  Future<List<TapContent>> exchange({
    List<TapContent> share = const [],
    void Function(double progress)? onProgress,
  }) async {
    _choose();
    _onProgress = onProgress;
    try {
      final outgoing = [for (final item in share) await _prepare(item)];
      if (outgoing.length > _maxItems) {
        throw const TapException('too many items at once');
      }
      _sendTotal = outgoing.fold(0, (sum, item) => sum + item.offer.size);
      await _write(
        _choice,
        utf8.encode(
          jsonEncode([
            for (final item in outgoing)
              [item.offer.kind, item.offer.name, item.offer.size],
          ]),
        ),
      );
      await _offer.future;
      _receiving = true;
      for (final data in _early) {
        _receive(data);
      }
      _early.clear();
      _finishIfComplete();

      Future<void> sendAll() async {
        for (final item in outgoing) {
          await for (final part in item.read()) {
            for (var i = 0; i < part.length; i += maxMessageSize) {
              final end = min(i + maxMessageSize, part.length);
              await _write(_chunk, Uint8List.sublistView(part, i, end));
              _sentBytes += end - i;
              _report();
            }
          }
        }
      }

      await Future.wait([sendAll(), _received.future], eagerError: true);
      await _write(_done, Uint8List(0));
      await _peerDone.future;
      return await _received.future;
    } on TapException {
      rethrow;
    } on Exception catch (e) {
      _fail(TapException('$e'));
      _disconnect();
      throw TapException('$e');
    }
  }

  /// Refuses. The other person sees that it was declined.
  Future<void> decline() async {
    _choose();
    try {
      await _write(_decline, Uint8List(0));
    } finally {
      close();
    }
  }

  /// Sends your app's own message, up to [maxMessageSize] bytes.
  Future<void> send(Uint8List message) {
    if (message.length > maxMessageSize) {
      throw ArgumentError('message is larger than $maxMessageSize bytes');
    }
    return _write(_app, message);
  }

  /// Ends the link.
  void close() => _disconnect();

  void _choose() {
    if (_chosen) throw StateError('exchange() or decline() was already called');
    _chosen = true;
  }

  Future<void> _write(int type, Uint8List body) async {
    if (_ended) throw const TapException('the phones are no longer connected');
    await _transmit(
      Uint8List(body.length + 1)
        ..[0] = type
        ..setAll(1, body),
    );
  }

  @internal
  void handleMessage(Uint8List message) {
    if (_ended || message.isEmpty) return;
    final body = Uint8List.sublistView(message, 1);
    try {
      switch (message[0]) {
        case _choice:
          _handleChoice(body);
        case _chunk:
          if (!_chosen || !_offer.isCompleted) {
            throw const FormatException('data too early');
          }
          // May arrive a moment before exchange() has seen the offer.
          if (_receiving) {
            _receive(body);
          } else {
            _early.add(body);
          }
        case _done:
          if (!_peerDone.isCompleted) _peerDone.complete();
        case _app:
          _messages.add(body);
        case _decline:
          _fail(
            const TapException('the other person declined', declined: true),
          );
        default:
          throw const FormatException('unknown message');
      }
    } on Exception catch (e) {
      _fail(TapException('bad data from the other phone: $e'));
      _disconnect();
    }
  }

  void _handleChoice(Uint8List body) {
    if (_offer.isCompleted) throw const FormatException('chose twice');
    final List<OfferedItem> offer;
    try {
      offer = [
        for (final item in jsonDecode(utf8.decode(body)) as List)
          OfferedItem(
            kind: (item as List)[0] as String,
            name: item[1] as String,
            size: item[2] as int,
          ),
      ];
    } on TypeError {
      throw const FormatException('broken offer');
    }
    if (offer.length > _maxItems) throw const FormatException('too many items');
    for (final item in offer) {
      if (item.size < 0 || (item.kind != 'file' && item.size > maxItemSize)) {
        throw const FormatException('bad item size');
      }
    }
    _expected = offer;
    _offer.complete(offer);
  }

  void _receive(Uint8List data) {
    _openNext();
    if (_items.length >= _expected.length) {
      throw const FormatException('more data than offered');
    }
    final item = _expected[_items.length];
    if (_itemGot + data.length > item.size) {
      throw const FormatException('more data than offered');
    }
    _file?.writeFromSync(data);
    _buffer?.add(data);
    _itemGot += data.length;
    _got += data.length;
    _report();
    _finishIfComplete();
  }

  void _openNext() {
    if (_file != null || _buffer != null) return;
    if (_items.length >= _expected.length) return;
    final item = _expected[_items.length];
    if (item.kind == 'file') {
      final folder = _folder ??= _receiveFolder.createTempSync('tap_exchange_');
      _path = File(
        '${folder.path}/${_items.length}_${safeFileName(item.name)}',
      );
      _file = _path!.openSync(mode: FileMode.write);
    } else {
      _buffer = BytesBuilder(copy: false);
    }
  }

  /// Closes the current item if it is whole, including empty ones that follow.
  void _finishIfComplete() {
    while (_items.length < _expected.length) {
      _openNext();
      final item = _expected[_items.length];
      if (_itemGot < item.size) return;
      if (_file case final file?) {
        file.closeSync();
        _items.add(TapFile(_path!, name: safeFileName(item.name)));
      } else {
        _items.add(decodeContent(item.kind, item.name, _buffer!.takeBytes()));
      }
      _file = null;
      _buffer = null;
      _itemGot = 0;
    }
    if (!_received.isCompleted) _received.complete(List.unmodifiable(_items));
  }

  void _report() {
    final total =
        _sendTotal + _expected.fold<int>(0, (sum, item) => sum + item.size);
    if (total > 0) _onProgress?.call((_sentBytes + _got) / total);
  }

  void _fail(TapException error) {
    for (final waiting in [_offer, _received, _peerDone]) {
      if (!waiting.isCompleted) waiting.completeError(error);
    }
    // Half a file is no use to anyone.
    if (_file case final file?) {
      file.closeSync();
      _file = null;
      _path?.deleteSync();
    }
  }

  @internal
  void handleClosed(String? error) {
    if (_ended) return;
    _ended = true;
    _fail(TapException(error ?? 'the link was closed'));
    _closed.complete(error);
    unawaited(_messages.close());
  }

  static Future<_Outgoing> _prepare(TapContent content) async {
    if (content is TapFile) {
      final name = content.name ?? content.file.uri.pathSegments.last;
      return _Outgoing(
        OfferedItem(
          kind: 'file',
          name: name,
          size: await content.file.length(),
        ),
        () => content.file.openRead().map(Uint8List.fromList),
      );
    }
    final bytes = encodeContent(content);
    if (bytes.length > maxItemSize) {
      throw const TapException('item is too large: share it as a file');
    }
    final kind = switch (content) {
      TapContact() => 'contact',
      TapText() => 'text',
      TapLink() => 'link',
      TapWifi() => 'wifi',
      TapData() => 'data',
      TapFile() => 'file',
    };
    return _Outgoing(
      OfferedItem(
        kind: kind,
        name: content is TapData ? content.type : '',
        size: bytes.length,
      ),
      () => Stream.value(bytes),
    );
  }
}

class _Outgoing {
  _Outgoing(this.offer, this.read);
  final OfferedItem offer;
  final Stream<Uint8List> Function() read;
}

/// The last part of [name] with anything unsafe for a file system replaced, so
/// the other phone cannot choose where a file is written.
@visibleForTesting
String safeFileName(String name) {
  var safe = name
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'[\x00-\x1f<>:"|?*]'), '_')
      .replaceFirst(RegExp(r'^\.+'), '');
  if (safe.length > 100) safe = safe.substring(safe.length - 100);
  return safe.isEmpty ? 'file' : safe;
}
