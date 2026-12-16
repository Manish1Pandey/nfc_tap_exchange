import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tap_exchange/tap_exchange.dart';

import 'garden.dart';
import 'glow.dart';

/// Everything from the touch to the finished exchange.
class ExchangePage extends StatefulWidget {
  const ExchangePage({
    super.key,
    required this.tap,
    required this.touch,
    required this.share,
  });

  final TapExchange tap;
  final Touch touch;
  final List<TapContent> share;

  @override
  State<ExchangePage> createState() => _ExchangePageState();
}

class _ExchangePageState extends State<ExchangePage> {
  final _subscriptions = <StreamSubscription<void>>[];
  TapConnection? _connection;
  List<OfferedItem>? _offer;
  List<TapContent>? _received;
  double? _progress;
  String? _problem;
  var _chosen = false;
  var _ended = false;
  var _waves = 0;

  @override
  void initState() {
    super.initState();
    _subscriptions.addAll([
      widget.tap.connections.listen(_onConnected),
      widget.tap.failures.listen((reason) => _set(() => _problem = reason)),
    ]);
    // After a scanned code the link can be ready before this page is.
    if (widget.tap.connection case final connection?) _onConnected(connection);
  }

  void _set(VoidCallback change) {
    if (mounted) setState(change);
  }

  void _onConnected(TapConnection connection) {
    _set(() => _connection = connection);
    connection.peerOffer.then(
      (offer) => _set(() => _offer = offer),
      onError: (Object e) => _set(() => _problem ??= _describe(e)),
    );
    unawaited(connection.closed.then((_) => _set(() => _ended = true)));
    _subscriptions.add(
      connection.messages.listen((_) {
        unawaited(HapticFeedback.mediumImpact());
        _set(() => _waves++);
      }),
    );
  }

  static String _describe(Object error) => error is TapException
      ? (error.declined ? 'The other person declined' : error.message)
      : '$error';

  Future<void> _exchange(List<TapContent> share) async {
    setState(() => _chosen = true);
    try {
      final received = await _connection!.exchange(
        share: share,
        onProgress: (value) => _set(() => _progress = value),
      );
      unawaited(HapticFeedback.heavyImpact());
      _set(() => _received = received);
    } on TapException catch (e) {
      _set(() => _problem = _describe(e));
    }
  }

  Future<void> _decline() async {
    setState(() => _chosen = true);
    try {
      await _connection!.decline();
    } on Exception {
      // The link was already gone, which is what declining wants.
    }
    if (mounted) Navigator.pop(context);
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _try(Future<void> Function() action, [String? done]) async {
    final messenger = ScaffoldMessenger.of(context);
    String? message = done;
    try {
      await action();
    } on TapException catch (e) {
      message = e.message;
    } on PlatformException catch (e) {
      message = e.message ?? e.code;
    }
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _connection?.close();
    super.dispose();
  }

  static const _names = {
    'contact': 'their card',
    'text': 'a note',
    'link': 'a link',
    'wifi': 'a Wi-Fi network',
    'file': 'a file',
    'data': 'app data',
  };

  static String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  String get _offerText {
    final offer = _offer;
    if (offer == null) return 'Waiting for the other person to choose';
    if (offer.isEmpty) return 'They only want to receive';
    final size = offer.fold(0, (sum, item) => sum + item.size);
    if (offer.length > 1) {
      return 'They want to share ${offer.length} items (${_size(size)})';
    }
    final item = offer.single;
    return item.kind == 'file'
        ? 'They want to share ${item.name} (${_size(size)})'
        : 'They want to share ${_names[item.kind] ?? 'something'}';
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final received = _received;
    return Scaffold(
      appBar: AppBar(),
      extendBodyBehindAppBar: true,
      body: Glow(
        active: received == null && _problem == null,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 72, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (received != null)
                  ..._results(received, text)
                else if (_problem case final problem?) ...[
                  const Spacer(),
                  Text(
                    problem,
                    style: text.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Done'),
                  ),
                ] else
                  ..._choices(text),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _choices(TextTheme text) => [
    const Expanded(flex: 3, child: Garden()),
    const SizedBox(height: 32),
    Text(
      _connection == null ? 'Connecting…' : 'Connected',
      style: text.headlineMedium,
      textAlign: TextAlign.center,
    ),
    const SizedBox(height: 12),
    Text(
      _connection == null ? 'Keep the phones near each other' : _offerText,
      textAlign: TextAlign.center,
    ),
    const SizedBox(height: 24),
    Text(
      'Both phones show ${widget.touch.matchCode}',
      textAlign: TextAlign.center,
    ),
    const Spacer(),
    if (_chosen)
      LinearProgressIndicator(value: _offer == null ? null : _progress)
    else if (_connection != null) ...[
      if (widget.share.isNotEmpty) ...[
        FilledButton(
          onPressed: () => _exchange(widget.share),
          child: const Text('Share'),
        ),
        const SizedBox(height: 8),
      ],
      FilledButton.tonal(
        onPressed: () => _exchange(const []),
        child: const Text('Receive only'),
      ),
      const SizedBox(height: 8),
      TextButton(onPressed: _decline, child: const Text('Decline')),
    ],
  ];

  List<Widget> _results(List<TapContent> received, TextTheme text) => [
    Text(received.isEmpty ? 'Shared' : 'Received', style: text.headlineMedium),
    const SizedBox(height: 16),
    Expanded(
      child: ListView(children: [for (final item in received) _tile(item)]),
    ),
    if (!_ended)
      OutlinedButton(
        onPressed: () => _try(() => _connection!.send(Uint8List(1))),
        child: Text(
          _waves == 0 ? 'Send a wave' : 'Send a wave ($_waves received)',
        ),
      ),
    const SizedBox(height: 8),
    FilledButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Done'),
    ),
  ];

  Widget _tile(TapContent item) {
    final (title, detail, label, VoidCallback action) = switch (item) {
      TapContact c => (
        c.name,
        [...c.phones, ...c.emails, ?c.company, ?c.website].join('\n'),
        'Save',
        () => _try(() => widget.tap.saveContact(c)),
      ),
      TapWifi w => (
        w.ssid,
        'Wi-Fi network',
        'Save',
        () => _try(() async {
          if (!await widget.tap.saveWifi(w)) {
            throw const TapException('This phone cannot save Wi-Fi networks');
          }
        }),
      ),
      TapFile f => (
        f.name!,
        _size(f.file.lengthSync()),
        'Save',
        () => _try(() async {
          if (await widget.tap.saveFile(f)) _say('Saved');
        }),
      ),
      TapLink l => (l.uri.toString(), 'Link', 'Copy', () => _copy('${l.uri}')),
      TapText t => (t.text, 'Text', 'Copy', () => _copy(t.text)),
      TapData d => (
        d.type,
        '${d.bytes.length} bytes',
        'Copy',
        () => _copy(d.type),
      ),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(detail),
      trailing: TextButton(onPressed: action, child: Text(label)),
    );
  }

  void _copy(String value) => unawaited(
    _try(() => Clipboard.setData(ClipboardData(text: value)), 'Copied'),
  );
}
