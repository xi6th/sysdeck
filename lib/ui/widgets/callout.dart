import 'package:flutter/material.dart';

import '../theme.dart';

/// A tinted notice: an icon, an optional title, and a message or custom body.
///
/// The boxed form sits inside page content. [Callout.bar] is the full-width
/// strip used under a header, with no border or rounding.
class Callout extends StatelessWidget {
  const Callout({
    super.key,
    required this.color,
    required this.icon,
    this.title,
    this.text,
    this.child,
    this.trailing,
    this.padding = const EdgeInsets.all(10),
    this.radius = cardRadius,
    this.fill = 0.10,
    this.stroke = 0.4,
    this.bar = false,
  }) : assert(text != null || child != null, 'Give text or a child');

  /// A full-width strip: tinted, no border, square corners.
  const Callout.bar({
    super.key,
    required this.color,
    required this.icon,
    this.text,
    this.child,
    this.trailing,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  }) : title = null,
       radius = 0,
       fill = 0.12,
       stroke = 0,
       bar = true,
       assert(text != null || child != null, 'Give text or a child');

  final Color color;
  final IconData icon;
  final String? title;
  final String? text;
  final Widget? child;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double fill;
  final double stroke;
  final bool bar;

  @override
  Widget build(BuildContext context) {
    final body =
        child ??
        Text(
          text!,
          style: context.text.bodySmall?.copyWith(
            fontFamilyFallback: text!.contains('\n') ? monoFamilies : null,
          ),
        );
    return Container(
      width: bar ? double.infinity : null,
      padding: padding,
      decoration: BoxDecoration(
        color: color.withValues(alpha: fill),
        border: stroke == 0
            ? null
            : Border.all(color: color.withValues(alpha: stroke)),
        borderRadius: radius == 0 ? null : BorderRadius.circular(radius),
      ),
      child: Row(
        crossAxisAlignment: bar
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Icon(icon, size: bar ? 18 : 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Text(
                    title!,
                    style: context.text.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
                body,
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}
