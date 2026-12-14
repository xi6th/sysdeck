import 'package:flutter/material.dart';

import '../theme.dart';

/// A label and help text on the left, the control on the right; stacked on
/// narrow screens.
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.label,
    required this.control,
    this.help,
    this.first = false,
  });

  final String label;
  final String? help;
  final Widget control;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        if (help != null) ...[
          const SizedBox(height: 2),
          Text(
            help!,
            style: context.text.bodySmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
    return Container(
      padding: EdgeInsets.only(top: first ? 0 : 12, bottom: 12),
      decoration: BoxDecoration(
        border: first
            ? null
            : Border(top: BorderSide(color: context.status.hairline)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 520) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                text,
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerLeft, child: control),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: text),
              const SizedBox(width: 16),
              control,
            ],
          );
        },
      ),
    );
  }
}

/// A read-only fact: a label and its value, side by side (stacked when narrow).
class FactRow extends StatelessWidget {
  const FactRow(this.label, this.value, {super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 420;
          final l = Text(
            label,
            style: context.text.bodySmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          );
          final v = SelectableText(
            value.isEmpty ? '—' : value,
            style: context.text.bodyMedium?.copyWith(fontFeatures: tabular),
          );
          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [l, v],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 200, child: l),
              Expanded(child: v),
            ],
          );
        },
      ),
    );
  }
}
