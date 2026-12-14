import 'package:flutter/material.dart';

import '../models/docker_models.dart';
import '../state/monitor_cubit.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets/panel.dart';
import 'widgets/status_pill.dart';

/// Host identity, styled as the hero card of the right column.
class HostCard extends StatelessWidget {
  const HostCard({super.key, required this.controller});
  final MonitorCubit controller;

  @override
  Widget build(BuildContext context) {
    final host = controller.host;
    final accent = context.scheme.primary;
    final muted = context.text.bodySmall?.copyWith(
      color: context.scheme.onSurfaceVariant,
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.dns_outlined, size: 20, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Docker host',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ),
              if (host != null && host.serverVersion.isNotEmpty)
                Text('v${host.serverVersion}', style: muted),
            ],
          ),
          const SizedBox(height: 28),
          Text(
            host?.name ?? '—',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          if (host != null && host.os.isNotEmpty)
            Text(
              host.os,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: muted,
            ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _Fact(
                  'CPU cores',
                  host == null ? '—' : '${host.cpuCount}',
                ),
              ),
              Expanded(
                child: _Fact(
                  'Memory',
                  host == null ? '—' : formatBytes(host.memoryBytes),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: context.text.labelSmall?.copyWith(
          color: context.scheme.onSurfaceVariant,
        ),
      ),
      Text(
        value,
        style: context.text.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          fontFeatures: tabular,
        ),
      ),
    ],
  );
}

/// Top memory consumers as a segmented bar with a text legend.
class MemoryMix extends StatelessWidget {
  const MemoryMix({super.key, required this.controller});
  final MonitorCubit controller;

  @override
  Widget build(BuildContext context) {
    final m = controller;
    final usage = <(String, int)>[];
    for (final c in m.containers) {
      final p = m.seriesFor(c.id)?.latest;
      if (p != null && p.memUsed > 0) usage.add((c.name, p.memUsed));
    }
    usage.sort((a, b) => b.$2.compareTo(a.$2));
    final total = usage.fold(0, (s, e) => s + e.$2);
    final top = usage.take(4).toList();
    final other = total - top.fold(0, (s, e) => s + e.$2);

    final accent = context.scheme.primary;
    final onS = context.scheme.onSurface;
    final colors = [
      accent,
      accent.withValues(alpha: 0.55),
      onS.withValues(alpha: 0.85),
      onS.withValues(alpha: 0.45),
      onS.withValues(alpha: 0.2),
    ];
    final entries = [...top, if (other > 0) ('Other', other)];

    return Panel(
      title: 'Memory by container',
      trailing: Text(
        total > 0 ? formatBytes(total) : '',
        style: context.text.bodySmall?.copyWith(fontFeatures: tabular),
      ),
      child: total == 0
          ? Text(
              'No running containers reporting memory.',
              style: context.text.bodySmall?.copyWith(
                color: context.scheme.onSurfaceVariant,
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: SizedBox(
                    height: 8,
                    child: Row(
                      children: [
                        for (var i = 0; i < entries.length; i++) ...[
                          if (i > 0) const SizedBox(width: 3),
                          Expanded(
                            flex: (entries[i].$2 * 1000 ~/ total).clamp(
                              1,
                              1000,
                            ),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: colors[i],
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < entries.length; i++)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 190),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: colors[i],
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '${entries[i].$1} '
                                '(${(entries[i].$2 / total * 100).round()}%)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
    );
  }
}

/// The containers an operator should look at first.
class AttentionList extends StatelessWidget {
  const AttentionList({
    super.key,
    required this.controller,
    required this.onOpen,
    required this.onShowAll,
  });

  final MonitorCubit controller;
  final ValueChanged<ContainerSummary> onOpen;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final items = controller.containers.where((c) => c.needsAttention).toList();
    final shown = items.take(4).toList();
    final ok = context.status.ok;

    return Panel(
      title: 'Needs attention',
      trailing: items.length > shown.length
          ? TextButton(
              onPressed: onShowAll,
              child: Text('View all ${items.length}'),
            )
          : null,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: items.isEmpty
          ? Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Icon(Icons.check_circle_outline, size: 18, color: ok),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'All containers look healthy.',
                      style: context.text.bodySmall,
                    ),
                  ),
                ],
              ),
            )
          : Column(
              children: [
                for (final c in shown)
                  Semantics(
                    button: true,
                    label: '${c.name}, ${c.state.label}. Open details',
                    excludeSemantics: true,
                    onTap: () => onOpen(c),
                    child: InkWell(
                      onTap: () => onOpen(c),
                      borderRadius: BorderRadius.circular(controlRadius),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    c.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.text.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    c.status,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.text.bodySmall?.copyWith(
                                      color: context.scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            StatusPill(
                              state: c.state,
                              health: c.health,
                              exitCode: c.exitCode,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
