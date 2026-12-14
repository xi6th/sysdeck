import 'package:flutter/material.dart';

import '../theme.dart';
import 'panel.dart';

/// Whether the person asked the system for less motion.
bool reduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Drives one shimmer for every [Skeleton] beneath it, so a screenful of
/// placeholders sweeps in step and costs a single ticker. The sweep is
/// dropped when the system asks for reduced motion.
class SkeletonScope extends StatefulWidget {
  const SkeletonScope({super.key, required this.child, this.label = 'Loading'});
  final Widget child;
  final String label;

  @override
  State<SkeletonScope> createState() => _SkeletonScopeState();
}

class _SkeletonScopeState extends State<SkeletonScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    liveRegion: true,
    child: ExcludeSemantics(
      child: _Sweep(animation: _c, child: widget.child),
    ),
  );
}

class _Sweep extends InheritedNotifier<Animation<double>> {
  const _Sweep({required Animation<double> animation, required super.child})
    : super(notifier: animation);
}

/// A grey block that stands in for content that is still loading.
class Skeleton extends StatelessWidget {
  const Skeleton({super.key, this.width, this.height = 12, this.radius = 6});
  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = dark ? const Color(0xFF1C1C20) : const Color(0xFFEEF1F4);
    final glint = dark ? const Color(0x0FFFFFFF) : const Color(0xBFFFFFFF);
    final t = context
        .dependOnInheritedWidgetOfExactType<_Sweep>()
        ?.notifier
        ?.value;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        color: base,
        gradient: t == null
            ? null
            : LinearGradient(
                begin: Alignment(-2 + 4 * t, 0),
                end: Alignment(-1 + 4 * t, 0),
                colors: [base, glint, base],
              ),
      ),
    );
  }
}

/// A raised card around placeholder content.
class _SkCard extends StatelessWidget {
  const _SkCard({required this.child, this.padding = 16});
  final Widget child;
  final double padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.all(padding),
    decoration: BoxDecoration(
      color: context.status.surfaceRaised,
      border: Border.all(color: context.status.hairline),
      borderRadius: BorderRadius.circular(cardRadius),
      boxShadow: cardShadow(context),
    ),
    child: child,
  );
}

class _SkRow extends StatelessWidget {
  const _SkRow({required this.wide});
  final bool wide;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    child: Row(
      children: [
        const Skeleton(width: 28, height: 28, radius: 8),
        const SizedBox(width: 14),
        const Expanded(
          flex: 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Skeleton(width: 140, height: 13),
              SizedBox(height: 8),
              Skeleton(height: 10),
            ],
          ),
        ),
        if (wide) ...[
          const SizedBox(width: 24),
          for (var i = 0; i < 3; i++) ...[
            const Skeleton(width: 56, height: 12),
            const SizedBox(width: 32),
          ],
        ],
        const Skeleton(width: 28, height: 28, radius: 8),
      ],
    ),
  );
}

/// List-page placeholder: header card, search card, then rows, in the same
/// places the loaded page puts them so nothing jumps when data arrives.
class ListSkeleton extends StatelessWidget {
  const ListSkeleton({super.key, this.rows = 6});
  final int rows;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final phone = box.maxWidth < 600;
        final pad = phone ? 12.0 : 20.0;
        return SkeletonScope(
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(pad, 16, pad, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SkCard(
                  padding: phone ? 16 : 24,
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Skeleton(width: 56, height: 10),
                      SizedBox(height: 10),
                      Skeleton(width: 180, height: 24, radius: 8),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _SkCard(
                  padding: phone ? 12 : 16,
                  child: const Row(
                    children: [
                      Expanded(child: Skeleton(height: 40, radius: 8)),
                      SizedBox(width: 12),
                      Skeleton(width: 84, height: 40, radius: 8),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (var i = 0; i < rows; i++) ...[
                        if (i > 0)
                          Divider(height: 1, color: context.status.hairline),
                        _SkRow(wide: box.maxWidth >= 720),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Dashboard placeholder: stat cards, chart, container rows.
class DashboardSkeleton extends StatelessWidget {
  const DashboardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final phone = box.maxWidth < 600;
        final pad = phone ? 12.0 : 20.0;
        final stats = phone ? 3 : 5;
        return SkeletonScope(
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(pad, 16, pad, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    for (var i = 0; i < stats; i++) ...[
                      if (i > 0) const SizedBox(width: 12),
                      const Expanded(
                        child: _SkCard(
                          padding: 14,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Skeleton(width: 60, height: 10),
                              SizedBox(height: 14),
                              Skeleton(width: 40, height: 24, radius: 8),
                              SizedBox(height: 14),
                              Skeleton(height: 6),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (!phone) ...[
                  const SizedBox(height: 16),
                  const _SkCard(child: Skeleton(height: 180, radius: 10)),
                ],
                const SizedBox(height: 16),
                Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (var i = 0; i < 4; i++) ...[
                        if (i > 0)
                          Divider(height: 1, color: context.status.hairline),
                        _SkRow(wide: box.maxWidth >= 720),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Fades and lifts its child in once, a few ms after its neighbours
/// ([index] staggers rows). Skipped when the system asks for less motion.
class Reveal extends StatefulWidget {
  const Reveal({
    super.key,
    this.index = 0,
    this.lift = true,
    required this.child,
  });
  final int index;

  /// Slides up as it fades; off for whole pages, so a tap during the
  /// animation still lands where the control is drawn.
  final bool lift;
  final Widget child;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  // The stagger is part of the animation (an Interval), not a timer, so
  // nothing is left pending if the widget goes away early.
  static const _lift = 240;
  late final int _delay = 18 * widget.index.clamp(0, 12);
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _lift + _delay),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (reduceMotion(context)) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = _lift + _delay;
    final curve = CurvedAnimation(
      parent: _c,
      curve: Interval(_delay / total, 1, curve: Curves.easeOut),
    );
    // Starts just above 0 (an 8-bit alpha of 0 counts as hidden): fully transparent widgets drop out of the
    // semantics tree, and screen readers should not miss a page that is
    // still fading in.
    return FadeTransition(
      opacity: Tween(begin: 0.02, end: 1.0).animate(curve),
      child: SlideTransition(
        position: Tween(
          begin: widget.lift ? const Offset(0, 0.12) : Offset.zero,
          end: Offset.zero,
        ).animate(curve),
        child: widget.child,
      ),
    );
  }
}
