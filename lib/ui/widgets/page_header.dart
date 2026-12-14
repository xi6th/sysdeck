import 'package:flutter/material.dart';

import '../theme.dart';
import 'panel.dart';

/// The page heading card: section eyebrow, title, an optional line of
/// explanation, and the page actions.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    required this.phone,
    this.actions = const [],
    this.subtitle,
    this.eyebrow = 'DOCKER',
  });

  final String title;
  final String? subtitle;
  final String eyebrow;
  final List<Widget> actions;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          eyebrow,
          style: context.text.labelSmall?.copyWith(
            color: context.accentText,
            fontWeight: FontWeight.w600,
            fontSize: 11,
            letterSpacing: 2,
          ),
        ),
        const SizedBox(height: 4),
        Semantics(
          header: true,
          child: Text(
            title,
            style: context.text.headlineSmall?.copyWith(
              fontSize: phone ? 22 : 26,
              height: 1.15,
            ),
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            style: context.text.bodyMedium?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: phone ? WrapAlignment.start : WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: actions,
    );
    return Container(
      padding: EdgeInsets.symmetric(horizontal: phone ? 16 : 24, vertical: 20),
      decoration: cardDecoration(context),
      child: actions.isEmpty
          ? SizedBox(width: double.infinity, child: heading)
          : phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [heading, const SizedBox(height: 16), buttons],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(child: heading),
                const SizedBox(width: 24),
                Expanded(child: buttons),
              ],
            ),
    );
  }
}
