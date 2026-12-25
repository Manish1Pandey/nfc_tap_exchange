import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Butterflies wandering among falling leaves, different every time it is
/// shown. Fills the space it is given, and stands still when the person has
/// asked for less motion.
class TapGarden extends StatefulWidget {
  /// Creates the animation.
  const TapGarden({super.key});

  @override
  State<TapGarden> createState() => _TapGardenState();
}

class _TapGardenState extends State<TapGarden>
    with SingleTickerProviderStateMixin {
  // Starts part way in, so a still picture also has leaves in view.
  final _time = ValueNotifier<double>(20);
  late final Ticker _ticker = createTicker(
    (elapsed) => _time.value = 20 + elapsed.inMicroseconds / 1e6,
  );
  final _scene = _Scene(Random());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _GardenPainter(_time, _scene),
      ),
    ),
  );
}

class _Scene {
  _Scene(Random random) {
    double between(double a, double b) => a + random.nextDouble() * (b - a);
    final kinds = [...Butterfly.values]..shuffle(random);
    for (var i = 0; i < kinds.length; i++) {
      flies.add((
        kind: kinds[i],
        size: i == 0 ? 0.5 : between(0.2, 0.36),
        // Spread around the middle, each circling its own spot.
        home: i == 0
            ? Offset.zero
            : Offset.fromDirection(
                i * pi / 2 + pi / 4 + between(-0.3, 0.3),
                0.85,
              ),
        phase: between(0, 2 * pi),
        speed: between(0.45, 0.75),
        beat: between(9, 13),
      ));
    }
    for (var i = 0; i < 12; i++) {
      leaves.add((
        kind: random.nextInt(leafKinds),
        size: between(0.25, 0.5),
        x: between(-0.2, 1),
        start: random.nextDouble(),
        seconds: between(6, 11),
        turn: between(-1.2, 1.2),
      ));
    }
  }

  final flies =
      <
        ({
          Butterfly kind,
          double size,
          Offset home,
          double phase,
          double speed,
          double beat,
        })
      >[];
  final leaves =
      <
        ({
          int kind,
          double size,
          double x,
          double start,
          double seconds,
          double turn,
        })
      >[];
}

class _GardenPainter extends CustomPainter {
  _GardenPainter(this.time, this.scene) : super(repaint: time);
  final ValueNotifier<double> time;
  final _Scene scene;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final r = size.shortestSide / 2;

    for (final leaf in scene.leaves) {
      final p = (leaf.start + t / leaf.seconds) % 1;
      final at = Offset(
        (leaf.x + 0.3 * p) * size.width + 18 * sin(t * 1.3 + leaf.start * 9),
        p * size.height,
      );
      // Appear and vanish at the edges instead of being cut off.
      final show = min(1.0, min(p, 1 - p) * 6);
      paintLeaf(
        canvas,
        at,
        leaf.size * show * r / 110,
        t * leaf.turn + leaf.start * 6,
        leaf.kind,
        fold: 0.25 + 0.75 * cos(t * 1.6 + leaf.start * 9).abs(),
      );
    }

    final reach = Offset(size.width / 2 - r * 0.35, size.height / 2 - r * 0.3);
    for (final fly in scene.flies) {
      Offset where(double t) {
        final a = t * fly.speed + fly.phase;
        final p =
            fly.home +
            Offset(
              0.34 * sin(a) + 0.14 * sin(a * 2.3),
              0.3 * cos(a * 1.4) + 0.12 * sin(a * 2.9),
            );
        return Offset(
          size.width / 2 + p.dx.clamp(-1, 1) * reach.dx,
          size.height / 2 + p.dy.clamp(-1, 1) * reach.dy,
        );
      }

      final at = where(t);
      final ahead = where(t + 0.25) - at;
      final beat = t * fly.beat + fly.phase;
      canvas
        ..save()
        ..translate(at.dx, at.dy - 3 * sin(beat))
        // Leaning into the way it flies, mostly upright.
        ..rotate((ahead.dx / r * 2.4).clamp(-1.1, 1.1))
        ..scale(fly.size * r / 100);
      paintButterfly(canvas, fly.kind, 0.6 + 0.4 * cos(beat));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_GardenPainter old) => old.scene != scene;
}

/// The kinds of butterfly [TapGarden] draws.
enum Butterfly {
  monarch(0xFFFFC061, 0xFFF58220, 0xFFD9541A, 0xFF2B1710, 0xFFFFF4E0),
  morpho(0xFF8FE3FF, 0xFF2A9DF4, 0xFF1458C8, 0xFF0D1B3D, 0xFFDFF4FF),
  swallowtail(
    0xFFFFF2A0,
    0xFFFFD23F,
    0xFFF2A900,
    0xFF2A2318,
    0xFF7CC4FF,
    tail: true,
  ),
  rose(0xFFFFD0E0, 0xFFF4679D, 0xFFC42D74, 0xFF43122E, 0xFFFFE9F2),
  violet(
    0xFFDCCBFF,
    0xFF9A6BF0,
    0xFF5F35C0,
    0xFF23134D,
    0xFFF3ECFF,
    tail: true,
  );

  const Butterfly(
    this.light,
    this.main,
    this.deep,
    this.edge,
    this.dot, {
    this.tail = false,
  });
  final int light, main, deep, edge, dot;
  final bool tail;
}

// The right wings, hinged at 0,0. The left ones are their mirror image.
final _fore = Path()
  ..moveTo(2, -8)
  ..cubicTo(20, -50, 55, -82, 88, -84)
  ..cubicTo(100, -84, 98, -68, 92, -54)
  ..cubicTo(84, -34, 72, -14, 52, -4)
  ..cubicTo(34, 4, 12, 2, 2, -2)
  ..close();
final _hind = Path()
  ..moveTo(2, -2)
  ..cubicTo(22, -4, 52, -6, 66, 8)
  ..cubicTo(80, 24, 72, 48, 56, 60)
  ..cubicTo(44, 70, 30, 66, 22, 52)
  ..cubicTo(12, 36, 4, 16, 2, 6)
  ..close();
final _tailed = Path()
  ..moveTo(2, -2)
  ..cubicTo(22, -4, 52, -6, 66, 8)
  ..cubicTo(80, 24, 72, 46, 58, 56)
  ..cubicTo(54, 62, 58, 78, 54, 90)
  ..cubicTo(50, 94, 46, 88, 45, 78)
  ..cubicTo(44, 68, 36, 66, 30, 60)
  ..cubicTo(14, 40, 4, 16, 2, 6)
  ..close();

const _foreVeins = [
  Offset(92, -78),
  Offset(90, -56),
  Offset(74, -24),
  Offset(50, -6),
];
const _hindVeins = [
  Offset(70, 20),
  Offset(68, 42),
  Offset(50, 62),
  Offset(28, 56),
];
const _foreDots = [
  Offset(90, -75),
  Offset(88, -62),
  Offset(81, -47),
  Offset(72, -32),
  Offset(61, -18),
];
const _hindDots = [
  Offset(66, 22),
  Offset(67, 34),
  Offset(61, 46),
  Offset(50, 56),
];

/// A butterfly seen from above, about 200 wide, centred on 0,0. [open] is 1
/// with the wings flat and near 0 with them folded.
void paintButterfly(Canvas canvas, Butterfly kind, double open) {
  final fill = Paint()
    ..shader = RadialGradient(
      colors: [Color(kind.light), Color(kind.main), Color(kind.deep)],
      stops: const [0, 0.5, 1],
    ).createShader(Rect.fromCircle(center: const Offset(4, 0), radius: 112));
  final edge = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 15
    ..color = Color(kind.edge);
  final vein = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.4
    ..color = Color(kind.edge).withValues(alpha: 0.55);
  final dot = Paint()..color = Color(kind.dot);

  void wing(Path path, List<Offset> veins, List<Offset> dots) {
    canvas
      ..save()
      ..clipPath(path)
      ..drawPath(path, fill);
    for (final v in veins) {
      canvas.drawPath(
        Path()
          ..moveTo(3, 0)
          ..quadraticBezierTo(v.dx * 0.55, v.dy * 0.72, v.dx, v.dy),
        vein,
      );
    }
    canvas.drawPath(path, edge);
    for (final d in dots) {
      canvas.drawCircle(d, 2, dot);
    }
    canvas.restore();
  }

  for (final side in const [1.0, -1.0]) {
    canvas
      ..save()
      ..scale(side * open, 1);
    wing(kind.tail ? _tailed : _hind, _hindVeins, _hindDots);
    wing(_fore, _foreVeins, _foreDots);
    canvas.restore();
  }

  const dark = Color(0xFF2A1C16);
  final body = Paint()..color = dark;
  final feeler = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.6
    ..strokeCap = StrokeCap.round
    ..color = dark;
  for (final side in const [1.0, -1.0]) {
    canvas
      ..drawPath(
        Path()
          ..moveTo(side, -22)
          ..quadraticBezierTo(side * 5, -40, side * 17, -50),
        feeler,
      )
      ..drawCircle(Offset(side * 17, -50), 2.2, body);
  }
  for (final (y, w, h) in const [
    (-20.0, 8.0, 9.0),
    (-7.0, 10.0, 22.0),
    (20.0, 7.2, 44.0),
  ]) {
    canvas.drawOval(
      Rect.fromCenter(center: Offset(0, y), width: w, height: h),
      body,
    );
  }
}

const _leafColors = [
  (Color(0xFF8FCF6A), Color(0xFF3F9350)),
  (Color(0xFFC6DD6B), Color(0xFF7FAE3C)),
  (Color(0xFFFFD166), Color(0xFFE09A2B)),
  (Color(0xFFF7A35C), Color(0xFFCF5C2E)),
  (Color(0xFF5FBF8A), Color(0xFF1F7D5A)),
];
final leafKinds = _leafColors.length;

final _leaf = Path()
  ..moveTo(0, -30)
  ..cubicTo(16, -18, 18, 8, 0, 28)
  ..cubicTo(-18, 8, -16, -18, 0, -30)
  ..close();

/// A leaf about 70 long at [scale] 1. [fold] narrows it as it tumbles.
void paintLeaf(
  Canvas canvas,
  Offset at,
  double scale,
  double angle,
  int kind, {
  double fold = 1,
}) {
  final (light, deep) = _leafColors[kind];
  final line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 1.6
    ..color = deep;
  canvas
    ..save()
    ..translate(at.dx, at.dy)
    ..rotate(angle)
    ..scale(scale * fold, scale)
    ..drawPath(
      _leaf,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [light, deep],
        ).createShader(const Rect.fromLTRB(-16, -30, 16, 28)),
    )
    ..drawPath(
      Path()
        ..moveTo(0, -22)
        ..quadraticBezierTo(2, 10, -2, 42),
      line,
    );
  line.strokeWidth = 0.9;
  for (final y in const [-12.0, -2.0, 8.0]) {
    canvas
      ..drawLine(Offset(0, y + 6), Offset(9, y - 2), line)
      ..drawLine(Offset(0, y + 6), Offset(-9, y - 2), line);
  }
  canvas.restore();
}
