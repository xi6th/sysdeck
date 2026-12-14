import 'dart:async';
import 'blocs_builder.dart';

import 'package:flutter/material.dart';

import '../../models/host_metrics.dart';
import '../../state/host_cubit.dart';
import '../theme.dart';
import 'message_panel.dart';
import 'meter_bar.dart';
import 'page_header.dart';
import 'panel.dart';
import 'skeleton.dart';
import 'sparkline.dart';
import 'usage_color.dart';

/// A host-page frame: heading, polling, and the loading, unsupported and
/// error states, so each page only supplies its content.
class HostPage extends StatefulWidget {
  const HostPage({
    super.key,
    required this.controller,
    required this.title,
    required this.builder,
    this.subtitle,
    this.slow,
    this.actions = const [],
  });

  final HostCubit controller;
  final String title;
  final String? subtitle;

  /// Content under the heading.
  final List<Widget> Function(
    BuildContext context,
    HostSnapshot snapshot,
    bool phone,
  )
  builder;

  /// Extra, slower reads (ports, services) taken on open and every 10 s.
  final Future<void> Function()? slow;
  final List<Widget> actions;

  @override
  State<HostPage> createState() => _HostPageState();
}

class _HostPageState extends State<HostPage> {
  Timer? _fast;
  Timer? _slow;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    c.refresh();
    _fast = Timer.periodic(const Duration(seconds: 2), (_) => c.refresh());
    final slow = widget.slow;
    if (slow != null) {
      slow();
      _slow = Timer.periodic(const Duration(seconds: 10), (_) => slow());
    }
  }

  @override
  void dispose() {
    _fast?.cancel();
    _slow?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    if (!c.supported) {
      return const MessagePanel(
        icon: Icons.memory_outlined,
        title: 'System monitoring is not available here',
        body:
            'Monitoring this computer needs Linux. The Docker pages work '
            'as usual.',
      );
    }
    return BlocsBuilder(
      blocs: [c],
      builder: (context) {
        final s = c.snapshot;
        if (s == null) {
          if (c.error != null) {
            return MessagePanel(
              icon: Icons.link_off,
              tone: context.status.bad,
              title: 'Could not read this computer',
              body: c.error!.message,
              hint: c.error!.hint,
              actions: [
                FilledButton(
                  onPressed: c.refresh,
                  child: const Text('Try again'),
                ),
              ],
            );
          }
          return const ListSkeleton();
        }
        return LayoutBuilder(
          builder: (context, box) {
            final phone = box.maxWidth < 600;
            final pad = phone ? 12.0 : 20.0;
            return ListView(
              padding: EdgeInsets.fromLTRB(pad, 16, pad, 88),
              children: [
                PageHeader(
                  eyebrow: 'THIS COMPUTER',
                  title: widget.title,
                  subtitle: widget.subtitle,
                  actions: widget.actions,
                  phone: phone,
                ),
                for (final w in widget.builder(context, s, phone)) ...[
                  const SizedBox(height: 12),
                  w,
                ],
              ],
            );
          },
        );
      },
    );
  }
}

/// A big number with a colour-coded bar and optional trend line.
class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.label,
    required this.value,
    this.level,
    this.fraction,
    this.sub,
    this.trend,
    this.trendMax,
  });

  final String label;
  final String value;

  /// Colours the value and bar.
  final Level? level;
  final double? fraction;
  final String? sub;
  final List<double>? trend;
  final double? trendMax;

  @override
  Widget build(BuildContext context) {
    final col = level?.color(context);
    return Panel(
      child: Semantics(
        container: true,
        label:
            '$label $value${level == null ? '' : ', ${level!.word}'}'
            '${sub == null ? '' : ', $sub'}',
        child: ExcludeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: context.text.labelMedium?.copyWith(
                        color: context.scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (col != null)
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: col,
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: tabular,
                  color: col,
                ),
              ),
              if (fraction != null) ...[
                const SizedBox(height: 8),
                MeterBar(fraction: fraction!, coded: true),
              ],
              if (trend != null && trend!.length > 1) ...[
                const SizedBox(height: 8),
                Sparkline(
                  values: trend!,
                  color: col ?? context.scheme.primary,
                  maxY: trendMax,
                  height: 26,
                  fill: true,
                ),
              ],
              if (sub != null) ...[
                const SizedBox(height: 6),
                Text(
                  sub!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall?.copyWith(
                    color: context.scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Tiles in 4 columns on wide screens, 2 on narrow ones.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.tiles});
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 900 ? 4 : 2;
        // Row by row, each row as tall as its tallest tile, so the cards
        // line up whatever they hold.
        return Column(
          children: [
            for (var i = 0; i < tiles.length; i += cols) ...[
              if (i > 0) const SizedBox(height: 12),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = 0; j < cols; j++) ...[
                      if (j > 0) const SizedBox(width: 12),
                      Expanded(
                        child: i + j < tiles.length
                            ? tiles[i + j]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// A titled card for a group of rows.
class Section extends StatelessWidget {
  const Section({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
  });
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: context.text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

/// One labelled reading with a coded bar: used for cores, disks, sensors.
class MeterRow extends StatelessWidget {
  const MeterRow({
    super.key,
    required this.label,
    required this.value,
    required this.fraction,
    this.sub,
    this.level,
  });
  final String label;
  final String value;
  final double fraction;
  final String? sub;
  final Level? level;

  @override
  Widget build(BuildContext context) {
    final lv = level ?? usageLevel(fraction);
    final col = lv.color(context);
    return Semantics(
      label: '$label $value, ${lv.word}',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  value,
                  style: context.text.bodyMedium?.copyWith(
                    color: col,
                    fontWeight: FontWeight.w600,
                    fontFeatures: tabular,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // The bar follows the same level as the number beside it.
            level == null
                ? MeterBar(fraction: fraction, coded: true)
                : MeterBar(fraction: fraction, color: level!.color(context)),
            if (sub != null) ...[
              const SizedBox(height: 4),
              Text(
                sub!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.bodySmall?.copyWith(
                  color: context.scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Explains what the colours mean.
class ColorLegend extends StatelessWidget {
  const ColorLegend({super.key});

  @override
  Widget build(BuildContext context) {
    Widget item(Level l, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: l.color(context),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: context.text.bodySmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
    return Wrap(
      spacing: 18,
      runSpacing: 6,
      children: [
        item(Level.ok, 'Healthy: under 60% used, temperature normal'),
        item(Level.warn, 'Busy: 60–85% used, running warm'),
        item(Level.bad, 'Critical: over 85% used, near the temperature limit'),
      ],
    );
  }
}

/// Cards in rows of equal width and equal height. The column count follows
/// the width so each card keeps at least [minWidth].
class CardGrid extends StatelessWidget {
  const CardGrid({
    super.key,
    required this.children,
    this.minWidth = 300,
    this.maxColumns = 3,
    this.gap = 12,
  });
  final List<Widget> children;
  final double minWidth;
  final int maxColumns;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final cols = ((box.maxWidth + gap) / (minWidth + gap)).floor().clamp(
          1,
          maxColumns,
        );
        return Column(
          children: [
            for (var i = 0; i < children.length; i += cols) ...[
              if (i > 0) SizedBox(height: gap),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = 0; j < cols; j++) ...[
                      if (j > 0) SizedBox(width: gap),
                      Expanded(
                        child: i + j < children.length
                            ? children[i + j]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
