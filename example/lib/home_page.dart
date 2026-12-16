import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tap_exchange/tap_exchange.dart';

import 'code_pages.dart';
import 'exchange_page.dart';
import 'garden.dart';
import 'my_card.dart';

enum _Share { contact, text, wifi, files }

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _tap = TapExchange(serviceId: 'com.tapexchange.example');
  final _subscriptions = <StreamSubscription<void>>[];

  TapContact? _card;
  var _share = _Share.contact;
  final _text = TextEditingController();
  final _ssid = TextEditingController();
  final _password = TextEditingController();
  var _files = <TapFile>[];

  TapAvailability? _state;
  bool? _allowed;
  String? _error;
  var _searching = false;
  var _offering = false;

  /// Where contact_page/index.html is hosted.
  static const _cardPage = String.fromEnvironment('CARD_PAGE');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscriptions.addAll([
      _tap.touches.listen(_onTouch),
      _tap.linkReads.listen((_) {
        unawaited(HapticFeedback.heavyImpact());
        _say('Your card was read');
      }),
      _tap.failures.listen((reason) => _say('Could not connect: $reason')),
    ]);
    unawaited(_load());
  }

  Future<void> _load() async {
    final card = await MyCard.load();
    if (!mounted) return;
    final offering = await MyCard.offering();
    if (!mounted) return;
    setState(() => _card = card);
    await _connect();
    if (offering && _cardPage.isNotEmpty) await _offerCard(true);
  }

  // Covers NFC or Bluetooth being switched on in Settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _allowed != null) {
      unawaited(_connect());
    }
  }

  Future<void> _connect() async {
    try {
      final allowed = await _tap.requestPermissions();
      final state = await _tap.availability();
      // Sharing your card by touch works even with Bluetooth off.
      final canSearch =
          state == TapAvailability.ready ||
          (Platform.isAndroid && state == TapAvailability.bluetoothOff);
      final changed = state != _state || allowed != _allowed;
      if (canSearch && (!_searching || changed) && _tap.connection == null) {
        await _tap.start();
      }
      _searching = canSearch;
      if (!mounted) return;
      setState(() {
        _allowed = allowed;
        _state = state;
        _error = null;
      });
    } on PlatformException catch (e) {
      if (mounted) setState(() => _error = e.message ?? e.code);
    }
  }

  void _onTouch(Touch touch) {
    unawaited(HapticFeedback.heavyImpact());
    final navigator = Navigator.of(context)..popUntil((page) => page.isFirst);
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) =>
              ExchangePage(tap: _tap, touch: touch, share: _content()),
        ),
      ),
    );
  }

  List<TapContent> _content() {
    final text = _text.text.trim();
    final uri = Uri.tryParse(text);
    return switch (_share) {
      _Share.contact => [?_card],
      _Share.text when text.isEmpty => [],
      _Share.text when uri != null && uri.isScheme('https') => [TapLink(uri)],
      _Share.text => [TapText(text)],
      _Share.wifi when _ssid.text.isEmpty => [],
      _Share.wifi => [
        TapWifi(
          ssid: _ssid.text,
          password: _password.text.isEmpty ? null : _password.text,
        ),
      ],
      _Share.files => _files,
    };
  }

  /// iPhone: Apple needs a tap before NFC, and shows its own sheet.
  Future<void> _touchOnce() async {
    try {
      await _tap.start();
    } on PlatformException catch (e) {
      _say(e.message ?? e.code);
    }
  }

  Future<void> _offerCard(bool on) async {
    final card = _card;
    if (card == null) return;
    try {
      await _tap.setLink(
        on ? contactLink(Uri.parse(_cardPage), card) : null,
        whenClosed: true,
      );
      await MyCard.setOffering(on);
      if (mounted) setState(() => _offering = on);
    } on PlatformException catch (e) {
      _say(e.message ?? e.code);
    }
  }

  Future<void> _showCode() async {
    try {
      final code = await _tap.createCode();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ShowCodePage(tap: _tap, code: code),
        ),
      );
    } on PlatformException catch (e) {
      _say(e.message ?? e.code);
    }
  }

  Future<void> _scanCode() async {
    final code = await Navigator.of(context)
        .push(MaterialPageRoute<String>(builder: (_) => const ScanCodePage()));
    if (code == null) return;
    try {
      await _tap.connectWithCode(code);
      _say('Connecting…');
    } on PlatformException catch (e) {
      _say(e.message ?? e.code);
    }
  }

  Future<void> _editCard() async {
    final card = await Navigator.of(context).push(
      MaterialPageRoute<TapContact>(builder: (_) => EditCardPage(card: _card)),
    );
    if (card == null || !mounted) return;
    setState(() => _card = card);
    if (_offering) await _offerCard(true);
  }

  Future<void> _pickFiles() async {
    final picked = await openFiles();
    if (picked.isEmpty || !mounted) return;
    setState(
      () => _files = [
        for (final file in picked) TapFile(File(file.path), name: file.name),
      ],
    );
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_tap.dispose());
    _text.dispose();
    _ssid.dispose();
    _password.dispose();
    super.dispose();
  }

  (IconData, String) get _status => switch ((_error, _allowed, _state)) {
    (final String error, _, _) => (Icons.error_outline, error),
    (_, null, _) => (Icons.hourglass_empty, 'Getting ready…'),
    (_, _, TapAvailability.nfcOff) => (Icons.nfc, 'Turn on NFC in Settings'),
    (_, _, TapAvailability.bluetoothOff) => (
      Icons.bluetooth_disabled,
      'Turn on Bluetooth to swap with another phone',
    ),
    (_, false, _) => (
      Icons.bluetooth_disabled,
      'Allow Nearby devices to swap with another phone',
    ),
    (_, _, TapAvailability.unsupported) => (
      Icons.block,
      'No NFC on this phone. Use a code instead',
    ),
    (_, _, null) => (Icons.hourglass_empty, 'Getting ready…'),
    (_, _, TapAvailability.readyOnRequest) => (
      Icons.contactless_outlined,
      'Touch an Android phone, or use a code',
    ),
    _ => (Icons.contactless_outlined, 'Hold the two phones back to back'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, status) = _status;
    return Scaffold(
      appBar: AppBar(title: const Text('Tap Exchange')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 220, child: Garden()),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Flexible(child: Text(status, style: theme.textTheme.titleMedium)),
            ],
          ),
          if (_state == TapAvailability.readyOnRequest) ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _touchOnce,
              child: const Text('Connect by touch'),
            ),
          ] else if (!_searching && _allowed != null) ...[
            const SizedBox(height: 16),
            Center(
              child: OutlinedButton(
                onPressed: _connect,
                child: const Text('Try again'),
              ),
            ),
          ],
          const SizedBox(height: 24),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            children: [
              OutlinedButton.icon(
                onPressed: _showCode,
                icon: const Icon(Icons.qr_code),
                label: const Text('Show code'),
              ),
              OutlinedButton.icon(
                onPressed: _scanCode,
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Scan code'),
              ),
            ],
          ),
          const SizedBox(height: 40),
          Text('What to share', style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final (value, label) in const [
                (_Share.contact, 'My card'),
                (_Share.text, 'Text or link'),
                (_Share.wifi, 'Wi-Fi'),
                (_Share.files, 'Photos and files'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _share == value,
                  onSelected: (_) => setState(() => _share = value),
                ),
            ],
          ),
          const SizedBox(height: 16),
          ...switch (_share) {
            _Share.contact => [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_card?.name ?? 'Add your card'),
                subtitle: Text(
                  _card == null
                      ? 'Until then you can only receive'
                      : [
                          ..._card!.phones,
                          ..._card!.emails,
                          ?_card!.website,
                        ].join('\n'),
                ),
                trailing: const Icon(Icons.edit_outlined),
                onTap: _editCard,
              ),
              if (_cardPage.isNotEmpty && _searching && _card != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Share with phones without this app'),
                  subtitle: const Text(
                    'Works even when this app is closed. Any phone that touches yours while it is unlocked gets your card',
                  ),
                  value: _offering,
                  onChanged: _offerCard,
                ),
            ],
            _Share.text => [
              TextField(
                controller: _text,
                minLines: 1,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Text or https link',
                ),
              ),
            ],
            _Share.wifi => [
              TextField(
                controller: _ssid,
                decoration: const InputDecoration(labelText: 'Network name'),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _password,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Password'),
              ),
            ],
            _Share.files => [
              for (final file in _files)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.insert_drive_file_outlined),
                  title: Text(file.name!),
                ),
              OutlinedButton(
                onPressed: _pickFiles,
                child: const Text('Choose files'),
              ),
            ],
          },
        ],
      ),
    );
  }
}
