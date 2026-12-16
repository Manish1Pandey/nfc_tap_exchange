import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:tap_exchange/tap_exchange.dart';

/// Shows the code until the other phone connects or you go back.
class ShowCodePage extends StatefulWidget {
  const ShowCodePage({super.key, required this.tap, required this.code});
  final TapExchange tap;
  final String code;

  @override
  State<ShowCodePage> createState() => _ShowCodePageState();
}

class _ShowCodePageState extends State<ShowCodePage> {
  @override
  void dispose() {
    if (widget.tap.connection == null) unawaited(widget.tap.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Show code')),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ColoredBox(
              color: const Color(0xFFFFFFFF),
              child: QrImageView(
                data: widget.code,
                size: 280,
                padding: const EdgeInsets.all(16),
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'On the other phone, tap Scan code and point it here',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    ),
  );
}

/// Returns the first code it sees.
class ScanCodePage extends StatefulWidget {
  const ScanCodePage({super.key});

  @override
  State<ScanCodePage> createState() => _ScanCodePageState();
}

class _ScanCodePageState extends State<ScanCodePage> {
  var _found = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan code')),
    body: MobileScanner(
      onDetect: (capture) {
        final code = capture.barcodes.firstOrNull?.rawValue;
        if (_found || code == null) return;
        _found = true;
        Navigator.pop(context, code);
      },
    ),
  );
}
