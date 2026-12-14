import 'package:flutter/material.dart';

import '../../models/resources.dart';
import '../../state/resources_cubit.dart';
import '../dialogs/confirm.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets/message_panel.dart';
import '../widgets/panel.dart';
import 'resource_page.dart';

class VolumesPage extends StatefulWidget {
  const VolumesPage({super.key, required this.resources});
  final ResourcesCubit resources;

  @override
  State<VolumesPage> createState() => _VolumesPageState();
}

class _VolumesPageState extends State<VolumesPage> {
  bool _unusedOnly = false;
  ResourcesCubit get _r => widget.resources;

  bool _unused(DockerVolume v) => v.refCount == 0;

  Future<void> _create() async {
    final name = await promptText(
      context,
      title: 'Create volume',
      label: 'Volume name',
      action: 'Create',
      hint: 'pgdata',
      validate: (v) => RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]*$').hasMatch(v)
          ? null
          : 'Use letters, digits, "_", "." or "-".',
    );
    if (name == null || !mounted) return;
    await report(
      context,
      () => _r.createVolume(name),
      success: 'Created $name',
      failure: 'Could not create $name',
    );
  }

  Future<void> _remove(DockerVolume v) async {
    final inUse = (v.refCount ?? 0) > 0;
    final r = await confirm(
      context,
      title: 'Delete ${v.name}?',
      body: inUse
          ? 'A container still uses this volume, so Docker will refuse. '
                'Remove that container first.'
          : 'All data in this volume is deleted and cannot be recovered.',
      action: 'Delete volume',
    );
    if (r == null || !mounted) return;
    await report(
      context,
      () => _r.removeVolume(v),
      success: 'Deleted ${v.name}',
      failure: 'Could not delete ${v.name}',
    );
  }

  Future<void> _prune() async {
    final gone = _r.volumes.where(_unused).toList();
    if (gone.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Every volume is in use.')));
      return;
    }
    final r = await confirm(
      context,
      title: 'Delete ${gone.length} unused volumes?',
      body:
          'Deletes every volume no container refers to, with all of its '
          'data. This cannot be undone.\n\n'
          '${gone.take(6).map((v) => v.name).join(', ')}'
          '${gone.length > 6 ? ' and ${gone.length - 6} more' : ''}',
      action: 'Delete unused',
    );
    if (r == null || !mounted) return;
    PruneResult? res;
    final ok = await report(
      context,
      () async => res = await _r.pruneVolumes(),
      success: 'Cleaned up',
      failure: 'Could not clean up volumes',
    );
    if (ok && res != null && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Deleted ${res!.removed} volumes, freed '
              '${formatBytes(res!.bytesReclaimed)}',
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      noun: 'volumes',
      blocs: [_r],
      refresh: _r.refreshVolumes,
      loaded: () => _r.volumesLoaded,
      error: () => _r.volumesError,
      total: () => _r.volumes.length,
      filters: [
        FilterChip(
          label: const Text('Unused only'),
          selected: _unusedOnly,
          onSelected: (v) => setState(() => _unusedOnly = v),
        ),
      ],
      actions: [
        OutlinedButton.icon(
          onPressed: _r.volumes.any(_unused) ? _prune : null,
          icon: const Icon(Icons.cleaning_services_outlined, size: 18),
          label: const Text('Clean up'),
        ),
        FilledButton.icon(
          onPressed: _create,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Create volume'),
        ),
      ],
      empty: MessagePanel(
        icon: Icons.storage_outlined,
        title: 'No volumes',
        body:
            'Volumes keep data after a container is removed. Create one, or '
            'mount one when you run a container.',
        actions: [
          FilledButton(onPressed: _create, child: const Text('Create volume')),
        ],
      ),
      rows: (q) {
        final c = context.status;
        return [
          for (final v in _r.volumes)
            if ((!_unusedOnly || _unused(v)) &&
                (q.isEmpty ||
                    v.name.toLowerCase().contains(q) ||
                    (v.composeProject ?? '').toLowerCase().contains(q)))
              ResourceRowData(
                id: v.name,
                icon: Icons.storage_outlined,
                title: v.name,
                subtitle: v.mountpoint,
                badges: [
                  if (v.refCount != null)
                    _unused(v)
                        ? PillBadge('Unused', color: c.warn)
                        : PillBadge('In use · ${v.refCount}', color: c.ok),
                  if (v.composeProject != null)
                    PillBadge(v.composeProject!, color: context.scheme.primary),
                ],
                meta: [
                  (
                    'Size',
                    v.size == null || v.size! < 0 ? '—' : formatBytes(v.size!),
                  ),
                  ('Driver', v.driver),
                  ('Created', formatAge(v.created)),
                ],
                busy: _r.isBusy('volume:${v.name}'),
                menu: PopupMenuButton<String>(
                  tooltip: 'Actions for ${v.name}',
                  icon: const Icon(Icons.more_vert),
                  onSelected: (_) => _remove(v),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'remove',
                      child: ListTile(
                        dense: true,
                        leading: Icon(Icons.delete_outline),
                        title: Text('Delete…'),
                      ),
                    ),
                  ],
                ),
              ),
        ];
      },
    );
  }
}
