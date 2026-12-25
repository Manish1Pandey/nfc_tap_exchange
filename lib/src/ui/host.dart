import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../content.dart';
import '../exchange.dart';
import 'show_code_page.dart';
import 'exchange_page.dart';
import 'garden.dart';
import 'texts.dart';

/// Gets [tap] ready and handles touches for the screens below it: asks for
/// permissions, starts searching, checks again when the app comes back from
/// Settings, and opens a [TapExchangePage] when phones touch or a code
/// connects.
///
/// ```dart
/// TapShareHost(
///   tap: tap,
///   share: () => [myCard],
///   onReceived: (items) => print(items),
///   child: const TapStatus(),
/// )
/// ```
///
/// Put it below your `MaterialApp`. [TapStatus] shows its state anywhere
/// beneath it, and [TapShareHost.of] gives access to it.
class TapShareHost extends StatefulWidget {
  /// Creates the host.
  const TapShareHost({
    super.key,
    required this.tap,
    required this.child,
    this.share = _nothing,
    this.onReceived,
    this.scanCode,
    this.codeView,
    this.texts = const TapTexts(),
    this.header = const TapGarden(),
    this.startWhenBluetoothOff = false,
  });

  /// The exchange to run.
  final TapExchange tap;

  /// The screens that can use it.
  final Widget child;

  /// What to offer when an exchange starts. Called at that moment, so it can
  /// return whatever the person picked last.
  final List<TapContent> Function() share;

  /// Called after each completed exchange, with what arrived.
  final ValueChanged<List<TapContent>>? onReceived;

  /// Opens your QR scanner and returns the code it read, or null. Without it
  /// [TapStatus] has no Scan code button. Any scanner package works.
  final Future<String?> Function(BuildContext context)? scanCode;

  /// Draws a code from [TapExchange.createCode] as a QR code, for example with
  /// `qr_flutter`. Without it [TapStatus] has no Show code button.
  final Widget Function(BuildContext context, String code)? codeView;

  /// Texts for all the screens.
  final TapTexts texts;

  /// Shown on the exchange screen while connecting and choosing.
  final Widget header;

  /// Android: also start when Bluetooth is off, so that [TapExchange.setLink]
  /// keeps working. Touching a phone with your app then fails until Bluetooth
  /// is on.
  final bool startWhenBluetoothOff;

  static List<TapContent> _nothing() => const [];

  /// The nearest host's state.
  static TapShareHostState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_Scope>();
    assert(scope != null, 'No TapShareHost above this widget');
    return scope!.state;
  }

  @override
  State<TapShareHost> createState() => TapShareHostState();
}

/// The state of a [TapShareHost], from [TapShareHost.of].
class TapShareHostState extends State<TapShareHost>
    with WidgetsBindingObserver {
  final _subscriptions = <StreamSubscription<void>>[];
  TapAvailability? _availability;
  bool? _allowed;
  String? _error;
  var _searching = false;
  var _exchanging = false;

  /// What the phone can do, or null before the first check.
  TapAvailability? get availability => _availability;

  /// Whether the Bluetooth permissions were given, or null before the check.
  bool? get allowed => _allowed;

  /// The last error from the phone, if any.
  String? get error => _error;

  /// Whether the phone is waiting for a touch.
  bool get searching => _searching;

  TapExchange get _tap => widget.tap;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscriptions.addAll([
      _tap.touches.listen(_onTouch),
      _tap.failures.listen((reason) {
        if (!_exchanging) _say(widget.texts.couldNotConnect(reason));
      }),
    ]);
    unawaited(refresh());
  }

  // Covers NFC or Bluetooth being switched on in Settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _allowed != null) {
      unawaited(refresh());
    }
  }

  /// Checks permissions and the phone's state again, and starts searching
  /// when it can.
  Future<void> refresh() async {
    try {
      final allowed = await _tap.requestPermissions();
      final availability = await _tap.availability();
      final canSearch =
          availability == TapAvailability.ready ||
          (widget.startWhenBluetoothOff &&
              defaultTargetPlatform == TargetPlatform.android &&
              availability == TapAvailability.bluetoothOff);
      final changed = availability != _availability || allowed != _allowed;
      if (canSearch && (!_searching || changed) && _tap.connection == null) {
        await _tap.start();
      }
      if (!mounted) return;
      setState(() {
        _searching = canSearch;
        _allowed = allowed;
        _availability = availability;
        _error = null;
      });
    } on PlatformException catch (e) {
      if (mounted) setState(() => _error = e.message ?? e.code);
    }
  }

  /// iPhone: Apple needs a tap before NFC, and shows its own sheet.
  Future<void> touchOnce() async {
    try {
      await _tap.start();
    } on PlatformException catch (e) {
      _say(e.message ?? e.code);
    }
  }

  /// Shows a QR code for the other phone to scan.
  Future<void> showCode() async {
    final codeView = widget.codeView;
    if (codeView == null) return;
    try {
      final code = await _tap.createCode();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TapShowCodePage(
            tap: _tap,
            code: code,
            codeView: codeView,
            texts: widget.texts,
          ),
        ),
      );
    } on PlatformException catch (e) {
      _say(e.message ?? e.code);
    }
  }

  /// Scans the other phone's QR code with [TapShareHost.scanCode].
  Future<void> scanCode() async {
    final scan = widget.scanCode;
    if (scan == null) return;
    final code = await scan(context);
    if (code == null) return;
    try {
      await _tap.connectWithCode(code);
    } on PlatformException catch (e) {
      _say(e.message ?? e.code);
    }
  }

  Future<void> _onTouch(Touch touch) async {
    if (_exchanging || !mounted) return;
    _exchanging = true;
    unawaited(HapticFeedback.heavyImpact());
    final here = ModalRoute.of(context);
    final navigator = Navigator.of(context)
      // Closes a code screen that led here.
      ..popUntil((route) => here == null || route == here || route.isFirst);
    await navigator.push(
      MaterialPageRoute<List<TapContent>>(
        fullscreenDialog: true,
        builder: (_) => TapExchangePage(
          tap: _tap,
          touch: touch,
          share: widget.share(),
          texts: widget.texts,
          header: widget.header,
          onReceived: widget.onReceived,
        ),
      ),
    );
    _exchanging = false;
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Scope(
    state: this,
    // Rebuilds the scope whenever this state changes.
    revision: Object.hash(_availability, _allowed, _error, _searching),
    child: widget.child,
  );
}

class _Scope extends InheritedWidget {
  const _Scope({
    required this.state,
    required this.revision,
    required super.child,
  });
  final TapShareHostState state;
  final int revision;

  @override
  bool updateShouldNotify(_Scope old) => old.revision != revision;
}

/// The phone's state in one line, with the buttons that help: Connect by touch
/// on iPhone, Try again, Show code and Scan code. Needs a [TapShareHost]
/// above it.
class TapStatus extends StatelessWidget {
  /// Creates the status.
  const TapStatus({super.key, this.showCodes = true});

  /// Whether to show the Show code and Scan code buttons, for those that
  /// [TapShareHost.codeView] and [TapShareHost.scanCode] make possible.
  final bool showCodes;

  @override
  Widget build(BuildContext context) {
    final host = TapShareHost.of(context);
    final t = host.widget.texts;
    final theme = Theme.of(context);
    final (icon, message) = switch ((
      host.error,
      host.allowed,
      host.availability,
    )) {
      (final String error, _, _) => (Icons.error_outline, error),
      (_, null, _) || (_, _, null) => (Icons.hourglass_empty, t.gettingReady),
      (_, _, TapAvailability.nfcOff) => (Icons.nfc, t.turnOnNfc),
      (_, _, TapAvailability.bluetoothOff) => (
        Icons.bluetooth_disabled,
        t.turnOnBluetooth,
      ),
      (_, false, _) => (Icons.bluetooth_disabled, t.allowNearby),
      (_, _, TapAvailability.unsupported) => (Icons.block, t.noNfc),
      (_, _, TapAvailability.readyOnRequest) => (
        Icons.contactless_outlined,
        t.readyOnRequest,
      ),
      _ => (Icons.contactless_outlined, t.ready),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Flexible(
                child: Text(message, style: theme.textTheme.titleMedium),
              ),
            ],
          ),
        ),
        if (host.availability == TapAvailability.readyOnRequest) ...[
          const SizedBox(height: 16),
          FilledButton(
            onPressed: host.touchOnce,
            child: Text(t.connectByTouch),
          ),
        ] else if (!host.searching && host.allowed != null) ...[
          const SizedBox(height: 16),
          Center(
            child: OutlinedButton(
              onPressed: host.refresh,
              child: Text(t.tryAgain),
            ),
          ),
        ],
        if (showCodes) ...[
          const SizedBox(height: 24),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              if (host.widget.codeView != null)
                OutlinedButton.icon(
                  onPressed: host.showCode,
                  icon: const Icon(Icons.qr_code),
                  label: Text(t.showCode),
                ),
              if (host.widget.scanCode != null)
                OutlinedButton.icon(
                  onPressed: host.scanCode,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(t.scanCode),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
