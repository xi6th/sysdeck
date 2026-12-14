import 'package:flutter/material.dart';

import '../theme.dart';
import 'usage_color.dart';

/// Horizontal usage bar. Turns amber/red as it fills so pressure is visible.
class MeterBar extends StatelessWidget {
  const MeterBar({
    super.key,
    required this.fraction,
    this.height = 6,
    this.coded = false,
    this.color,
  });

  final double fraction;
  final double height;

  /// Green, amber, red by load (host pages); otherwise the accent until the
  /// bar is nearly full.
  final bool coded;

  /// Forces the fill colour (e.g. by share of a folder rather than load).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    final f = fraction.clamp(0.0, 1.0);
    final fill =
        color ??
        (coded
            ? usageColor(context, f)
            : f >= 0.9
            ? c.bad
            : f >= 0.75
            ? c.warn
            : context.scheme.primary);
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: Stack(
          children: [
            Container(height: height, color: c.hairline),
            FractionallySizedBox(
              widthFactor: f,
              child: Container(height: height, color: fill),
            ),
          ],
        ),
      ),
    );
  }
}
