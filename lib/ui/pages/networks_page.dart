import 'package:flutter/material.dart';

import '../../models/resources.dart';
import '../../state/monitor_cubit.dart';
import '../../state/resources_cubit.dart';
import '../dialogs/confirm.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets/message_panel.dart';
import '../widgets/panel.dart';
import 'resource_page.dart';

class NetworksPage extends StatefulWidget {
  const NetworksPage({
    super.key,
    required this.monitor,
    required this.resources,
  });
  final MonitorCubit monitor;
  final ResourcesCubit resources;

  @override
  State<NetworksPage> createState() => _NetworksPageState();
}

class _NetworksPageState extends State<NetworksPage> {
  ResourcesCubit get _r => widget.resources;

  Future<void> _create() async {
    final name = await promptText(
      context,
      title: 'Create network',
      label: 'Network name',
      action: 'Create',
      hint: 'backend',
      validate: (v) => RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]*$').hasMatch(v)
          ? null
          : 'Use letters, digits, "_", "." or "-".',
    );
    if (name == null || !mounted) return;
    await report(
      context,
      () => _r.createNetwork(name),
      success: 'Created $name',
      failure: 'Could not create $name',
    );
  }

  Future<void> _remove(DockerNetwork n) async {
    final users = _r.containersUsingNetwork(n);
    final r = await confirm(
      context,
      title: 'Remove ${n.name}?',
      body: users > 0
          ? '$users container${users == 1 ? ' is' : 's are'} attached, so '
                'Docker will refuse. Stop or detach them first.'
          : 'Containers can no longer join this network.',
      action: 'Remove network',
    );
    if (r == null || !mounted) return;
    await report(
      context,
      () => _r.removeNetwork(n),
      success: 'Removed ${n.name}',
      failure: 'Could not remove ${n.name}',
    );
  }

  Future<void> _prune() async {
    final r = await confirm(
      context,
      title: 'Remove unused networks?',
      body:
          'Deletes every custom network with no containers attached. The '
          'built-in bridge, host and none networks are kept.',
      action: 'Remove unused',
    );
    if (r == null || !mounted) return;
    PruneResult? res;
    final ok = await report(
      context,
      () async => res = await _r.pruneNetworks(),
      success: 'Cleaned up',
      failure: 'Could not clean up networks',
    );
    if (ok && res != null && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Removed ${res!.removed} networks')),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      noun: 'networks',
      blocs: [_r, widget.monitor],
      refresh: _r.refreshNetworks,
      loaded: () => _r.networksLoaded,
      error: () => _r.networksError,
      total: () => _r.networks.length,
      actions: [
        OutlinedButton.icon(
          onPressed: _prune,
          icon: const Icon(Icons.cleaning_services_outlined, size: 18),
          label: const Text('Clean up'),
        ),
        FilledButton.icon(
          onPressed: _create,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Create network'),
        ),
      ],
      empty: MessagePanel(
        icon: Icons.lan_outlined,
        title: 'No networks',
        body: 'Networks let containers find each other by name.',
        actions: [
          FilledButton(onPressed: _create, child: const Text('Create network')),
        ],
      ),
      rows: (q) {
        final c = context.status;
        return [
          for (final n in _r.networks)
            if (q.isEmpty ||
                n.name.toLowerCase().contains(q) ||
                n.driver.contains(q))
              ResourceRowData(
                id: n.id,
                icon: Icons.lan_outlined,
                title: n.name,
                subtitle: n.subnet,
                badges: [
                  PillBadge(n.driver, color: context.scheme.primary),
                  if (n.builtIn) PillBadge('Built-in', color: c.idle),
                  if (n.internal) PillBadge('Internal', color: c.warn),
                ],
                meta: [
                  ('Containers', '${_r.containersUsingNetwork(n)}'),
                  ('Scope', n.scope),
                  ('Created', formatAge(n.created)),
                ],
                busy: _r.isBusy('network:${n.id}'),
                menu: n.builtIn
                    ? null
                    : PopupMenuButton<String>(
                        tooltip: 'Actions for ${n.name}',
                        icon: const Icon(Icons.more_vert),
                        onSelected: (_) => _remove(n),
                        itemBuilder: (_) => const [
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
        ];
      },
    );
  }
}
