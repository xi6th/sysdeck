import 'package:flutter/material.dart';

import '../../models/resources.dart';
import '../../state/monitor_cubit.dart';
import '../../state/resources_cubit.dart';
import '../dialogs/build_dialog.dart';
import '../dialogs/confirm.dart';
import '../dialogs/login_dialog.dart';
import '../dialogs/pull_dialog.dart';
import '../dialogs/run_dialog.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets/message_panel.dart';
import '../widgets/panel.dart';
import 'resource_page.dart';

class ImagesPage extends StatefulWidget {
  const ImagesPage({super.key, required this.monitor, required this.resources});
  final MonitorCubit monitor;
  final ResourcesCubit resources;

  @override
  State<ImagesPage> createState() => _ImagesPageState();
}

class _ImagesPageState extends State<ImagesPage> {
  bool _unusedOnly = false;

  ResourcesCubit get _r => widget.resources;

  Future<void> _remove(DockerImage i) async {
    final users = _r.containersUsingImage(i);
    final r = await confirm(
      context,
      title: 'Remove ${i.name}?',
      body: users > 0
          ? 'Used by $users container${users == 1 ? '' : 's'}. Docker will '
                'refuse unless you force it. Layers shared with other images '
                'stay.'
          : 'Frees up to ${formatBytes(i.size)}. You can pull it again '
                'later. Layers shared with other images stay.',
      action: 'Remove image',
      checkbox: 'Force (also when tagged more than once or in use)',
    );
    if (r == null || !mounted) return;
    await report(
      context,
      () => _r.removeImage(i, force: r.checked),
      success: 'Removed ${i.name}',
      failure: 'Could not remove ${i.name}',
    );
  }

  Future<void> _prune() async {
    final dangling = _r.images.where((i) => i.dangling).toList();
    if (dangling.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No unused untagged images to remove.')),
      );
      return;
    }
    final size = dangling.fold<int>(0, (a, i) => a + i.size);
    final r = await confirm(
      context,
      title: 'Remove ${dangling.length} untagged images?',
      body:
          'Deletes images with no name that no container uses, up to '
          '${formatBytes(size)}. Tagged images are kept.',
      action: 'Remove untagged',
    );
    if (r == null || !mounted) return;
    PruneResult? res;
    await report(
      context,
      () async => res = await _r.pruneImages(),
      success: 'Cleaned up',
      failure: 'Could not clean up images',
    );
    if (res != null && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Removed ${res!.removed} images, freed '
              '${formatBytes(res!.bytesReclaimed)}',
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      noun: 'images',
      blocs: [_r, widget.monitor],
      refresh: _r.refreshImages,
      loaded: () => _r.imagesLoaded,
      error: () => _r.imagesError,
      total: () => _r.images.length,
      filters: [
        FilterChip(
          label: const Text('Unused only'),
          selected: _unusedOnly,
          onSelected: (v) => setState(() => _unusedOnly = v),
        ),
      ],
      actions: [
        RegistryButton(monitor: widget.monitor),
        OutlinedButton.icon(
          onPressed: _r.images.any((i) => i.dangling) ? _prune : null,
          icon: const Icon(Icons.cleaning_services_outlined, size: 18),
          label: const Text('Clean up'),
        ),
        if (_r.buildAvailable)
          OutlinedButton.icon(
            onPressed: () => showBuildDialog(context, _r),
            icon: const Icon(Icons.construction_outlined, size: 18),
            label: const Text('Build'),
          ),
        FilledButton.icon(
          onPressed: () => showPullDialog(context, _r),
          icon: const Icon(Icons.download, size: 18),
          label: const Text('Pull image'),
        ),
      ],
      empty: MessagePanel(
        icon: Icons.layers_outlined,
        title: 'No images yet',
        body: 'Pull one from Docker Hub or build your own.',
        actions: [
          FilledButton(
            onPressed: () => showPullDialog(context, _r),
            child: const Text('Pull an image'),
          ),
        ],
      ),
      rows: (q) {
        final used = _r.usedImageIds;
        final c = context.status;
        final out = <ResourceRowData>[];
        for (final i in _r.images) {
          final inUse = used.contains(i.id);
          if (_unusedOnly && inUse) continue;
          if (q.isNotEmpty &&
              !i.tags.any((t) => t.toLowerCase().contains(q)) &&
              !i.id.contains(q)) {
            continue;
          }
          out.add(
            ResourceRowData(
              id: i.id,
              icon: Icons.layers_outlined,
              title: i.name,
              subtitle: i.tags.length > 1
                  ? '+${i.tags.length - 1} more: ${i.tags.skip(1).join(', ')}'
                  : null,
              badges: [
                if (inUse) PillBadge('In use', color: c.ok),
                if (i.dangling) PillBadge('Untagged', color: c.warn),
              ],
              meta: [
                ('Size', formatBytes(i.size)),
                ('Created', formatAge(i.created)),
                ('ID', i.shortId),
              ],
              busy: _r.isBusy('image:${i.id}'),
              menu: PopupMenuButton<String>(
                tooltip: 'Actions for ${i.name}',
                icon: const Icon(Icons.more_vert),
                onSelected: (v) {
                  if (v == 'run') {
                    showRunDialog(
                      context,
                      monitor: widget.monitor,
                      resources: _r,
                      image: i.dangling ? i.id : i.tags.first,
                    );
                  } else {
                    _remove(i);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'run',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.play_arrow),
                      title: Text('Run…'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'remove',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.delete_outline),
                      title: Text('Remove…'),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return out;
      },
    );
  }
}
