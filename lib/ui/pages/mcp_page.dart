import 'package:flutter/material.dart';
import '../widgets/blocs_builder.dart';

import '../../models/mcp.dart';
import '../../state/mcp_cubit.dart';
import '../dialogs/confirm.dart';
import '../dialogs/mcp_dialogs.dart';
import '../theme.dart';
import '../widgets/message_panel.dart';
import '../widgets/panel.dart';
import '../widgets/skeleton.dart';
import 'resource_page.dart';

enum McpTab {
  servers('Servers', Icons.dns_outlined),
  catalog('Catalog', Icons.storefront_outlined),
  profiles('Profiles', Icons.folder_special_outlined),
  clients('Clients', Icons.smart_toy_outlined),
  secrets('Secrets', Icons.key_outlined),
  oauth('OAuth', Icons.verified_user_outlined);

  const McpTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Docker's MCP Toolkit: which MCP servers are on, how AI tools reach them,
/// and the credentials they use. It drives the `docker mcp` CLI plugin.
class McpPage extends StatefulWidget {
  const McpPage({super.key, required this.controller});
  final McpCubit controller;

  @override
  State<McpPage> createState() => _McpPageState();
}

class _McpPageState extends State<McpPage> {
  McpTab _tab = McpTab.servers;

  McpCubit get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.checkAvailability();
  }

  void _go(McpTab t) {
    // The catalog marks what is already enabled, so make sure that is known.
    if (t == McpTab.catalog || t == McpTab.profiles) _c.refreshServers();
    if (t == McpTab.clients) _c.refreshProfiles();
    setState(() => _tab = t);
  }

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [_c],
      builder: (context) {
        switch (_c.availability) {
          case McpAvailability.unsupported:
            return const MessagePanel(
              icon: Icons.computer_outlined,
              title: 'MCP Toolkit needs a local Docker',
              body:
                  'The toolkit runs on this machine through the docker CLI. '
                  'Connect to the local Docker socket to manage it.',
            );
          case McpAvailability.unknown:
            final err = _c.availabilityError;
            if (err == null) return const ListSkeleton();
            return MessagePanel(
              icon: Icons.link_off,
              tone: context.status.bad,
              title: 'Could not check for the MCP plugin',
              body: err.message,
              hint: err.hint,
              actions: [
                FilledButton(
                  onPressed: () => _c.checkAvailability(force: true),
                  child: const Text('Try again'),
                ),
              ],
            );
          case McpAvailability.missing:
            return MessagePanel(
              icon: Icons.extension_off_outlined,
              title: 'The docker mcp plugin is not installed',
              body:
                  'Docker Desktop includes the MCP Toolkit. With plain Docker '
                  'Engine, install the docker-mcp CLI plugin, then check '
                  'again.',
              hint: 'docker mcp version',
              actions: [
                FilledButton(
                  onPressed: () => _c.checkAvailability(force: true),
                  child: const Text('Check again'),
                ),
              ],
            );
          case McpAvailability.available:
            return _tabBody(context);
        }
      },
    );
  }

  Widget _tabs() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final t in McpTab.values) ...[
          ChoiceChip(
            avatar: Icon(t.icon, size: 16),
            label: Text(t.label),
            selected: _tab == t,
            onSelected: (_) => _go(t),
          ),
          const SizedBox(width: 8),
        ],
      ],
    ),
  );

  Widget _tabBody(BuildContext context) => switch (_tab) {
    McpTab.servers => _ServersTab(
      key: ValueKey(_tab),
      c: _c,
      tabs: _tabs(),
      browse: () => _go(McpTab.catalog),
    ),
    McpTab.catalog => _CatalogTab(key: ValueKey(_tab), c: _c, tabs: _tabs()),
    McpTab.profiles => _ProfilesTab(key: ValueKey(_tab), c: _c, tabs: _tabs()),
    McpTab.clients => _ClientsTab(key: ValueKey(_tab), c: _c, tabs: _tabs()),
    McpTab.secrets => _SecretsTab(key: ValueKey(_tab), c: _c, tabs: _tabs()),
    McpTab.oauth => _OAuthTab(key: ValueKey(_tab), c: _c, tabs: _tabs()),
  };
}

const _slow = Duration(seconds: 30);

PopupMenuButton<String> _menu(
  String label,
  List<(String, IconData, String)> items,
  ValueChanged<String> onSelected,
) => PopupMenuButton<String>(
  tooltip: 'Actions for $label',
  icon: const Icon(Icons.more_vert),
  onSelected: onSelected,
  itemBuilder: (_) => [
    for (final (value, icon, text) in items)
      PopupMenuItem(
        value: value,
        child: ListTile(dense: true, leading: Icon(icon), title: Text(text)),
      ),
  ],
);

bool _matches(String q, Iterable<String?> fields) =>
    q.isEmpty || fields.any((f) => (f ?? '').toLowerCase().contains(q));

// ---- servers ---------------------------------------------------------------

class _ServersTab extends StatelessWidget {
  const _ServersTab({
    super.key,
    required this.c,
    required this.tabs,
    required this.browse,
  });
  final McpCubit c;
  final Widget tabs;
  final VoidCallback browse;

  Future<void> _disable(BuildContext context, McpServer s) async {
    final r = await confirm(
      context,
      title: 'Disable ${s.name}?',
      body:
          'AI tools connected through the toolkit lose this server\'s tools. '
          'You can enable it again from the catalog.',
      action: 'Disable',
    );
    if (r == null || !context.mounted) return;
    await report(
      context,
      () => c.disableServer(s.name),
      success: 'Disabled ${s.name}',
      failure: 'Could not disable ${s.name}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final ok = context.status.ok;
    return ResourcePage(
      noun: 'servers',
      title: 'MCP servers',
      blocs: [c],
      refresh: c.refreshServers,
      loaded: () => c.servers.loaded,
      error: () => c.servers.error,
      total: () => c.servers.items.length,
      poll: _slow,
      header: tabs,
      actions: [
        FilledButton.icon(
          onPressed: browse,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add from catalog'),
        ),
      ],
      empty: MessagePanel(
        icon: Icons.dns_outlined,
        title: 'No MCP servers enabled',
        body:
            'Servers give AI tools abilities such as searching GitHub or '
            'browsing the web. Pick some from the catalog.',
        actions: [
          FilledButton(onPressed: browse, child: const Text('Browse catalog')),
        ],
      ),
      rows: (q) => [
        for (final s in c.servers.items)
          if (_matches(q, [s.name, s.description]))
            ResourceRowData(
              id: s.name,
              icon: Icons.dns_outlined,
              title: s.name,
              subtitle: s.description,
              badges: [
                PillBadge('Enabled', color: ok),
                if (s.needsOAuth)
                  PillBadge('OAuth', color: context.scheme.primary),
              ],
              meta: [('Tools', s.toolCount?.toString() ?? '—')],
              busy: c.isBusy('server:${s.name}'),
              menu: _menu(s.name, const [
                ('disable', Icons.power_settings_new, 'Disable…'),
              ], (_) => _disable(context, s)),
            ),
      ],
    );
  }
}

// ---- catalog ---------------------------------------------------------------

class _CatalogTab extends StatelessWidget {
  const _CatalogTab({super.key, required this.c, required this.tabs});
  final McpCubit c;
  final Widget tabs;

  Future<void> _addToProfile(BuildContext context, McpCatalogServer s) async {
    await c.refreshProfiles();
    if (!context.mounted) return;
    if (c.profiles.items.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Create a profile first.')));
      return;
    }
    final pick = await showChoiceDialog(
      context,
      title: 'Add ${s.name} to a profile',
      action: 'Add',
      options: [
        for (final p in c.profiles.items)
          ChoiceOption(p.name, p.id, subtitle: '${p.servers.length} servers'),
      ],
    );
    if (pick?.value == null || !context.mounted) return;
    await report(
      context,
      () => c.addServerToProfile(pick!.value!, s.name),
      success: 'Added ${s.name} to the profile',
      failure: 'Could not add ${s.name}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final ok = context.status.ok;
    return ResourcePage(
      noun: 'catalog',
      title: 'MCP catalog',
      searchHint: 'Search servers',
      blocs: [c],
      refresh: c.refreshCatalog,
      loaded: () => c.catalog.loaded,
      error: () => c.catalog.error,
      total: () => c.catalog.items.length,
      // The catalog is large and rarely changes; read it once, on demand.
      poll: const Duration(hours: 1),
      header: tabs,
      actions: const [],
      empty: const MessagePanel(
        icon: Icons.storefront_outlined,
        title: 'The catalog is empty',
        body:
            'Docker\'s default catalog could not be read. Try again later, or '
            'run `docker mcp catalog update` in a terminal.',
      ),
      rows: (q) => [
        for (final s in c.catalog.items)
          if (_matches(q, [s.name, s.description]))
            ResourceRowData(
              id: s.name,
              icon: Icons.extension_outlined,
              title: s.name,
              subtitle: s.description,
              badges: [
                if (c.isEnabled(s.name)) PillBadge('Enabled', color: ok),
                if (s.needsOAuth)
                  PillBadge('OAuth', color: context.scheme.primary),
              ],
              meta: [('Tools', s.toolCount?.toString() ?? '—')],
              busy: c.isBusy('server:${s.name}'),
              menu: _menu(
                s.name,
                [
                  if (!c.isEnabled(s.name))
                    ('enable', Icons.power_settings_new, 'Enable'),
                  ('profile', Icons.folder_special_outlined, 'Add to profile…'),
                ],
                (v) async {
                  if (v == 'enable') {
                    await report(
                      context,
                      () => c.enableServer(s.name),
                      success: 'Enabled ${s.name}',
                      failure: 'Could not enable ${s.name}',
                    );
                  } else {
                    await _addToProfile(context, s);
                  }
                },
              ),
            ),
      ],
    );
  }
}

// ---- profiles --------------------------------------------------------------

class _ProfilesTab extends StatelessWidget {
  const _ProfilesTab({super.key, required this.c, required this.tabs});
  final McpCubit c;
  final Widget tabs;

  Future<void> _create(BuildContext context) async {
    final v = await showFieldsDialog(
      context,
      title: 'New profile',
      action: 'Create',
      body:
          'A profile is a named set of servers that an AI tool can connect '
          'to.',
      fields: const [DialogField('Name', hint: 'web-dev')],
    );
    if (v == null || !context.mounted) return;
    await report(
      context,
      () => c.createProfile(v[0]),
      success: 'Created ${v[0]}',
      failure: 'Could not create the profile',
    );
  }

  Future<void> _addServer(BuildContext context, McpProfile p) async {
    final v = await showFieldsDialog(
      context,
      title: 'Add a server to ${p.name}',
      action: 'Add',
      body:
          'Use a catalog server name such as github-official, or a full '
          'reference (catalog://, docker://, file://).',
      fields: const [DialogField('Server', hint: 'github-official')],
    );
    if (v == null || !context.mounted) return;
    await report(
      context,
      () => c.addServerToProfile(p.id, v[0]),
      success: 'Added ${v[0]} to ${p.name}',
      failure: 'Could not add the server',
    );
  }

  Future<void> _remove(BuildContext context, McpProfile p) async {
    final r = await confirm(
      context,
      title: 'Delete ${p.name}?',
      body:
          'Removes the profile. AI clients connected to it will need '
          'another profile. The servers themselves stay in the catalog.',
      action: 'Delete profile',
    );
    if (r == null || !context.mounted) return;
    await report(
      context,
      () => c.removeProfile(p.id),
      success: 'Deleted ${p.name}',
      failure: 'Could not delete ${p.name}',
    );
  }

  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      noun: 'profiles',
      title: 'MCP profiles',
      blocs: [c],
      refresh: c.refreshProfiles,
      loaded: () => c.profiles.loaded,
      error: () => c.profiles.error,
      total: () => c.profiles.items.length,
      poll: _slow,
      header: tabs,
      actions: [
        FilledButton.icon(
          onPressed: () => _create(context),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('New profile'),
        ),
      ],
      empty: MessagePanel(
        icon: Icons.folder_special_outlined,
        title: 'No profiles yet',
        body:
            'Profiles group servers so one AI tool can use a focused set of '
            'tools, such as web development.',
        actions: [
          FilledButton(
            onPressed: () => _create(context),
            child: const Text('New profile'),
          ),
        ],
      ),
      rows: (q) => [
        for (final p in c.profiles.items)
          if (_matches(q, [p.name, p.id, ...p.servers]))
            ResourceRowData(
              id: p.id,
              icon: Icons.folder_special_outlined,
              title: p.name,
              subtitle: p.servers.isEmpty ? 'No servers' : p.servers.join(', '),
              badges: [
                PillBadge(
                  '${p.servers.length} server'
                  '${p.servers.length == 1 ? '' : 's'}',
                  color: p.servers.isEmpty
                      ? context.status.idle
                      : context.status.ok,
                ),
              ],
              meta: [('ID', p.id)],
              busy: c.isBusy('profile:${p.id}'),
              menu: _menu(
                p.name,
                const [
                  ('add', Icons.add, 'Add server…'),
                  ('delete', Icons.delete_outline, 'Delete…'),
                ],
                (v) =>
                    v == 'add' ? _addServer(context, p) : _remove(context, p),
              ),
            ),
      ],
    );
  }
}

// ---- AI clients ------------------------------------------------------------

class _ClientsTab extends StatelessWidget {
  const _ClientsTab({super.key, required this.c, required this.tabs});
  final McpCubit c;
  final Widget tabs;

  Future<void> _connect(BuildContext context, McpClient cl) async {
    await c.refreshProfiles();
    if (!context.mounted) return;
    final pick = await showChoiceDialog(
      context,
      title: 'Connect ${cl.name}',
      action: 'Connect',
      body: 'Choose which servers ${cl.name} can use.',
      options: [
        const ChoiceOption(
          'Default profile',
          null,
          subtitle: 'Whatever the toolkit uses when none is named',
        ),
        for (final p in c.profiles.items)
          ChoiceOption(p.name, p.id, subtitle: '${p.servers.length} servers'),
      ],
    );
    if (pick == null || !context.mounted) return;
    await report(
      context,
      () => c.connectClient(cl.name, profile: pick.value),
      success: 'Connected ${cl.name}',
      failure: 'Could not connect ${cl.name}',
    );
  }

  Future<void> _disconnect(BuildContext context, McpClient cl) async {
    final r = await confirm(
      context,
      title: 'Disconnect ${cl.name}?',
      body:
          'Removes the toolkit from ${cl.name}\'s configuration. Restart '
          '${cl.name} for this to take effect.',
      action: 'Disconnect',
    );
    if (r == null || !context.mounted) return;
    await report(
      context,
      () => c.disconnectClient(cl.name),
      success: 'Disconnected ${cl.name}',
      failure: 'Could not disconnect ${cl.name}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.status;
    return ResourcePage(
      noun: 'clients',
      title: 'AI clients',
      blocs: [c],
      refresh: c.refreshClients,
      loaded: () => c.clients.loaded,
      error: () => c.clients.error,
      total: () => c.clients.items.length,
      poll: _slow,
      header: tabs,
      actions: const [],
      empty: const MessagePanel(
        icon: Icons.smart_toy_outlined,
        title: 'No AI clients found',
        body:
            'The toolkit looks for supported tools such as Claude Code, '
            'Cursor and VS Code on this machine. Install one, then refresh.',
      ),
      rows: (q) => [
        for (final cl in c.clients.items)
          if (_matches(q, [cl.name, cl.profile]))
            ResourceRowData(
              id: cl.name,
              icon: Icons.smart_toy_outlined,
              title: cl.name,
              subtitle: cl.detail,
              badges: [
                cl.connected
                    ? PillBadge('Connected', color: s.ok)
                    : PillBadge('Not connected', color: s.idle),
              ],
              meta: [if (cl.profile != null) ('Profile', cl.profile!)],
              busy: c.isBusy('client:${cl.name}'),
              menu: _menu(
                cl.name,
                [
                  if (cl.connected)
                    ('disconnect', Icons.link_off, 'Disconnect…')
                  else
                    ('connect', Icons.link, 'Connect…'),
                ],
                (v) => v == 'connect'
                    ? _connect(context, cl)
                    : _disconnect(context, cl),
              ),
              onTap: cl.connected ? null : () => _connect(context, cl),
            ),
      ],
    );
  }
}

// ---- secrets ---------------------------------------------------------------

class _SecretsTab extends StatelessWidget {
  const _SecretsTab({super.key, required this.c, required this.tabs});
  final McpCubit c;
  final Widget tabs;

  Future<void> _set(BuildContext context, {String? name}) async {
    final v = await showFieldsDialog(
      context,
      title: name == null ? 'Add a secret' : 'Replace $name',
      action: 'Save',
      body:
          'Docker stores the value in your system keychain. This app cannot '
          'read it back.',
      fields: [
        if (name == null)
          const DialogField(
            'Name',
            hint: 'github.personal_access_token',
            help: 'The name the server asks for.',
          ),
        const DialogField('Value', obscure: true),
      ],
    );
    if (v == null || !context.mounted) return;
    final secretName = name ?? v[0];
    await report(
      context,
      () => c.setSecret(secretName, v.last),
      success: 'Saved $secretName',
      failure: 'Could not save $secretName',
    );
  }

  Future<void> _remove(BuildContext context, McpSecret s) async {
    final r = await confirm(
      context,
      title: 'Delete ${s.name}?',
      body:
          'Servers that need this secret will stop working until you add it again.',
      action: 'Delete secret',
    );
    if (r == null || !context.mounted) return;
    await report(
      context,
      () => c.removeSecret(s.name),
      success: 'Deleted ${s.name}',
      failure: 'Could not delete ${s.name}',
    );
  }

  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      noun: 'secrets',
      title: 'Secrets',
      blocs: [c],
      refresh: c.refreshSecrets,
      loaded: () => c.secrets.loaded,
      error: () => c.secrets.error,
      total: () => c.secrets.items.length,
      poll: _slow,
      header: tabs,
      actions: [
        FilledButton.icon(
          onPressed: () => _set(context),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add secret'),
        ),
      ],
      empty: MessagePanel(
        icon: Icons.key_outlined,
        title: 'No secrets stored',
        body:
            'Some servers need an API key or token. Store it here and the '
            'toolkit passes it to the server without exposing it to AI tools.',
        actions: [
          FilledButton(
            onPressed: () => _set(context),
            child: const Text('Add secret'),
          ),
        ],
      ),
      rows: (q) => [
        for (final s in c.secrets.items)
          if (_matches(q, [s.name]))
            ResourceRowData(
              id: s.name,
              icon: Icons.key_outlined,
              title: s.name,
              subtitle: s.provider,
              badges: [PillBadge('Stored', color: context.status.ok)],
              busy: c.isBusy('secret:${s.name}'),
              menu: _menu(
                s.name,
                const [
                  ('replace', Icons.edit_outlined, 'Replace value…'),
                  ('delete', Icons.delete_outline, 'Delete…'),
                ],
                (v) => v == 'replace'
                    ? _set(context, name: s.name)
                    : _remove(context, s),
              ),
            ),
      ],
    );
  }
}

// ---- OAuth -----------------------------------------------------------------

class _OAuthTab extends StatelessWidget {
  const _OAuthTab({super.key, required this.c, required this.tabs});
  final McpCubit c;
  final Widget tabs;

  Future<void> _authorize(BuildContext context, McpOAuthApp a) async {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Finish signing in to ${a.name} in your browser…'),
        duration: const Duration(seconds: 8),
      ),
    );
    await report(
      context,
      () => c.authorize(a.name),
      success: 'Authorized ${a.name}',
      failure: 'Could not authorize ${a.name}',
    );
  }

  Future<void> _revoke(BuildContext context, McpOAuthApp a) async {
    final r = await confirm(
      context,
      title: 'Revoke ${a.name}?',
      body:
          'Servers that use ${a.name} lose access until you authorize it '
          'again.',
      action: 'Revoke access',
    );
    if (r == null || !context.mounted) return;
    await report(
      context,
      () => c.revoke(a.name),
      success: 'Revoked ${a.name}',
      failure: 'Could not revoke ${a.name}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.status;
    return ResourcePage(
      noun: 'apps',
      title: 'OAuth',
      searchHint: 'Search apps',
      blocs: [c],
      refresh: c.refreshOAuth,
      loaded: () => c.oauth.loaded,
      error: () => c.oauth.error,
      total: () => c.oauth.items.length,
      poll: _slow,
      header: tabs,
      actions: const [],
      empty: const MessagePanel(
        icon: Icons.verified_user_outlined,
        title: 'No OAuth apps',
        body:
            'Servers that sign in with a provider such as GitHub appear here '
            'once they are enabled.',
      ),
      rows: (q) => [
        for (final a in c.oauth.items)
          if (_matches(q, [a.name]))
            ResourceRowData(
              id: a.name,
              icon: Icons.verified_user_outlined,
              title: a.name,
              badges: [
                a.authorized
                    ? PillBadge('Authorized', color: s.ok)
                    : PillBadge('Not authorized', color: s.idle),
              ],
              busy: c.isBusy('oauth:${a.name}'),
              menu: _menu(
                a.name,
                [
                  if (a.authorized)
                    ('revoke', Icons.block, 'Revoke…')
                  else
                    ('authorize', Icons.login, 'Authorize'),
                ],
                (v) => v == 'authorize'
                    ? _authorize(context, a)
                    : _revoke(context, a),
              ),
              onTap: a.authorized ? null : () => _authorize(context, a),
            ),
      ],
    );
  }
}
