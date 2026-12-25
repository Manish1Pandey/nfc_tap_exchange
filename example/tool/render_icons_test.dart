// Draws the app icons from garden.dart. Run: flutter test tool/render_icons_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
// The icon uses the package's own drawing code.
// ignore: implementation_imports
import 'package:tap_exchange/src/ui/garden.dart';

Future<void> _render(
  String path,
  int pixels,
  double scale, {
  bool back = true,
}) async {
  final size = pixels.toDouble();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  if (back) {
    canvas.drawRect(
      Offset.zero & Size.square(size),
      Paint()..color = const Color(0xFFD5EFE2),
    );
  }
  canvas
    ..translate(size / 2, size * (0.5 + 0.06 * scale))
    ..scale(size * scale / 200);
  paintLeaf(canvas, const Offset(-62, 62), 0.95, 0.9, 0);
  paintLeaf(canvas, const Offset(66, 60), 0.7, -0.7, 2);
  canvas.rotate(0.2);
  paintButterfly(canvas, Butterfly.monarch, 1);
  final image = await recorder.endRecording().toImage(pixels, pixels);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  testWidgets('render', (tester) async {
    await tester.runAsync(() async {
      const res = 'android/app/src/main/res';
      await _render('tool/icon.png', 1024, 0.76);
      await _render(
        '$res/drawable-nodpi/ic_launcher_front.png',
        432,
        0.44,
        back: false,
      );
      for (final (name, pixels) in [
        ('mdpi', 48),
        ('hdpi', 72),
        ('xhdpi', 96),
        ('xxhdpi', 144),
        ('xxxhdpi', 192),
      ]) {
        await _render('$res/mipmap-$name/ic_launcher.png', pixels, 0.72);
      }
      const ios = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
      for (final file in Directory(ios).listSync().whereType<File>()) {
        if (!file.path.endsWith('.png')) continue;
        final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
        final pixels = (await codec.getNextFrame()).image.width;
        await _render(file.path, pixels, 0.76);
      }
    });
  });
}
