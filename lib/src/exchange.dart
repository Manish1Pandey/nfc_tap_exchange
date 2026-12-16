import 'dart:async';

import 'package:flutter/foundation.dart';

import 'connection.dart';
import 'content.dart';
import 'messages.g.dart';

/// Whether this phone can connect to another one by touch.
enum TapAvailability {
  /// Everything is on and supported.
  ready,

  /// iPhone: everything is on, but Apple needs the person to tap a button
  /// first. Call [TapExchange.start] from that button.
  readyOnRequest,

  /// NFC is switched off in Settings.
  nfcOff,

  /// Bluetooth is switched off.
  bluetoothOff,

  /// The phone has no NFC, or cannot act as an NFC card.
  unsupported,
}

/// One touch between two phones.
@immutable
class Touch {
  const Touch({required this.sessionId, required this.wasReader});

  /// One-time ID for this touch, identical on both phones.
  final Uint8List sessionId;

  /// True on the phone that read, false on the one that acted as the card.
  final bool wasReader;

  /// Six digits derived from [sessionId], for people to compare by eye.
  String get matchCode {
    final number = ByteData.sublistView(sessionId).getUint32(0) % 1000000;
    return number.toString().padLeft(6, '0');
  }
}

/// Connects two phones running the same app when they are held together.
class TapExchange {
  /// [serviceId] must be the same on both phones and unique to your app,
  /// for example `com.example.cards`.
  TapExchange({required this.serviceId}) {
    if (serviceId.isEmpty) {
      throw ArgumentError.value(serviceId, 'serviceId', 'must not be empty');
    }
  }

  final String serviceId;
  final _host = TapExchangeHostApi();
  final _touches = StreamController<Touch>.broadcast();
  final _connections = StreamController<TapConnection>.broadcast();
  final _failures = StreamController<String>.broadcast();
  final _linkReads = StreamController<void>.broadcast();
  Touch? _touch;
  TapConnection? _connection;

  /// Emits the moment the phones touch. Good for an animation and vibration.
  Stream<Touch> get touches => _touches.stream;

  /// Emits when the encrypted link is ready, usually a second or so later.
  Stream<TapConnection> get connections => _connections.stream;

  /// Emits the reason when a touch did not become a connection.
  Stream<String> get failures => _failures.stream;

  Future<TapAvailability> availability() async {
    final nfc = switch (await _host.getNfcState()) {
      NfcStateMessage.ready => TapAvailability.ready,
      NfcStateMessage.onRequest => TapAvailability.readyOnRequest,
      NfcStateMessage.turnedOff => TapAvailability.nfcOff,
      NfcStateMessage.noCardEmulation ||
      NfcStateMessage.unsupported => TapAvailability.unsupported,
    };
    final usable =
        nfc == TapAvailability.ready || nfc == TapAvailability.readyOnRequest;
    return usable && !await _host.isBluetoothOn()
        ? TapAvailability.bluetoothOff
        : nfc;
  }

  /// Asks for the Bluetooth permissions. Call before [start].
  Future<bool> requestPermissions() => _host.requestPermissions();

  /// Starts looking for another phone while the app is on screen. After each
  /// connection closes it looks for the next one, until [stop].
  ///
  /// On Android it may be called with Bluetooth off. Then only [setLink] works,
  /// and touching another phone with your app emits on [failures]. Call it again
  /// when Bluetooth is on.
  ///
  /// On iPhone this shows Apple's NFC sheet for one touch, with an Android phone.
  Future<void> start() async {
    TapExchangeFlutterApi.setUp(_Events(this));
    await _host.start(serviceId);
  }

  Future<void> stop() => _host.stop();

  /// Also offers [link] to phones that do not have your app, while [start] is
  /// active. They see a notification for it when the phones touch. Null stops.
  ///
  /// There is no approval step, so anyone who touches this phone gets the link:
  /// ask the person first. Works from Android phones only, because an iPhone app
  /// cannot act as an NFC card. See [contactLink].
  ///
  /// With [whenClosed] the link is also offered while your app is closed, as long
  /// as the phone is unlocked, until you call this again with null. It survives
  /// restarts. The phone vibrates when the link is read.
  Future<void> setLink(Uri? link, {bool whenClosed = false}) =>
      _host.setLink(link?.toString(), whenClosed && link != null);

  /// Emits when a phone has read the link from [setLink].
  Stream<void> get linkReads => _linkReads.stream;

  /// The open connection, if there is one.
  TapConnection? get connection => _connection;

  /// For phones without NFC: returns text to show as a QR code and waits up to
  /// five minutes for another phone to scan it. Then [touches] and
  /// [connections] emit as they do after a touch. Needs [requestPermissions].
  Future<String> createCode() {
    TapExchangeFlutterApi.setUp(_Events(this));
    return _host.createCode();
  }

  /// Connects to the phone showing [code], read from its QR code.
  Future<void> connectWithCode(String code) {
    TapExchangeFlutterApi.setUp(_Events(this));
    return _host.connectWithCode(code);
  }

  /// Stops waiting after [createCode], or ends the open connection.
  Future<void> cancel() => _host.disconnect();

  Future<void> dispose() async {
    await stop();
    TapExchangeFlutterApi.setUp(null);
    _connection?.handleClosed(null);
    _connection = null;
    await _touches.close();
    await _connections.close();
    await _failures.close();
    await _linkReads.close();
  }

  /// Opens the phone's "new contact" screen with [contact] filled in. The
  /// person decides whether to save it, so no contacts permission is needed.
  Future<void> saveContact(TapContact contact) => _host.saveContact(
    contact.name,
    contact.phones,
    contact.emails,
    contact.company,
    contact.website,
    contact.photo,
  );

  /// Keeps a received [file]: in Downloads on Android, or wherever the person
  /// chooses on iPhone. False if they cancel.
  Future<bool> saveFile(TapFile file) => _host.saveFile(
    file.file.path,
    file.name ?? file.file.uri.pathSegments.last,
  );

  /// Offers to save [wifi] on this phone. False if the phone cannot do it.
  Future<bool> saveWifi(TapWifi wifi) =>
      _host.saveWifi(wifi.ssid, wifi.password);
}

class _Events implements TapExchangeFlutterApi {
  _Events(this._tap);
  final TapExchange _tap;

  @override
  void onTouched(Uint8List sessionId, bool wasReader) {
    final touch = Touch(sessionId: sessionId, wasReader: wasReader);
    _tap._touch = touch;
    _tap._touches.add(touch);
  }

  @override
  void onConnected() {
    final connection = TapConnection(
      touch: _tap._touch!,
      transmit: _tap._host.send,
      disconnect: () => unawaited(_tap._host.disconnect()),
    );
    _tap._connection = connection;
    _tap._connections.add(connection);
  }

  @override
  void onLinkRead() => _tap._linkReads.add(null);

  @override
  void onMessage(Uint8List message) => _tap._connection?.handleMessage(message);

  @override
  void onDisconnected(String? error) {
    final connection = _tap._connection;
    _tap._connection = null;
    if (connection != null) {
      connection.handleClosed(error);
    } else if (error != null) {
      _tap._failures.add(error);
    }
  }
}
