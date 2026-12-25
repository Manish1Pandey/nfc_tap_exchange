import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
// Material is deprecated from Flutter 3.50, but tap_exchange_ui is built on it.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:tap_exchange/tap_exchange_ui.dart';

import 'my_card.dart';
import 'scan_page.dart';

enum _Share { contact, text, wifi, files }

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _tap = TapExchange(serviceId: 'com.tapexchange.example');
  StreamSubscription<void>? _reads;

  TapContact? _card;
  var _share = _Share.contact;
  final _text = TextEditingController();
  final _ssid = TextEditingController();
  final _password = TextEditingController();
  var _files = <TapFile>[];
  var _offering = false;

  /// Where contact_page/index.html is hosted.
  static const _cardPage = String.fromEnvironment('CARD_PAGE');

  @override
  void initState() {
    super.initState();
    _reads = _tap.linkReads.listen((_) {
      unawaited(HapticFeedback.heavyImpact());
      _say('Your card was read');
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    final card = await MyCard.load();
    if (!mounted) return;
    final offering = await MyCard.offering();
    if (!mounted) return;
    setState(() => _card = card);
    if (offering && _cardPage.isNotEmpty) await _offerCard(true);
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
    unawaited(_reads?.cancel());
    unawaited(_tap.dispose());
    _text.dispose();
    _ssid.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Tap Exchange')),
    body: TapShareHost(
      tap: _tap,
      share: _content,
      // Sharing your card by touch works even with Bluetooth off.
      startWhenBluetoothOff: true,
      codeView: (_, code) =>
          QrImageView(data: code, size: 280, backgroundColor: Colors.white),
      scanCode: (context) => Navigator.of(context)
          .push(MaterialPageRoute<String>(builder: (_) => const ScanPage())),
      child: Builder(builder: _body),
    ),
  );

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    final host = TapShareHost.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 220, child: TapGarden()),
        const SizedBox(height: 24),
        const TapStatus(),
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
            if (_cardPage.isNotEmpty && host.searching && _card != null)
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
    );
  }
}
