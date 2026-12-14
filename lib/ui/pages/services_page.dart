import 'package:flutter/material.dart';
import '../widgets/blocs_builder.dart';

import '../../models/host_metrics.dart';
import '../../state/host_cubit.dart';
import '../theme.dart';
import '../widgets/message_panel.dart';
import '../widgets/panel.dart';
import 'resource_page.dart';

/// systemd services, failed ones first and in red. Read-only: starting and
/// stopping services needs administrator rights, so it stays in the shell.
class ServicesPage extends StatefulWidget {
  const ServicesPage({super.key, required this.controller});
  final HostCubit controller;

  @override
  State<ServicesPage> createState() => _ServicesPageState();
}

enum _Show { all, running, failed }

class _ServicesPageState extends State<ServicesPage> {
  _Show _show = _Show.all;
  HostCubit get _c => widget.controller;

  Color _tone(BuildContext context, ServiceUnit u) => u.failed
      ? context.status.bad
      : u.running
      ? context.status.ok
      : context.status.idle;

  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      noun: 'services',
      title: 'Services',
      eyebrow: 'THIS COMPUTER',
      blocs: [_c],
      refresh: _c.refreshServices,
      poll: const Duration(seconds: 10),
      loaded: () => _c.servicesLoaded,
      error: () => _c.servicesError,
      total: () => _c.services.length,
      searchHint: 'Search services',
      header: BlocsBuilder(
        blocs: [_c],
        builder: (context) {
          final failed = _c.services.where((u) => u.failed).length;
          final running = _c.services.where((u) => u.running).length;
          return Panel(
            child: Wrap(
              spacing: 24,
              runSpacing: 8,
              children: [
                _count(context, '$running', 'running', context.status.ok),
                _count(
                  context,
                  '$failed',
                  'failed',
                  failed > 0 ? context.status.bad : context.status.idle,
                ),
                _count(
                  context,
                  '${_c.services.length - running - failed}',
                  'inactive',
                  context.status.idle,
                ),
              ],
            ),
          );
        },
      ),
      filters: [
        for (final (v, label) in [
          (_Show.all, 'All'),
          (_Show.running, 'Running'),
          (_Show.failed, 'Failed'),
        ])
          ChoiceChip(
            label: Text(label),
            selected: _show == v,
            onSelected: (_) => setState(() => _show = v),
          ),
      ],
      actions: const [],
      empty: const MessagePanel(
        icon: Icons.settings_suggest_outlined,
        title: 'No services found',
        body: 'systemd reported no service units.',
      ),
      rows: (q) {
        final list =
            _c.services.where((u) {
              if (_show == _Show.running && !u.running) return false;
              if (_show == _Show.failed && !u.failed) return false;
              return q.isEmpty ||
                  u.name.toLowerCase().contains(q) ||
                  u.description.toLowerCase().contains(q);
            }).toList()..sort((a, b) {
              int rank(ServiceUnit u) => u.failed
                  ? 0
                  : u.running
                  ? 1
                  : 2;
              final r = rank(a).compareTo(rank(b));
              return r != 0 ? r : a.name.compareTo(b.name);
            });
        return [
          for (final u in list.take(300))
            ResourceRowData(
              id: u.name,
              icon: u.failed
                  ? Icons.error_outline
                  : u.running
                  ? Icons.play_circle_outline
                  : Icons.pause_circle_outline,
              leadingColor: _tone(context, u),
              title: u.name,
              subtitle: u.description,
              badges: [
                PillBadge(
                  u.failed ? 'failed' : u.sub,
                  color: _tone(context, u),
                ),
              ],
              meta: [('State', u.active), ('Detail', u.sub)],
            ),
        ];
      },
    );
  }

  Widget _count(BuildContext context, String n, String label, Color c) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: c, shape: BoxShape.circle),
      ),
      const SizedBox(width: 8),
      Text(
        n,
        style: context.text.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          fontFeatures: tabular,
        ),
      ),
      const SizedBox(width: 6),
      Text(
        label,
        style: context.text.bodyMedium?.copyWith(
          color: context.scheme.onSurfaceVariant,
        ),
      ),
    ],
  );
}
