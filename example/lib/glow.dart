import 'package:material_ui/material_ui.dart';

/// Light that spreads from the top edge when phones touch, then breathes.
class Glow extends StatefulWidget {
  const Glow({super.key, required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<Glow> createState() => _GlowState();
}

class _GlowState extends State<Glow> with SingleTickerProviderStateMixin {
  late final _spread = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _spread.value = 1;
    } else if (widget.active && !_spread.isAnimating && _spread.value == 0) {
      _spread.forward();
    }
  }

  @override
  void didUpdateWidget(Glow old) {
    super.didUpdateWidget(old);
    if (old.active && !widget.active) _spread.animateBack(0);
  }

  @override
  void dispose() {
    _spread.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: _spread,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(_spread.value);
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment.topCenter,
              radius: 0.1 + 1.5 * t,
              colors: [
                color.withValues(alpha: 0.55 * t),
                color.withValues(alpha: 0.12 * t),
                color.withValues(alpha: 0),
              ],
              stops: const [0, 0.55, 1],
            ),
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
