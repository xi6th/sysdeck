import 'package:flutter/material.dart';
import 'widgets/blocs_builder.dart';

import '../data/docker_api.dart';
import '../models/docker_models.dart';
import '../models/metrics.dart';
import '../state/detail_cubit.dart';
import '../state/monitor_cubit.dart';
import 'container_actions.dart';
import 'container_menu.dart';
import 'format.dart';
import 'terminal_page.dart';
import 'theme.dart';
import 'widgets/callout.dart';
import 'widgets/skeleton.dart';
import 'widgets/message_panel.dart';
import 'widgets/meter_bar.dart';
import 'widgets/sparkline.dart';
import 'widgets/status_pill.dart';

class ContainerDetailPage extends StatefulWidget {
  const ContainerDetailPage({
    super.key,
    required this.monitor,
    required this.api,
    required this.id,
    this.onBack,
  });

  final MonitorCubit monitor;
  final DockerApi api;
  final String id;

  /// Set when the page sits inside the app shell (sidebar and top bar), which
  /// supplies the title bar; the page then draws no app bar of its own and
  /// goes back by calling this instead of popping a route.
  final VoidCallback? onBack;

  @override
  State<ContainerDetailPage> createState() => _ContainerDetailPageState();
}

class _ContainerDetailPageState extends State<ContainerDetailPage> {
  // Right-hand panel: logs, or a shell in the container. The terminal is
  // created on first use and then kept, so switching tabs does not drop it.
  _Pane _pane = _Pane.logs;
  bool _terminalUsed = false;

  void _showPane(_Pane p) => setState(() {
    _pane = p;
    if (p == _Pane.terminal) _terminalUsed = true;
  });

  late final DetailCubit _detail = DetailCubit(api: widget.api, id: widget.id);

  @override
  void dispose() {
    _detail.close();
    super.dispose();
  }

  void _back() {
    final cb = widget.onBack;
    if (cb != null) {
      cb();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [widget.monitor, _detail],
      builder: (context) {
        final summary = widget.monitor.containerById(widget.id);
        final d = _detail.detail;
        final name = d?.name ?? summary?.name ?? widget.id.substring(0, 12);

        if (widget.onBack != null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _EmbeddedHeader(
                name: name,
                onBack: widget.onBack!,
                onRefresh: _detail.refresh,
              ),
              Expanded(child: _body(context, summary, d)),
            ],
          );
        }
        return Scaffold(
          appBar: AppBar(
            title: Text(name, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                tooltip: 'Refresh now',
                onPressed: _detail.refresh,
                icon: const Icon(Icons.refresh),
              ),
              const SizedBox(width: 4),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(color: context.status.hairline),
            ),
          ),
          body: SafeArea(child: _body(context, summary, d)),
        );
      },
    );
  }

  Widget _body(
    BuildContext context,
    ContainerSummary? summary,
    ContainerDetail? d,
  ) {
    if (_detail.gone) {
      return MessagePanel(
        icon: Icons.delete_outline,
        title: 'This container was removed',
        body:
            'It no longer exists on the host, so there is nothing more to '
            'show.',
        actions: [
          FilledButton(
            onPressed: _back,
            child: const Text('Back to containers'),
          ),
        ],
      );
    }
    if (d == null) {
      if (_detail.error != null) {
        return MessagePanel(
          icon: Icons.link_off,
          tone: context.status.bad,
          title: 'Could not load this container',
          body: _detail.error!.message,
          hint: _detail.error!.hint,
          actions: [
            FilledButton(
              onPressed: _detail.refresh,
              child: const Text('Try again'),
            ),
          ],
        );
      }
      return const ListSkeleton(rows: 4);
    }

    final series = widget.monitor.seriesFor(widget.id);
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 900;
        final overview = _Overview(
          detail: d,
          summary: summary,
          series: series,
          running: d.state == RunState.running,
          actions: ContainerQuickBar(
            monitor: widget.monitor,
            id: widget.id,
            name: d.name,
            state: d.state,
            onDone: _detail.refresh,
            leading: [
              if (d.state == RunState.running)
                OutlinedButton.icon(
                  onPressed: () => _showPane(_Pane.terminal),
                  icon: const Icon(Icons.terminal, size: 18),
                  label: const Text('Terminal'),
                ),
              ContainerActionButton(
                monitor: widget.monitor,
                id: widget.id,
                name: d.name,
                state: d.state,
                labeled: true,
                onDone: _detail.refresh,
              ),
            ],
            trailing: [
              ContainerMenu(
                monitor: widget.monitor,
                id: widget.id,
                name: d.name,
                state: d.state,
                basicOnly: true,
                onDone: _detail.refresh,
                onRemoved: _back,
              ),
            ],
          ),
        );
        final api = widget.monitor.api;
        final logs = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (d.state == RunState.running || _terminalUsed)
              _PaneTabs(
                value: _pane,
                terminalEnabled: d.state == RunState.running,
                onChanged: _showPane,
              ),
            Expanded(
              child: IndexedStack(
                index: _pane == _Pane.logs ? 0 : 1,
                children: [
                  _LogPanel(controller: _detail),
                  if (_terminalUsed && api != null)
                    TerminalPage(
                      api: api,
                      containerId: widget.id,
                      name: d.name,
                      pane: true,
                    )
                  else
                    const SizedBox.shrink(),
                ],
              ),
            ),
          ],
        );

        if (wide) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 420,
                  child: SingleChildScrollView(child: overview),
                ),
                const SizedBox(width: 16),
                Expanded(child: logs),
              ],
            ),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              overview,
              const SizedBox(height: 16),
              SizedBox(height: 480, child: logs),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------

class _Overview extends StatelessWidget {
  const _Overview({
    required this.detail,
    required this.summary,
    required this.series,
    required this.running,
    required this.actions,
  });

  final ContainerDetail detail;
  final ContainerSummary? summary;
  final MetricSeries? series;
  final bool running;

  /// Start or Kill, depending on the container's state.
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    final d = detail;
    final c = context.status;
    final p = series?.latest;
    final pts = series?.points ?? const <MetricPoint>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            StatusPill(state: d.state, health: d.health, exitCode: d.exitCode),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                summary?.status ?? '',
                overflow: TextOverflow.ellipsis,
                style: context.text.bodySmall?.copyWith(
                  color: context.scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        actions,
        if (d.oomKilled) ...[
          const SizedBox(height: 12),
          Callout(
            color: c.bad,
            icon: Icons.memory,
            text: 'Killed for exceeding its memory limit (OOM).',
          ),
        ],
        if (d.health == Health.unhealthy) ...[
          const SizedBox(height: 12),
          Callout(
            color: c.bad,
            icon: Icons.error_outline,
            text:
                'Failing health check ${d.failingStreak} time'
                '${d.failingStreak == 1 ? '' : 's'} in a row.'
                '${d.lastHealthOutput != null && d.lastHealthOutput!.isNotEmpty ? '\n${d.lastHealthOutput}' : ''}',
          ),
        ],
        const SizedBox(height: 16),
        _pair(
          _Metric(
            label: 'CPU',
            value: running && p != null ? formatPercent(p.cpuPercent) : '—',
            sub: running ? 'of one core' : 'not running',
            chart: Sparkline(
              values: pts.map((e) => e.cpuPercent).toList(),
              color: context.scheme.primary,
              fill: true,
              height: 44,
            ),
          ),
          _Metric(
            label: 'Memory',
            value: running && p != null ? formatBytes(p.memUsed) : '—',
            sub: running && p != null && p.memLimit > 0
                ? '${p.memPercent.toStringAsFixed(1)}% of ${formatBytes(p.memLimit)}'
                : running
                ? 'no limit'
                : 'not running',
            meter: running && p != null && p.memLimit > 0
                ? p.memUsed / p.memLimit
                : null,
            chart: Sparkline(
              values: pts.map((e) => e.memUsed.toDouble()).toList(),
              maxY: p != null && p.memLimit > 0 ? p.memLimit.toDouble() : null,
              minMax: 1,
              color: context.scheme.primary,
              fill: true,
              height: 44,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _pair(
          _Metric(
            label: 'Network',
            value: running && p != null ? 'In ${formatRate(p.netRxRate)}' : '—',
            sub: running && p != null
                ? 'Out ${formatRate(p.netTxRate)}'
                : 'not running',
            foot: p != null
                ? 'total in ${formatBytes(p.netRx)}, out ${formatBytes(p.netTx)}'
                : null,
          ),
          _Metric(
            label: 'Block I/O',
            value: running && p != null
                ? 'Read ${formatRate(p.blockReadRate)}'
                : '—',
            sub: running && p != null
                ? 'Write ${formatRate(p.blockWriteRate)}'
                : 'not running',
            foot: p != null
                ? 'total read ${formatBytes(p.blockRead)}, write ${formatBytes(p.blockWrite)}'
                : null,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'DETAILS',
          style: context.text.labelSmall?.copyWith(
            color: context.scheme.onSurfaceVariant,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 6),
        _KeyValues(
          rows: [
            ('Image', d.image),
            ('ID', d.id.length > 12 ? d.id.substring(0, 12) : d.id),
            if (d.command.isNotEmpty) ('Command', d.command),
            if (summary != null && summary!.ports.isNotEmpty)
              ('Ports', summary!.ports.map((p) => p.label).join('\n')),
            if (d.networks.isNotEmpty) ('Networks', d.networks.join(', ')),
            ('Mounts', '${d.mountCount}'),
            if (d.startedAt != null) ('Started', _stamp(d.startedAt!)),
            if (!running && d.finishedAt != null)
              ('Finished', _stamp(d.finishedAt!)),
            if (!running) ('Exit code', '${d.exitCode}'),
            ('Restarts', '${d.restartCount}  (policy: ${d.restartPolicy})'),
            if (p != null) ('Processes', '${p.pids}'),
          ],
        ),
        if (d.mounts.isNotEmpty) ...[
          const SizedBox(height: 16),
          _Disclosure(
            title: 'Mounts',
            count: d.mounts.length,
            child: _KeyValues(
              rows: [
                for (final m in d.mounts)
                  (
                    m.type,
                    '${m.source.isEmpty ? '(anonymous)' : m.source}\n→ ${m.target}${m.readWrite ? '' : '  (read-only)'}',
                  ),
              ],
            ),
          ),
        ],
        if (d.env.isNotEmpty) ...[
          const SizedBox(height: 8),
          _EnvSection(env: d.env),
        ],
        if (d.labels.isNotEmpty) ...[
          const SizedBox(height: 8),
          _Disclosure(
            title: 'Labels',
            count: d.labels.length,
            child: _KeyValues(
              rows: [
                for (final e
                    in (d.labels.entries.toList()
                      ..sort((a, b) => a.key.compareTo(b.key))))
                  (e.key, e.value.isEmpty ? '—' : e.value),
              ],
              keyWidth: 150,
            ),
          ),
        ],
      ],
    );
  }

  /// Two cards side by side, stretched to the taller one.
  static Widget _pair(Widget a, Widget b) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: a),
        const SizedBox(width: 8),
        Expanded(child: b),
      ],
    ),
  );

  static String _stamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${formatClock(t)}';
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    required this.sub,
    this.chart,
    this.meter,
    this.foot,
  });

  final String label;
  final String value;
  final String sub;
  final Widget? chart;
  final double? meter;
  final String? foot;

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    final muted = context.text.bodySmall?.copyWith(
      color: context.scheme.onSurfaceVariant,
      fontFeatures: tabular,
    );
    return Semantics(
      container: true,
      label: '$label: $value, $sub',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.surfaceRaised,
          border: Border.all(color: c.hairline),
          borderRadius: BorderRadius.circular(cardRadius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label.toUpperCase(),
              style: context.text.labelSmall?.copyWith(
                color: context.scheme.onSurfaceVariant,
                letterSpacing: 0.8,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: context.text.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: tabular,
                ),
              ),
            ),
            Text(sub, style: muted),
            if (meter != null) ...[
              const SizedBox(height: 6),
              MeterBar(fraction: meter!),
            ],
            if (chart != null) ...[const SizedBox(height: 8), chart!],
            if (foot != null) ...[
              const SizedBox(height: 6),
              Text(foot!, style: muted?.copyWith(fontSize: 11)),
            ],
          ],
        ),
      ),
    );
  }
}

class _KeyValues extends StatelessWidget {
  const _KeyValues({required this.rows, this.keyWidth = 84});
  final List<(String, String)> rows;
  final double keyWidth;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final (k, v) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: keyWidth,
                  child: Text(
                    k,
                    style: context.text.bodySmall?.copyWith(
                      color: context.scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: SelectableText(
                    v,
                    style: context.text.bodySmall?.copyWith(
                      fontFamily: monoFont,
                      fontFamilyFallback: monoFamilies,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Collapsed-by-default section so long lists don't push everything down.
class _Disclosure extends StatelessWidget {
  const _Disclosure({
    required this.title,
    required this.count,
    required this.child,
  });
  final String title;
  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // The page sits on a painted backdrop; the tile needs its own Material or
    // its ripple is hidden behind it.
    return Material(
      type: MaterialType.transparency,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          dense: true,
          title: Text(
            '${title.toUpperCase()}  ·  $count',
            style: context.text.labelSmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
              letterSpacing: 0.8,
            ),
          ),
          children: [child],
        ),
      ),
    );
  }
}

/// Environment variables hold secrets, so values start hidden.
class _EnvSection extends StatefulWidget {
  const _EnvSection({required this.env});
  final List<String> env;

  @override
  State<_EnvSection> createState() => _EnvSectionState();
}

class _EnvSectionState extends State<_EnvSection> {
  bool _reveal = false;

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String)>[];
    for (final e in widget.env) {
      final i = e.indexOf('=');
      final k = i < 0 ? e : e.substring(0, i);
      final v = i < 0 ? '' : e.substring(i + 1);
      rows.add((k, _reveal ? v : '••••••••'));
    }
    return _Disclosure(
      title: 'Environment',
      count: rows.length,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _reveal = !_reveal),
              icon: Icon(
                _reveal
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 18,
              ),
              label: Text(_reveal ? 'Hide values' : 'Show values'),
            ),
          ),
          _KeyValues(rows: rows, keyWidth: 150),
        ],
      ),
    );
  }
}

// ---- logs -----------------------------------------------------------------

class _LogPanel extends StatefulWidget {
  const _LogPanel({required this.controller});
  final DetailCubit controller;

  @override
  State<_LogPanel> createState() => _LogPanelState();
}

class _LogPanelState extends State<_LogPanel> {
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final c = context.status;
    final q = _filter.text.trim().toLowerCase();
    final logs = q.isEmpty
        ? controller.logs
        : [
            for (final l in controller.logs)
              if (l.text.toLowerCase().contains(q)) l,
          ];
    final mono = TextStyle(
      fontFamily: monoFont,
      fontFamilyFallback: monoFamilies,
      fontSize: 12,
      height: 1.4,
      color: context.scheme.onSurface,
    );

    return Container(
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        border: Border.all(color: c.hairline),
        borderRadius: BorderRadius.circular(cardRadius),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
            child: Row(
              children: [
                Text(
                  'LOGS',
                  style: context.text.labelSmall?.copyWith(
                    color: context.scheme.onSurfaceVariant,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  controller.streaming ? 'live' : 'last ${controller.logLines}',
                  style: context.text.bodySmall?.copyWith(
                    color: controller.streaming
                        ? c.ok
                        : context.scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: TextField(
                      controller: _filter,
                      onChanged: (_) => setState(() {}),
                      style: context.text.bodySmall,
                      decoration: InputDecoration(
                        hintText: 'Filter lines',
                        isDense: true,
                        prefixIcon: const Icon(Icons.filter_list, size: 18),
                        suffixIcon: _filter.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Clear filter',
                                onPressed: () => setState(_filter.clear),
                                icon: const Icon(Icons.close, size: 16),
                              ),
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                Text('Follow', style: context.text.bodySmall),
                Switch(
                  value: controller.follow,
                  onChanged: (v) => controller.follow = v,
                ),
              ],
            ),
          ),
          Divider(color: c.hairline),
          Expanded(
            child: !controller.logsLoaded
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : logs.isEmpty
                ? Center(
                    child: Text(
                      q.isNotEmpty
                          ? 'No lines match the filter.'
                          : 'No log output yet.',
                      style: context.text.bodySmall?.copyWith(
                        color: context.scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : SelectionArea(
                    child: Align(
                      alignment: Alignment.topCenter,
                      // Reversed keeps the newest line pinned to the bottom of
                      // a long tail; shrinkWrap + top alignment keeps a short
                      // log at the top instead of floating at the bottom.
                      child: ListView.builder(
                        reverse: true,
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(12),
                        itemCount: logs.length,
                        itemBuilder: (context, i) {
                          final line = logs[logs.length - 1 - i];
                          final err = line.stream == LogStream.stderr;
                          return Text.rich(
                            TextSpan(
                              children: [
                                if (line.timestamp != null)
                                  TextSpan(
                                    text: '${formatClock(line.timestamp!)}  ',
                                    style: TextStyle(
                                      color: context.scheme.onSurfaceVariant,
                                    ),
                                  ),
                                TextSpan(
                                  text: line.text,
                                  style: err ? TextStyle(color: c.bad) : null,
                                ),
                              ],
                            ),
                            style: mono,
                          );
                        },
                      ),
                    ),
                  ),
          ),
          if ((controller.error ?? controller.logError) != null)
            Container(
              width: double.infinity,
              color: c.bad.withValues(alpha: 0.12),
              padding: const EdgeInsets.all(8),
              child: Text(
                '${controller.error != null ? 'Refresh' : 'Log stream'} failed: ${(controller.error ?? controller.logError)!.message}',
                style: context.text.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}

/// Title row used when the page is inside the app shell.
class _EmbeddedHeader extends StatelessWidget {
  const _EmbeddedHeader({
    required this.name,
    required this.onBack,
    required this.onRefresh,
  });
  final String name;
  final VoidCallback onBack;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Back to containers',
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.titleLarge,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Refresh now',
          onPressed: onRefresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
  );
}

enum _Pane { logs, terminal }

/// Switches the right-hand panel between the container's logs and a shell.
class _PaneTabs extends StatelessWidget {
  const _PaneTabs({
    required this.value,
    required this.terminalEnabled,
    required this.onChanged,
  });
  final _Pane value;
  final bool terminalEnabled;
  final ValueChanged<_Pane> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget tab(_Pane p, String label, IconData icon, {bool enabled = true}) {
      final on = value == p;
      return Semantics(
        button: true,
        selected: on,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: on
              ? context.scheme.primary.withValues(alpha: 0.1)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(controlRadius),
          child: InkWell(
            borderRadius: BorderRadius.circular(controlRadius),
            onTap: enabled ? () => onChanged(p) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: on
                        ? context.scheme.primary
                        : context.scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: context.text.bodyMedium?.copyWith(
                      fontSize: 13,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                      color: enabled
                          ? context.scheme.onSurface
                          : context.scheme.onSurfaceVariant.withValues(
                              alpha: 0.5,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          tab(_Pane.logs, 'Logs', Icons.notes),
          const SizedBox(width: 4),
          tab(
            _Pane.terminal,
            'Terminal',
            Icons.terminal,
            enabled: terminalEnabled,
          ),
        ],
      ),
    );
  }
}
