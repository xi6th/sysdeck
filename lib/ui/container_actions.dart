import 'package:flutter/material.dart';
import 'widgets/blocs_builder.dart';

import '../data/docker_exception.dart';
import '../models/docker_models.dart';
import '../state/monitor_cubit.dart';
import 'theme.dart';

bool canStart(RunState s) => s == RunState.exited || s == RunState.created;
bool canKill(RunState s) =>
    s == RunState.running || s == RunState.restarting || s == RunState.paused;

/// Start (stopped containers) or Kill (running ones), with confirmation for
/// kill and a snackbar with the outcome. Compact icon by default, or a
/// labelled button when [labeled].
class ContainerActionButton extends StatelessWidget {
  const ContainerActionButton({
    super.key,
    required this.monitor,
    required this.id,
    required this.name,
    required this.state,
    this.labeled = false,
    this.onDone,
  });

  final MonitorCubit monitor;
  final String id;
  final String name;
  final RunState state;
  final bool labeled;

  /// Called after the action finished (success or failure).
  final VoidCallback? onDone;

  Future<void> _start(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await monitor.start(id);
      messenger.showSnackBar(SnackBar(content: Text('Started $name')));
    } on DockerException catch (e) {
      messenger.showSnackBar(_failure('Could not start $name', e));
    }
    onDone?.call();
  }

  Future<void> _kill(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _KillDialog(name: name),
    );
    if (ok != true) return;
    try {
      await monitor.kill(id);
      messenger.showSnackBar(SnackBar(content: Text('Killed $name')));
    } on DockerException catch (e) {
      messenger.showSnackBar(_failure('Could not kill $name', e));
    }
    onDone?.call();
  }

  SnackBar _failure(String title, DockerException e) => SnackBar(
    content: Text('$title: ${e.message}${e.hint != null ? ' ${e.hint}' : ''}'),
    duration: const Duration(seconds: 6),
  );

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [monitor],
      builder: (context) {
        final bad = context.status.bad;
        if (monitor.isBusy(id)) {
          return Semantics(
            label: 'Working on $name',
            liveRegion: true,
            child: const SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          );
        }
        if (canStart(state)) {
          return labeled
              ? FilledButton.icon(
                  onPressed: () => _start(context),
                  icon: const Icon(Icons.play_arrow, size: 18),
                  label: const Text('Start'),
                )
              : IconButton(
                  tooltip: 'Start $name',
                  onPressed: () => _start(context),
                  icon: Icon(
                    Icons.play_arrow_rounded,
                    color: context.scheme.primary,
                  ),
                );
        }
        if (canKill(state)) {
          return labeled
              ? OutlinedButton.icon(
                  onPressed: () => _kill(context),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: bad,
                    side: BorderSide(color: bad.withValues(alpha: 0.5)),
                  ),
                  icon: const Icon(Icons.power_settings_new, size: 18),
                  label: const Text('Kill'),
                )
              : IconButton(
                  tooltip: 'Kill $name',
                  onPressed: () => _kill(context),
                  icon: Icon(Icons.power_settings_new, color: bad),
                );
        }
        return const SizedBox(width: 44, height: 44);
      },
    );
  }
}

class _KillDialog extends StatelessWidget {
  const _KillDialog({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 440),
      title: Text('Kill $name?'),
      content: const Text(
        'This sends SIGKILL immediately. The container\'s processes get no '
        'chance to shut down cleanly, so unsaved work or open connections '
        'can be lost. You can start it again afterwards.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: context.status.bad,
            // White on the lighter dark-mode red would not reach contrast.
            foregroundColor: dark ? const Color(0xFF1A0505) : Colors.white,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Kill container'),
        ),
      ],
    );
  }
}
