import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../connection.dart';
import '../content.dart';
import '../exchange.dart';
import 'garden.dart';
import 'received.dart';
import 'texts.dart';

/// Everything after a touch or a scanned code: waits for the link, shows what
/// the other person offers, asks this person to share, receive or decline,
/// then lists what arrived. Pops with what was received, or null.
class TapExchangePage extends StatefulWidget {
  /// Creates the screen for one exchange.
  const TapExchangePage({
    super.key,
    required this.tap,
    required this.touch,
    this.share = const [],
    this.texts = const TapTexts(),
    this.header = const TapGarden(),
    this.onReceived,
  });

  /// Provides the connection and saves received items.
  final TapExchange tap;

  /// The touch that started it.
  final Touch touch;

  /// What the Share button sends. When empty there is only Receive.
  final List<TapContent> share;

  /// Texts to show.
  final TapTexts texts;

  /// Shown above the status while connecting and choosing. Pass a
  /// `SizedBox.shrink()` for none.
  final Widget header;

  /// Called once the exchange completes, with what arrived.
  final ValueChanged<List<TapContent>>? onReceived;

  @override
  State<TapExchangePage> createState() => _TapExchangePageState();
}

class _TapExchangePageState extends State<TapExchangePage> {
  final _subscriptions = <StreamSubscription<void>>[];
  TapConnection? _connection;

  @override
  void initState() {
    super.initState();
    _subscriptions.addAll([
      widget.tap.connections.listen(_onConnected),
      widget.tap.failures.listen((reason) => _set(() => _problem = reason)),
    ]);
    // After a scanned code the link can be up before this screen is.
    if (widget.tap.connection case final connection?) _onConnected(connection);
  }

  String? _problem;

  void _set(VoidCallback change) {
    if (mounted) setState(change);
  }

  void _onConnected(TapConnection connection) =>
      _set(() => _connection = connection);

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connection = _connection;
    if (connection != null) {
      return TapExchangeView(
        tap: widget.tap,
        connection: connection,
        share: widget.share,
        texts: widget.texts,
        header: widget.header,
        onReceived: widget.onReceived,
      );
    }
    return _Frame(
      texts: widget.texts,
      children: _problem == null
          ? [
              Expanded(flex: 3, child: widget.header),
              const SizedBox(height: 32),
              _Status(
                title: widget.texts.connecting,
                detail: widget.texts.keepNear,
                code: widget.texts.matchCode(widget.touch.matchCode),
              ),
              const Spacer(),
            ]
          : _failed(context, widget.texts, _problem!),
    );
  }
}

/// The exchange on an open [connection]: choose, wait, then see what arrived.
/// [TapExchangePage] shows it once the link is up; use it directly when you
/// manage connections yourself. Closes the connection when it goes away.
class TapExchangeView extends StatefulWidget {
  /// Creates the view for [connection].
  const TapExchangeView({
    super.key,
    required this.tap,
    required this.connection,
    this.share = const [],
    this.texts = const TapTexts(),
    this.header = const TapGarden(),
    this.onReceived,
  });

  /// Saves received items.
  final TapExchange tap;

  /// The open connection.
  final TapConnection connection;

  /// What the Share button sends. When empty there is only Receive.
  final List<TapContent> share;

  /// Texts to show.
  final TapTexts texts;

  /// Shown above the status while choosing.
  final Widget header;

  /// Called once the exchange completes, with what arrived.
  final ValueChanged<List<TapContent>>? onReceived;

  @override
  State<TapExchangeView> createState() => _TapExchangeViewState();
}

class _TapExchangeViewState extends State<TapExchangeView> {
  List<OfferedItem>? _offer;
  List<TapContent>? _received;
  double? _progress;
  String? _problem;
  var _chosen = false;

  TapTexts get _t => widget.texts;

  @override
  void initState() {
    super.initState();
    widget.connection.peerOffer.then(
      (offer) => _set(() => _offer = offer),
      onError: (Object e) => _set(() => _problem ??= _describe(e)),
    );
  }

  void _set(VoidCallback change) {
    if (mounted) setState(change);
  }

  String _describe(Object error) => error is TapException
      ? (error.declined ? _t.declined : error.message)
      : '$error';

  Future<void> _exchange(List<TapContent> share) async {
    setState(() => _chosen = true);
    try {
      final received = await widget.connection.exchange(
        share: share,
        onProgress: (value) => _set(() => _progress = value),
      );
      unawaited(HapticFeedback.heavyImpact());
      widget.onReceived?.call(received);
      _set(() => _received = received);
    } on TapException catch (e) {
      _set(() => _problem = _describe(e));
    }
  }

  Future<void> _decline() async {
    setState(() => _chosen = true);
    try {
      await widget.connection.decline();
    } on Exception {
      // The link was already gone, which is what declining wants.
    }
    if (mounted) Navigator.maybePop(context);
  }

  @override
  void dispose() {
    widget.connection.close();
    super.dispose();
  }

  String get _offerText {
    final offer = _offer;
    if (offer == null) return _t.waitingForChoice;
    if (offer.isEmpty) return _t.theyOnlyReceive;
    final size = describeSize(offer.fold(0, (sum, item) => sum + item.size));
    if (offer.length > 1) return _t.theyShareItems(offer.length, size);
    final item = offer.single;
    return _t.theyShare(
      item.kind == 'file'
          ? '${item.name} ($size)'
          : _t.kinds[item.kind] ?? item.kind,
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final received = _received;
    if (received != null) {
      return _Frame(
        texts: _t,
        children: [
          Text(
            received.isEmpty ? _t.shared : _t.received,
            style: text.headlineMedium,
          ),
          const SizedBox(height: 16),
          Expanded(
            child: ListView(
              children: [
                for (final item in received)
                  TapReceivedTile(tap: widget.tap, item: item, texts: _t),
              ],
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.maybePop(context, received),
            child: Text(_t.done),
          ),
        ],
      );
    }
    if (_problem case final problem?) {
      return _Frame(texts: _t, children: _failed(context, _t, problem));
    }
    return _Frame(
      texts: _t,
      children: [
        Expanded(flex: 3, child: widget.header),
        const SizedBox(height: 32),
        _Status(
          title: _t.connected,
          detail: _offerText,
          code: _t.matchCode(widget.connection.touch.matchCode),
        ),
        const Spacer(),
        if (_chosen)
          LinearProgressIndicator(value: _offer == null ? null : _progress)
        else ...[
          if (widget.share.isNotEmpty) ...[
            FilledButton(
              onPressed: () => _exchange(widget.share),
              child: Text(_t.share),
            ),
            const SizedBox(height: 8),
          ],
          FilledButton.tonal(
            onPressed: () => _exchange(const []),
            child: Text(_t.receiveOnly),
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: _decline, child: Text(_t.decline)),
        ],
      ],
    );
  }
}

List<Widget> _failed(BuildContext context, TapTexts texts, String problem) => [
  const Spacer(),
  Text(
    problem,
    style: Theme.of(context).textTheme.titleLarge,
    textAlign: TextAlign.center,
  ),
  const Spacer(),
  FilledButton(
    onPressed: () => Navigator.maybePop(context),
    child: Text(texts.done),
  ),
];

class _Status extends StatelessWidget {
  const _Status({
    required this.title,
    required this.detail,
    required this.code,
  });
  final String title, detail, code;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: text.headlineMedium, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          Text(detail, textAlign: TextAlign.center),
          const SizedBox(height: 24),
          Text(code, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.texts, required this.children});
  final TapTexts texts;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}
