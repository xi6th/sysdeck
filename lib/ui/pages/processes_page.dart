import 'package:flutter/material.dart';
import '../widgets/blocs_builder.dart';
import 'package:flutter/services.dart';

import '../../models/docker_models.dart';
import '../../models/system_process.dart';
import '../../state/monitor_cubit.dart';
import '../../state/process_cubit.dart';
import '../dialogs/confirm.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets/message_panel.dart';
import '../widgets/meter_bar.dart';
import '../widgets/panel.dart';
import '../widgets/usage_color.dart';
import 'resource_page.dart';

/// Processes running on this computer, next to the Docker pages. Processes
/// that belong to a container say which one and open it on tap.
class ProcessesPage extends StatefulWidget {
  const ProcessesPage({
    super.key,
    required this.controller,
    required this.monitor,
    required this.onOpenContainer,
  });

  final ProcessCubit controller;
  final MonitorCubit monitor;
  final void Function(ContainerSummary) onOpenContainer;

  @override
  State<ProcessesPage> createState() => _ProcessesPageState();
}

class _ProcessesPageState extends State<ProcessesPage> {
  static const _step = 100;
  int _shown = _step;

  /// Programs whose processes are listed under them.
  final _open = <String>{};
  ProcessCubit get _c => widget.controller;

  ContainerSummary? _container(SystemProcess p) {
    final id = p.containerId;
    if (id == null) return null;
    for (final c in widget.monitor.containers) {
      if (c.id == id || id.startsWith(c.id)) return c;
    }
    return null;
  }

  Future<void> _stop(SystemProcess p, {required bool force}) async {
    final r = await confirm(
      context,
      title: force ? 'Force kill ${p.name}?' : 'Stop ${p.name}?',
      body: force
          ? 'Ends process ${p.pid} immediately. It gets no chance to save '
                'its work or clean up.'
          : 'Asks process ${p.pid} to shut down (SIGTERM). Programs usually '
                'save their work and exit.',
      action: force ? 'Force kill' : 'Stop process',
    );
    if (r == null || !mounted) return;
    await report(
      context,
      () => _c.stop(p, force: force),
      success:
          '${force ? 'Killed' : 'Asked'} ${p.name} (${p.pid})'
          '${force ? '' : ' to stop'}',
      failure: 'Could not stop ${p.name}',
    );
  }

  Widget _menu(SystemProcess p) {
    final can = _c.canStop(p);
    return PopupMenuButton<String>(
      tooltip: 'Actions for ${p.name}',
      icon: const Icon(Icons.more_vert, size: 20),
      onSelected: (v) {
        switch (v) {
          case 'stop':
            _stop(p, force: false);
          case 'kill':
            _stop(p, force: true);
          case 'cmd':
            Clipboard.setData(ClipboardData(text: p.command));
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Copied command')));
          case 'pid':
            Clipboard.setData(ClipboardData(text: '${p.pid}'));
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('Copied PID ${p.pid}')));
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'stop',
          enabled: can,
          child: const Text('Stop (SIGTERM)'),
        ),
        PopupMenuItem(
          value: 'kill',
          enabled: can,
          child: const Text('Force kill (SIGKILL)'),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'pid', child: Text('Copy PID')),
        const PopupMenuItem(value: 'cmd', child: Text('Copy command')),
      ],
    );
  }

  /// Only warm and hot values get a colour, so the list stays calm.
  Map<String, Color> _tones(SystemProcess p) => _tonesFor(p.cpu, p.rssBytes);

  Map<String, Color> _tonesFor(double cpuPercent, int rss) {
    final total = _c.stats?.memTotal ?? 0;
    Color? tone(Level l) => l == Level.ok ? null : l.color(context);
    final cpu = tone(
      cpuPercent >= 80
          ? Level.bad
          : cpuPercent >= 40
          ? Level.warn
          : Level.ok,
    );
    final memFrac = total == 0 ? 0.0 : rss / total;
    final mem = tone(
      memFrac >= 0.25
          ? Level.bad
          : memFrac >= 0.1
          ? Level.warn
          : Level.ok,
    );
    return {'CPU': ?cpu, 'Memory': ?mem};
  }

  Future<void> _stopGroup(ProcessGroup g, {required bool force}) async {
    final mine = g.members.where(_c.canStop).length;
    final r = await confirm(
      context,
      title: force ? 'Force kill all ${g.name}?' : 'Stop all ${g.name}?',
      body:
          '${force ? 'Ends' : 'Asks'} $mine of the ${g.count} ${g.name} '
          'processes ${force ? 'immediately (SIGKILL), with no chance to '
                    'save' : 'to shut down (SIGTERM)'}. '
          '${mine < g.count ? 'The rest are not yours and are left alone. ' : ''}'
          'Anything they have open may close.',
      action: force ? 'Force kill all' : 'Stop all',
    );
    if (r == null || !mounted) return;
    await report(
      context,
      () => _c.stopAll(g.members, force: force),
      success: '${force ? 'Killed' : 'Asked'} ${g.name} to stop',
      failure: 'Could not stop ${g.name}',
    );
  }

  ResourceRowData _groupRow(ProcessGroup g) {
    final open = _open.contains(g.name);
    final total = _c.stats?.memTotal ?? 0;
    final share = total == 0 ? 0.0 : g.rssBytes / total;
    final users = g.users.toList()..sort();
    final containers = g.containerIds.length;
    final canStopAny = g.members.any(_c.canStop);
    return ResourceRowData(
      id: 'group:${g.name}',
      icon: open ? Icons.expand_more : Icons.chevron_right,
      title: g.name,
      subtitle: g.executable,
      badges: [
        PillBadge('${g.count} processes', color: context.accentText),
        PillBadge(
          '${(share * 100).toStringAsFixed(share >= 0.1 ? 0 : 1)}% of memory',
        ),
        if (containers > 0)
          PillBadge(
            containers == 1 ? 'in a container' : 'in $containers containers',
            color: context.accentText,
          ),
      ],
      meta: [
        ('Processes', '${g.count}'),
        ('CPU', '${g.cpu.toStringAsFixed(1)}%'),
        ('Memory', formatBytes(g.rssBytes)),
        (
          'User',
          users.length == 1
              ? users.first
              : '${users.first} +${users.length - 1}',
        ),
      ],
      tones: _tonesFor(g.cpu, g.rssBytes),
      menu: PopupMenuButton<String>(
        tooltip: 'Actions for all ${g.name}',
        icon: const Icon(Icons.more_vert, size: 20),
        onSelected: (v) {
          switch (v) {
            case 'stop':
              _stopGroup(g, force: false);
            case 'kill':
              _stopGroup(g, force: true);
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'stop',
            enabled: canStopAny,
            child: Text('Stop all ${g.count} (SIGTERM)'),
          ),
          PopupMenuItem(
            value: 'kill',
            enabled: canStopAny,
            child: Text('Force kill all ${g.count} (SIGKILL)'),
          ),
        ],
      ),
      onTap: () => setState(() {
        if (!_open.remove(g.name)) _open.add(g.name);
      }),
    );
  }

  ResourceRowData _row(SystemProcess p, {double indent = 0}) {
    final c = _container(p);
    final contLabel = c?.name ?? (p.inContainer ? 'container' : null);
    return ResourceRowData(
      indent: indent,
      id: '${p.pid}',
      icon: p.inContainer ? Icons.inventory_2_outlined : Icons.memory_outlined,
      title: p.name,
      subtitle: p.command,
      badges: [
        if (contLabel != null) PillBadge(contLabel, color: context.accentText),
        if (p.state == 'Z') PillBadge('Zombie', color: context.status.bad),
      ],
      meta: [
        ('PID', '${p.pid}'),
        ('CPU', '${p.cpu.toStringAsFixed(1)}%'),
        ('Memory', formatBytes(p.rssBytes)),
        ('User', p.user),
      ],
      tones: _tones(p),
      menu: _menu(p),
      onTap: c == null ? null : () => widget.onOpenContainer(c),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_c.supported) {
      return const MessagePanel(
        icon: Icons.memory_outlined,
        title: 'Processes are not available here',
        body:
            'Listing system processes needs Linux. The Docker pages work '
            'as usual.',
      );
    }
    return BlocsBuilder(
      blocs: [_c, widget.monitor],
      builder: (context) {
        return ResourcePage(
          noun: 'processes',
          title: 'System processes',
          eyebrow: 'THIS COMPUTER',
          blocs: [_c],
          refresh: _c.refresh,
          poll: const Duration(seconds: 2),
          loaded: () => _c.loaded,
          error: () => _c.error,
          total: () => _c.all.length,
          searchHint: 'Search by name, command, user or PID',
          header: _Summary(controller: _c),
          filters: [
            _SortMenu(controller: _c),
            FilterChip(
              label: const Text('Group by program'),
              tooltip: 'Add up the processes of each program',
              selected: _c.grouped,
              onSelected: (v) => setState(() {
                _shown = _step;
                _c.setGrouped(v);
              }),
            ),
            FilterChip(
              label: const Text('Mine'),
              tooltip: 'Only processes that belong to you',
              selected: _c.mineOnly,
              onSelected: (v) => setState(() {
                _shown = _step;
                _c.setMineOnly(v);
              }),
            ),
            FilterChip(
              label: const Text('In containers'),
              selected: _c.containersOnly,
              onSelected: (v) => setState(() {
                _shown = _step;
                _c.setContainersOnly(v);
              }),
            ),
          ],
          actions: const [],
          empty: const MessagePanel(
            icon: Icons.memory_outlined,
            title: 'No processes found',
            body: 'The system returned an empty process list.',
          ),
          rows: (q) {
            if (!_c.grouped) {
              return [for (final p in _c.view(q).take(_shown)) _row(p)];
            }
            final out = <ResourceRowData>[];
            for (final g in _c.groups(q).take(_shown)) {
              // A program with one process needs no group around it.
              if (g.count == 1) {
                out.add(_row(g.members.first));
                continue;
              }
              out.add(_groupRow(g));
              // A search shows the matches without making you open them.
              if (_open.contains(g.name) || q.trim().isNotEmpty) {
                for (final p in g.members) {
                  out.add(_row(p, indent: 28));
                }
              }
            }
            return out;
          },
          footer: Builder(
            builder: (context) {
              final total = _c.grouped
                  ? _c.groups('').length
                  : _c.view('').length;
              if (_shown >= total) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Center(
                  child: OutlinedButton(
                    onPressed: () => setState(() => _shown += _step),
                    child: Text('Show more ($_shown of $total)'),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _SortMenu extends StatelessWidget {
  const _SortMenu({required this.controller});
  final ProcessCubit controller;

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      menuChildren: [
        for (final s in ProcessSort.values)
          MenuItemButton(
            leadingIcon: Icon(
              s == controller.sort ? Icons.check : null,
              size: 18,
            ),
            onPressed: () => controller.setSort(s),
            child: Text(s.label),
          ),
      ],
      builder: (context, menu, _) => OutlinedButton.icon(
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.sort, size: 18),
        label: Text('Sort: ${controller.sort.label}'),
      ),
    );
  }
}

/// CPU, memory, load and process count, as one row of tiles.
class _Summary extends StatelessWidget {
  const _Summary({required this.controller});
  final ProcessCubit controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.stats;
    if (s == null) return const SizedBox.shrink();
    Widget tile(String label, String value, {double? fraction, String? sub}) {
      return Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: context.text.labelMedium?.copyWith(
                color: context.scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: context.text.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
                fontFeatures: tabular,
              ),
            ),
            if (fraction != null) ...[
              const SizedBox(height: 8),
              MeterBar(fraction: fraction, coded: true),
            ],
            if (sub != null) ...[
              const SizedBox(height: 6),
              Text(
                sub,
                style: context.text.bodySmall?.copyWith(
                  color: context.scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      );
    }

    final tiles = [
      tile(
        'CPU',
        '${s.cpuPercent.toStringAsFixed(0)}%',
        fraction: s.cpuPercent / 100,
        sub: '${s.cores} cores',
      ),
      tile(
        'Memory',
        formatBytes(s.memUsed),
        fraction: s.memFraction,
        sub: 'of ${formatBytes(s.memTotal)}',
      ),
      tile(
        'Load average',
        s.load1.toStringAsFixed(2),
        sub:
            '${s.load5.toStringAsFixed(2)} · ${s.load15.toStringAsFixed(2)} '
            '(5 and 15 min)',
      ),
      tile(
        'Processes',
        '${controller.all.length}',
        sub: 'Up ${formatDuration(s.uptime)}',
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 900 ? 4 : 2;
        final w = (box.maxWidth - (cols - 1) * 12) / cols;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [for (final t in tiles) SizedBox(width: w, child: t)],
        );
      },
    );
  }
}
