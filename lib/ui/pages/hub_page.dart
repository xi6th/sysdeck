import 'package:flutter/material.dart';
import '../widgets/blocs_builder.dart';

import '../../models/resources.dart';
import '../../state/hub_cubit.dart';
import '../../state/monitor_cubit.dart';
import '../../state/resources_cubit.dart';
import '../dialogs/confirm.dart';
import '../dialogs/login_dialog.dart';
import '../dialogs/pull_dialog.dart';
import '../format.dart';
import '../open_url.dart';
import '../theme.dart';
import '../widgets/message_panel.dart';
import '../widgets/panel.dart';
import '../widgets/select_menu.dart';
import 'hub_detail_page.dart';
import 'resource_page.dart';

class HubPage extends StatefulWidget {
  const HubPage({
    super.key,
    required this.monitor,
    required this.resources,
    required this.hub,
  });
  final MonitorCubit monitor;
  final ResourcesCubit resources;
  final HubCubit hub;

  @override
  State<HubPage> createState() => _HubPageState();
}

class _HubPageState extends State<HubPage> {
  final _search = TextEditingController();

  /// The repository open on its own page, if any.
  HubRepo? _open;

  MonitorCubit get monitor => widget.monitor;
  ResourcesCubit get resources => widget.resources;
  HubCubit get hub => widget.hub;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static final _name = RegExp(r'^[a-z0-9]{2,30}$');

  Future<void> _pick(BuildContext context) async {
    final value = await promptText(
      context,
      title: 'Browse a Docker Hub namespace',
      label: 'User or organisation',
      hint: 'for example: grafana',
      action: 'Show repositories',
      initial: hub.namespace,
      validate: (v) => _name.hasMatch(v.trim().toLowerCase())
          ? null
          : 'Use 2 to 30 lower-case letters and digits.',
    );
    if (value != null) await hub.setNamespace(value);
  }

  Widget _noResults() => MessagePanel(
    icon: hub.error != null ? Icons.link_off : Icons.search_off,
    title: hub.error != null
        ? 'Could not search Docker Hub'
        : hub.allCategories
        ? 'No repositories in any category'
        : 'No repositories match "${hub.term}"',
    body: hub.error?.message ?? 'Try a shorter or different name.',
    hint: hub.error?.hint,
  );

  Widget _emptyNamespace(BuildContext context) => MessagePanel(
    icon: Icons.cloud_off_outlined,
    title: hub.isOwn && hub.notice == null
        ? 'No repositories in ${hub.namespace}'
        : 'No public repositories in ${hub.namespace}',
    body: hub.notice != null
        ? hub.notice!
        : hub.isOwn
        ? 'Nothing has been pushed to this account yet. Push an image '
              'to Docker Hub and it appears here.'
        : 'This namespace has not published anything public.',
    actions: [
      OutlinedButton(
        onPressed: () => _pick(context),
        child: const Text('Browse another namespace'),
      ),
    ],
  );

  /// Your own repositories page when signed in as this namespace.
  String _namespaceUrl() => hub.isOwn
      ? '${hubHome}repositories/${hub.namespace}'
      : hub.namespace == 'library'
      ? hubHome
      : '${hubHome}u/${hub.namespace}';

  /// Category dropdown: "All repositories", then the browse topics. Picking
  /// the active one again clears it, as it always has.
  Widget _filterButton(BuildContext context) => SelectMenu<HubCategory?>(
    semanticLabel: 'Filter by category',
    searchable: true,
    searchHint: 'Search categories',
    value: hub.category,
    options: [
      const SelectOption(null, 'All repositories'),
      const SelectOption(hubAllCategories, 'All categories'),
      for (final c in hubCategories) SelectOption(c, c.label),
    ],
    onChanged: (c) {
      hub.setCategory(c);
      _search.clear();
    },
  );

  @override
  Widget build(BuildContext context) {
    // Rebuild when the namespace or page changes so labels stay current.
    return BlocsBuilder(
      blocs: [hub],
      builder: (context) {
        final open = _open;
        if (open != null) {
          return HubDetailPage(
            key: ValueKey('${open.namespace}/${open.name}'),
            hub: hub,
            repo: open,
            monitor: monitor,
            resources: resources,
            onBack: () => setState(() => _open = null),
          );
        }
        return _list(context);
      },
    );
  }

  Widget _list(BuildContext context) {
    final c = context.status;
    return ResourcePage(
      noun: 'repositories',
      title: 'Docker Hub',
      searchHint: 'Search all of Docker Hub',
      searchController: _search,
      onQuery: hub.setQuery,
      filters: [_filterButton(context)],
      blocs: [hub, monitor],
      refresh: hub.refresh,
      loaded: () => hub.loaded,
      error: () => hub.error,
      total: () => hub.repos.length,
      // Hub data changes slowly and the API is rate limited.
      poll: const Duration(minutes: 5),
      footer: hub.pageCount > 1 || hub.page > 1 ? _Pager(hub: hub) : null,
      actions: [
        OutlinedButton.icon(
          onPressed: () => _pick(context),
          icon: const Icon(Icons.swap_horiz, size: 18),
          label: Text(hub.namespace, overflow: TextOverflow.ellipsis),
        ),
        if (hub.signedIn && !hub.isOwn)
          FilledButton.tonalIcon(
            onPressed: hub.resetNamespace,
            icon: const Icon(Icons.person_outline, size: 18),
            label: const Text('My repositories'),
          ),
        OutlinedButton.icon(
          onPressed: () => openInBrowser(context, _namespaceUrl()),
          icon: const Icon(Icons.open_in_new, size: 18),
          label: Text(hub.isOwn ? 'Manage on Docker Hub' : 'Open Docker Hub'),
        ),
        OutlinedButton.icon(
          onPressed: () => openInBrowser(context, hubHardenedCatalog),
          icon: const Icon(Icons.verified_user_outlined, size: 18),
          label: const Text('Hardened Images'),
        ),
        RegistryButton(monitor: monitor),
      ],
      empty: hub.searching ? _noResults() : _emptyNamespace(context),
      // Filtering happens on Docker Hub's side, not here.
      rows: (_) => [
        for (final r in hub.repos)
          ResourceRowData(
            id: '${r.namespace}/${r.name}',
            icon: Icons.cloud_outlined,
            title: r.official ? r.name : '${r.namespace}/${r.name}',
            subtitle: r.description.isEmpty ? null : r.description,
            badges: [
              if (r.official) PillBadge('Official', color: c.ok),
              if (r.isPrivate) PillBadge('Private', color: c.warn),
            ],
            meta: [
              ('Pulls', formatCount(r.pulls)),
              ('Stars', formatCount(r.stars)),
              ('Updated', formatAge(r.updated)),
            ],
            onTap: () => setState(() => _open = r),
            menu: IconButton(
              tooltip: 'Pull ${r.reference}',
              onPressed: monitor.hasData
                  ? () => showPullDialog(
                      context,
                      resources,
                      initial: '${r.reference}:latest',
                    )
                  : null,
              icon: const Icon(Icons.download_outlined),
            ),
          ),
      ],
    );
  }
}

class _Pager extends StatelessWidget {
  const _Pager({required this.hub});
  final HubCubit hub;

  @override
  Widget build(BuildContext context) {
    final first = (hub.page - 1) * HubCubit.pageSize + 1;
    final last = first + hub.repos.length - 1;
    final muted = context.text.bodySmall?.copyWith(
      color: context.scheme.onSurfaceVariant,
      fontFeatures: tabular,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 4,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              hub.allCategories
                  ? '${hub.repos.length} repositories from every category, '
                        'most pulled first'
                  : 'Showing $first–$last of ${hub.total}',
              style: muted,
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hub.loading)
                const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              IconButton(
                tooltip: 'Previous page',
                onPressed: hub.page > 1 && !hub.loading
                    ? () => hub.goToPage(hub.page - 1)
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('Page ${hub.page} of ${hub.pageCount}', style: muted),
              IconButton(
                tooltip: 'Next page',
                onPressed: hub.page < hub.pageCount && !hub.loading
                    ? () => hub.goToPage(hub.page + 1)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
