import 'package:flutter/material.dart';
import '../widgets/blocs_builder.dart';

import '../../models/docker_models.dart';
import '../../models/resources.dart';
import '../../state/compose_actions.dart';
import '../../state/monitor_cubit.dart';
import '../dialogs/confirm.dart';
import '../dialogs/output_dialog.dart';
import '../theme.dart';
import '../widgets/message_panel.dart';
import '../widgets/panel.dart';
import '../widgets/status_pill.dart';

/// Compose projects, rebuilt from container labels. Whole-project start,
/// stop and restart work on any host; up/down need the local compose CLI.
class ComposePage extends StatefulWidget {
  const ComposePage({
    super.key,
    required this.monitor,
    required this.actions,
    required this.onOpen,
  });
  final MonitorCubit monitor;
  final ComposeActions actions;
  final ValueChanged<ContainerSummary> onOpen;

  @override
  State<ComposePage> createState() => _ComposePageState();
}

class _ComposePageState extends State<ComposePage> {
  final _busy = <String>{};
  bool _cli = false;

  @override
  void initState() {
    super.initState();
    widget.actions.cliAvailable.then((v) {
      if (mounted) setState(() => _cli = v);
    });
  }

  Future<void> _op(ComposeProject p, ContainerOp op, String verb) async {
    setState(() => _busy.add(p.name));
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.actions.projectOp(p, op);
      messenger.showSnackBar(SnackBar(content: Text('$verb ${p.name}')));
    } on Object catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not ${verb.toLowerCase()} ${p.name}: $e'),
          duration: const Duration(seconds: 6),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(p.name));
    }
  }

  Future<void> _up(ComposeProject p) async {
    await showOutputDialog(
      context,
      title: 'Compose up: ${p.name}',
      output: widget.actions.up(p),
    );
    if (mounted) widget.monitor.refresh();
  }

  Future<void> _down(ComposeProject p) async {
    final r = await confirm(
      context,
      title: 'Take down ${p.name}?',
      body:
          'Stops and removes every container and network in this project. '
          'Named volumes and images are kept, so data survives.',
      action: 'Down',
    );
    if (r == null || !mounted) return;
    await showOutputDialog(
      context,
      title: 'Compose down: ${p.name}',
      output: widget.actions.down(p),
    );
    if (mounted) widget.monitor.refresh();
  }

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [widget.monitor],
      builder: (context) {
        final projects = ComposeProject.group(widget.monitor.containers);
        if (projects.isEmpty) {
          return const MessagePanel(
            icon: Icons.account_tree_outlined,
            title: 'No Compose projects',
            body:
                'Projects appear here when their containers were started '
                'with Docker Compose.',
            hint: 'docker compose up -d',
          );
        }
        return LayoutBuilder(
          builder: (context, box) {
            final pad = box.maxWidth < 600 ? 12.0 : 20.0;
            return ListView.separated(
              padding: EdgeInsets.fromLTRB(pad, 16, pad, 88),
              itemCount: projects.length,
              separatorBuilder: (_, _) => const SizedBox(height: 16),
              itemBuilder: (context, i) => _ProjectCard(
                project: projects[i],
                busy: _busy.contains(projects[i].name),
                cli: _cli,
                onOpen: widget.onOpen,
                onStart: () => _op(projects[i], ContainerOp.start, 'Started'),
                onStop: () => _op(projects[i], ContainerOp.stop, 'Stopped'),
                onRestart: () =>
                    _op(projects[i], ContainerOp.restart, 'Restarted'),
                onUp: () => _up(projects[i]),
                onDown: () => _down(projects[i]),
              ),
            );
          },
        );
      },
    );
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    required this.project,
    required this.busy,
    required this.cli,
    required this.onOpen,
    required this.onStart,
    required this.onStop,
    required this.onRestart,
    required this.onUp,
    required this.onDown,
  });

  final ComposeProject project;
  final bool busy, cli;
  final ValueChanged<ContainerSummary> onOpen;
  final VoidCallback onStart, onStop, onRestart, onUp, onDown;

  @override
  Widget build(BuildContext context) {
    final p = project;
    final c = context.status;
    final muted = context.scheme.onSurfaceVariant;
    final allUp = p.running == p.containers.length;
    final anyDown = p.containers.any(
      (x) => x.state == RunState.exited || x.state == RunState.created,
    );
    final anyLive = p.running > 0;

    final actions = Wrap(
      spacing: 4,
      children: [
        if (busy)
          const SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else ...[
          TextButton.icon(
            onPressed: anyDown ? onStart : null,
            icon: const Icon(Icons.play_arrow, size: 18),
            label: const Text('Start all'),
          ),
          TextButton.icon(
            onPressed: anyLive ? onStop : null,
            icon: const Icon(Icons.stop, size: 18),
            label: const Text('Stop all'),
          ),
          TextButton.icon(
            onPressed: anyLive ? onRestart : null,
            icon: const Icon(Icons.restart_alt, size: 18),
            label: const Text('Restart'),
          ),
          if (cli)
            PopupMenuButton<String>(
              tooltip: 'Compose commands for ${p.name}',
              icon: const Icon(Icons.more_vert),
              onSelected: (v) => v == 'up' ? onUp() : onDown(),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'up',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.rocket_launch_outlined),
                    title: Text('Up (create and start)'),
                  ),
                ),
                PopupMenuItem(
                  value: 'down',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.delete_sweep_outlined),
                    title: Text('Down…'),
                  ),
                ),
              ],
            ),
        ],
      ],
    );

    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.account_tree_outlined, size: 20, color: muted),
                    const SizedBox(width: 10),
                    Text(
                      p.name,
                      style: context.text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 10),
                    PillBadge(
                      '${p.running}/${p.containers.length} running',
                      color: allUp ? c.ok : (anyLive ? c.warn : c.idle),
                    ),
                    if (p.anyAttention) ...[
                      const SizedBox(width: 6),
                      PillBadge('Needs attention', color: c.bad),
                    ],
                  ],
                ),
                actions,
              ],
            ),
          ),
          if (p.workingDir != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                p.workingDir!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.bodySmall?.copyWith(
                  color: muted,
                  fontFamily: monoFont,
                  fontFamilyFallback: monoFamilies,
                ),
              ),
            ),
          Divider(height: 1, color: c.hairline),
          for (var i = 0; i < p.containers.length; i++) ...[
            if (i > 0) Divider(height: 1, color: c.hairline),
            _ServiceRow(c: p.containers[i], onOpen: onOpen),
          ],
        ],
      ),
    );
  }
}

class _ServiceRow extends StatelessWidget {
  const _ServiceRow({required this.c, required this.onOpen});
  final ContainerSummary c;
  final ValueChanged<ContainerSummary> onOpen;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    return InkWell(
      onTap: () => onOpen(c),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c.composeService ?? c.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${c.name} · ${c.image}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall?.copyWith(color: muted),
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
              Icon(Icons.chevron_right, color: muted),
            ],
          ),
        ),
      ),
    );
  }
}
