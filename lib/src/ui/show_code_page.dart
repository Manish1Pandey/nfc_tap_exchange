import 'dart:async';

// Material is deprecated in favour of a separate package from Flutter 3.50,
// but apps still build on it, so the screens use the one apps already have.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../exchange.dart';
import 'texts.dart';

/// A screen with the code from [TapExchange.createCode], drawn by [codeView]
/// with your QR package. Stops waiting for the other phone when it closes
/// without a connection.
class TapShowCodePage extends StatefulWidget {
  /// Creates the screen for [code].
  const TapShowCodePage({
    super.key,
    required this.tap,
    required this.code,
    required this.codeView,
    this.texts = const TapTexts(),
  });

  /// Cancelled on close if no phone connected.
  final TapExchange tap;

  /// From [TapExchange.createCode].
  final String code;

  /// Draws [code] as a QR code, for example with `qr_flutter`. Keep it dark on
  /// white so cameras read it in any theme.
  final Widget Function(BuildContext context, String code) codeView;

  /// Texts to show.
  final TapTexts texts;

  @override
  State<TapShowCodePage> createState() => _TapShowCodePageState();
}

class _TapShowCodePageState extends State<TapShowCodePage> {
  @override
  void dispose() {
    if (widget.tap.connection == null) unawaited(widget.tap.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.texts.showCode)),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            widget.codeView(context, widget.code),
            const SizedBox(height: 24),
            Text(widget.texts.showCodeHint, textAlign: TextAlign.center),
          ],
        ),
      ),
    ),
  );
}
