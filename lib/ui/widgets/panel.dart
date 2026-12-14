import 'package:flutter/material.dart';

import '../theme.dart';

/// A bordered surface with an optional title row.
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    this.title,
    this.trailing,
    this.padding = const EdgeInsets.all(16),
    required this.child,
  });

  final String? title;
  final Widget? trailing;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: cardDecoration(context),
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    title!,
                    style: context.text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 12),
          ],
          child,
        ],
      ),
    );
  }
}

/// The one card surface: light is white on a cool page with a soft layered
/// lift; dark is a faintly lit slab, a touch brighter at the top edge, with a
/// deep shadow underneath.
BoxDecoration cardDecoration(BuildContext context) {
  final c = context.status;
  final dark = Theme.of(context).brightness == Brightness.dark;
  return BoxDecoration(
    color: dark ? null : c.surfaceRaised,
    gradient: dark
        ? const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF161820), Color(0xFF111318)],
          )
        : null,
    border: Border.all(color: c.hairline),
    borderRadius: BorderRadius.circular(cardRadius),
    boxShadow: cardShadow(context),
  );
}

List<BoxShadow> cardShadow(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const [
        BoxShadow(
          color: Color(0x66000000),
          blurRadius: 32,
          spreadRadius: -14,
          offset: Offset(0, 14),
        ),
      ]
    : const [
        BoxShadow(
          color: Color(0x0F0F1830),
          blurRadius: 2,
          offset: Offset(0, 1),
        ),
        BoxShadow(
          color: Color(0x190F1830),
          blurRadius: 40,
          spreadRadius: -18,
          offset: Offset(0, 16),
        ),
      ];

/// The status pill: a tinted capsule with a dot and a label.
class PillBadge extends StatelessWidget {
  const PillBadge(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final col = color ?? context.scheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
        color: col.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: col, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: col,
                fontSize: 12,
                height: 1.5,
                fontWeight: FontWeight.w500,
                fontFeatures: tabular,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
