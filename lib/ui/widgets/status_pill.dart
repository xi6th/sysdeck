import 'package:flutter/material.dart';

import '../../models/docker_models.dart';
import '../theme.dart';

/// State + health as text and an icon, never colour alone.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.state,
    required this.health,
    this.exitCode,
  });

  final RunState state;
  final Health health;
  final int? exitCode;

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    final (Color color, IconData icon, String label) = switch ((
      state,
      health,
    )) {
      (RunState.running, Health.unhealthy) => (
        c.bad,
        Icons.error_outline,
        'Unhealthy',
      ),
      (RunState.running, Health.starting) => (
        c.warn,
        Icons.hourglass_top,
        'Starting',
      ),
      (RunState.running, Health.healthy) => (
        c.ok,
        Icons.check_circle_outline,
        'Healthy',
      ),
      (RunState.running, _) => (c.ok, Icons.play_circle_outline, 'Running'),
      (RunState.restarting, _) => (c.bad, Icons.sync_problem, 'Restarting'),
      (RunState.paused, _) => (c.warn, Icons.pause_circle_outline, 'Paused'),
      (RunState.dead, _) => (c.bad, Icons.dangerous_outlined, 'Dead'),
      (RunState.exited, _) when (exitCode ?? 0) != 0 => (
        c.bad,
        Icons.cancel_outlined,
        'Exited $exitCode',
      ),
      (RunState.exited, _) => (c.idle, Icons.stop_circle_outlined, 'Exited'),
      _ => (c.idle, Icons.circle_outlined, state.label),
    };

    return Semantics(
      label: 'Status: $label',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.11),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
