import 'package:flutter/material.dart';

import '../money.dart';

/// Shared motion tokens so every screen animates with the same rhythm.
abstract final class Motion {
  static const Duration short = Duration(milliseconds: 180);
  static const Duration medium = Duration(milliseconds: 320);
  static const Duration long = Duration(milliseconds: 520);

  /// Delay between consecutive items in a staggered list.
  static const Duration stagger = Duration(milliseconds: 45);

  /// Caps how long the last item in a long list waits before animating.
  static const int maxStaggerIndex = 10;

  static const Curve emphasized = Curves.easeOutCubic;
  static const Curve spring = Curves.easeOutBack;

  /// Respect the OS "reduce motion" accessibility setting.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

/// Fades and slides its child in once, when first built. Pass [index] to
/// stagger items in a list.
class FadeSlideIn extends StatefulWidget {
  final Widget child;
  final int index;
  final Offset offset;
  final Duration duration;
  final Duration delay;

  const FadeSlideIn({
    super.key,
    required this.child,
    this.index = 0,
    this.offset = const Offset(0, 0.08),
    this.duration = Motion.long,
    this.delay = Duration.zero,
  });

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  // The stagger delay is folded into the animation itself (an Interval
  // curve) instead of a Timer, so no timers outlive the widget.
  late final Duration _wait =
      widget.delay +
      Motion.stagger * widget.index.clamp(0, Motion.maxStaggerIndex);
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration + _wait,
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: Interval(
      _wait.inMicroseconds / (widget.duration + _wait).inMicroseconds,
      1,
      curve: Motion.emphasized,
    ),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (Motion.reduced(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: widget.offset,
          end: Offset.zero,
        ).animate(_curve),
        child: widget.child,
      ),
    );
  }
}

/// Gives any tappable child a subtle press-down scale, like modern apps.
class Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;

  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
  });

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: enabled ? (_) => _set(true) : null,
      onTapUp: enabled ? (_) => _set(false) : null,
      onTapCancel: enabled ? () => _set(false) : null,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? widget.pressedScale : 1,
        duration: Motion.short,
        curve: Motion.emphasized,
        child: widget.child,
      ),
    );
  }
}

/// Animates a money amount counting up/down whenever [paise] changes.
class AnimatedMoney extends StatelessWidget {
  final int paise;
  final String currencyCode;
  final TextStyle? style;
  final String prefix;
  final String suffix;
  final Duration duration;

  const AnimatedMoney({
    super.key,
    required this.paise,
    this.currencyCode = 'INR',
    this.style,
    this.prefix = '',
    this.suffix = '',
    this.duration = Motion.long,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: paise.toDouble()),
      duration: Motion.reduced(context) ? Duration.zero : duration,
      curve: Motion.emphasized,
      builder: (context, value, _) => Text(
        '$prefix${Money.formatAmount(value.round(), currencyCode: currencyCode)}$suffix',
        style: style,
      ),
    );
  }
}

/// Animated progress bar that grows smoothly to [value] (0..1).
class AnimatedProgressBar extends StatelessWidget {
  final double value;
  final Color? color;
  final Color? backgroundColor;
  final double height;
  final Duration duration;

  const AnimatedProgressBar({
    super.key,
    required this.value,
    this.color,
    this.backgroundColor,
    this.height = 8,
    this.duration = Motion.long,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: value.clamp(0, 1).toDouble()),
      duration: Motion.reduced(context) ? Duration.zero : duration,
      curve: Motion.emphasized,
      builder: (context, v, _) => ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: LinearProgressIndicator(
          value: v,
          minHeight: height,
          color: color ?? scheme.primary,
          backgroundColor: backgroundColor ?? scheme.surfaceContainerHighest,
        ),
      ),
    );
  }
}

/// Pulsing placeholder block for loading states (skeleton screens).
class Shimmer extends StatefulWidget {
  final double height;
  final double? width;
  final double radius;

  const Shimmer({super.key, this.height = 16, this.width, this.radius = 12});

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 1).animate(_c),
      child: Container(
        height: widget.height,
        width: widget.width,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(widget.radius),
        ),
      ),
    );
  }
}

/// Skeleton list shown while async data loads.
class SkeletonList extends StatelessWidget {
  final int count;
  final double itemHeight;

  const SkeletonList({super.key, this.count = 5, this.itemHeight = 72});

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      physics: const NeverScrollableScrollPhysics(),
      itemCount: count,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (_, _) => Shimmer(height: itemHeight, radius: 20),
    );
  }
}

/// Wraps an [IndexedWidgetBuilder] so every item fades/slides in with a
/// small stagger the first time it is built.
IndexedWidgetBuilder staggered(IndexedWidgetBuilder builder) {
  return (context, index) =>
      FadeSlideIn(index: index, child: builder(context, index));
}

/// Staggers a fixed list of children (e.g. dashboard cards) so they cascade
/// in one after another, skipping pure spacer boxes.
List<Widget> staggerChildren(List<Widget> children) {
  var step = 0;
  return [
    for (final child in children)
      if (child is SizedBox && child.child == null)
        child
      else
        FadeSlideIn(index: step++, child: child),
  ];
}

/// Press-down scale feedback that does not compete with the child's own
/// gestures (uses raw pointer events), so it can wrap Cards with InkWells.
class PressScale extends StatefulWidget {
  final Widget child;
  final double pressedScale;

  const PressScale({super.key, required this.child, this.pressedScale = 0.975});

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.pressedScale : 1,
        duration: Motion.short,
        curve: Motion.emphasized,
        child: widget.child,
      ),
    );
  }
}
