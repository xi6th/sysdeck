import 'package:flutter/material.dart';

import '../theme.dart';

/// Empty, error and setup states share one calm layout.
class MessagePanel extends StatelessWidget {
  const MessagePanel({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.hint,
    this.actions = const [],
    this.tone,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? hint;
  final List<Widget> actions;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final color = tone ?? context.scheme.onSurfaceVariant;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 28, color: color),
              const SizedBox(height: 12),
              Text(
                title,
                style: context.text.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                body,
                style: context.text.bodyMedium?.copyWith(
                  color: context.scheme.onSurfaceVariant,
                ),
              ),
              if (hint != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: context.status.surfaceRaised,
                    border: Border.all(color: context.status.hairline),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: SelectableText(
                    hint!,
                    style: context.text.bodySmall?.copyWith(
                      fontFamily: monoFont,
                      fontFamilyFallback: monoFamilies,
                    ),
                  ),
                ),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 16),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
