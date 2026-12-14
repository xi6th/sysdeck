import 'package:flutter/material.dart';
import 'widgets/blocs_builder.dart';

import '../models/docker_models.dart';
import '../state/monitor_cubit.dart';
import 'dialogs/confirm.dart';
import 'terminal_page.dart';
import 'theme.dart';

enum ContainerCmd { terminal, stop, restart, pause, resume, rename, remove }

/// Runs one operation with its confirmation and result snackbar. Returns
/// true if the container was removed.
Future<bool> runContainerCommand(
  BuildContext context,
  MonitorCubit monitor, {
  required String id,
  required String name,
  required RunState state,
  required ContainerCmd cmd,
}) async {
  final live =
      state == RunState.running ||
      state == RunState.paused ||
      state == RunState.restarting;
  var removed = false;
  switch (cmd) {
    case ContainerCmd.terminal:
      final api = monitor.api;
      if (api != null) {
        await openTerminal(context, api: api, containerId: id, name: name);
      }
    case ContainerCmd.stop:
      await report(
        context,
        () => monitor.perform(id, ContainerOp.stop),
        success: 'Stopped $name',
        failure: 'Could not stop $name',
      );
    case ContainerCmd.restart:
      await report(
        context,
        () => monitor.perform(id, ContainerOp.restart),
        success: 'Restarted $name',
        failure: 'Could not restart $name',
      );
    case ContainerCmd.pause:
      await report(
        context,
        () => monitor.perform(id, ContainerOp.pause),
        success: 'Paused $name',
        failure: 'Could not pause $name',
      );
    case ContainerCmd.resume:
      await report(
        context,
        () => monitor.perform(id, ContainerOp.unpause),
        success: 'Resumed $name',
        failure: 'Could not resume $name',
      );
    case ContainerCmd.rename:
      final next = await promptText(
        context,
        title: 'Rename container',
        label: 'New name',
        action: 'Rename',
        initial: name,
        validate: (v) => RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]*$').hasMatch(v)
            ? null
            : 'Use letters, digits, "_", "." or "-".',
      );
      if (next == null || next == name || !context.mounted) return false;
      await report(
        context,
        () => monitor.rename(id, next),
        success: 'Renamed to $next',
        failure: 'Could not rename $name',
      );
    case ContainerCmd.remove:
      final r = await confirm(
        context,
        title: 'Remove $name?',
        body: live
            ? 'It is still running, so Docker will kill it first. The '
                  'container and its writable layer are deleted for good.'
            : 'The container and its writable layer are deleted for good. '
                  'Its image stays.',
        action: 'Remove container',
        checkbox: 'Also delete its anonymous volumes',
      );
      if (r == null || !context.mounted) return false;
      final ok = await report(
        context,
        () => monitor.perform(id, ContainerOp.remove, removeVolumes: r.checked),
        success: 'Removed $name',
        failure: 'Could not remove $name',
      );
      removed = ok;
  }
  return removed;
}

/// Overflow menu with the less frequent container operations. Start and Kill
/// stay on [ContainerActionButton]; this holds Stop, Restart, Pause/Resume,
/// Rename and Remove.
class ContainerMenu extends StatelessWidget {
  const ContainerMenu({
    super.key,
    required this.monitor,
    required this.id,
    required this.name,
    required this.state,
    this.onDone,
    this.onRemoved,
    this.basicOnly = false,
  });

  /// Only Rename and Remove, for places that show the rest as buttons.
  final bool basicOnly;

  final MonitorCubit monitor;
  final String id;
  final String name;
  final RunState state;

  /// After any operation, successful or not.
  final VoidCallback? onDone;

  /// After the container was deleted.
  final VoidCallback? onRemoved;

  bool get _live =>
      state == RunState.running ||
      state == RunState.paused ||
      state == RunState.restarting;

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [monitor],
      builder: (context) {
        final busy = monitor.isBusy(id);
        PopupMenuItem<ContainerCmd> item(
          ContainerCmd c,
          IconData icon,
          String label,
        ) => PopupMenuItem(
          value: c,
          child: Row(
            children: [
              Icon(icon, size: 18, color: context.scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Text(label),
            ],
          ),
        );
        return PopupMenuButton<ContainerCmd>(
          tooltip: 'More actions for $name',
          enabled: !busy,
          icon: const Icon(Icons.more_vert),
          onSelected: (c) async {
            final gone = await runContainerCommand(
              context,
              monitor,
              id: id,
              name: name,
              state: state,
              cmd: c,
            );
            onDone?.call();
            if (gone) onRemoved?.call();
          },
          itemBuilder: (_) => [
            if (!basicOnly && state == RunState.running)
              item(ContainerCmd.terminal, Icons.terminal, 'Open terminal'),
            if (!basicOnly &&
                (state == RunState.running || state == RunState.restarting))
              item(ContainerCmd.stop, Icons.stop_outlined, 'Stop'),
            if (!basicOnly && _live)
              item(ContainerCmd.restart, Icons.restart_alt, 'Restart'),
            if (!basicOnly && state == RunState.running)
              item(ContainerCmd.pause, Icons.pause_circle_outline, 'Pause'),
            if (!basicOnly && state == RunState.paused)
              item(ContainerCmd.resume, Icons.play_circle_outline, 'Resume'),
            item(ContainerCmd.rename, Icons.edit_outlined, 'Rename…'),
            const PopupMenuDivider(),
            item(ContainerCmd.remove, Icons.delete_outline, 'Remove…'),
          ],
        );
      },
    );
  }
}

/// Labelled Stop / Restart / Pause buttons for the detail page.
class ContainerQuickBar extends StatelessWidget {
  const ContainerQuickBar({
    super.key,
    required this.monitor,
    required this.id,
    required this.name,
    required this.state,
    this.onDone,
    this.leading = const [],
    this.trailing = const [],
  });

  final MonitorCubit monitor;
  final String id;
  final String name;
  final RunState state;
  final VoidCallback? onDone;

  /// Placed in the same wrapping row, before and after the buttons.
  final List<Widget> leading, trailing;

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [monitor],
      builder: (context) {
        final busy = monitor.isBusy(id);
        Widget button(ContainerCmd cmd, IconData icon, String label) =>
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () async {
                      await runContainerCommand(
                        context,
                        monitor,
                        id: id,
                        name: name,
                        state: state,
                        cmd: cmd,
                      );
                      onDone?.call();
                    },
              icon: Icon(icon, size: 18),
              label: Text(label),
            );
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ...leading,
            if (state == RunState.running || state == RunState.restarting)
              button(ContainerCmd.stop, Icons.stop_outlined, 'Stop'),
            if (state == RunState.running ||
                state == RunState.restarting ||
                state == RunState.paused)
              button(ContainerCmd.restart, Icons.restart_alt, 'Restart'),
            if (state == RunState.running)
              button(ContainerCmd.pause, Icons.pause, 'Pause'),
            if (state == RunState.paused)
              button(ContainerCmd.resume, Icons.play_arrow, 'Resume'),
            ...trailing,
          ],
        );
      },
    );
  }
}
