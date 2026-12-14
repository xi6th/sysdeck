import 'package:flutter/material.dart';
import 'widgets/blocs_builder.dart';
import 'package:flutter/services.dart';

import '../models/docker_models.dart';
import '../models/resources.dart' show registryHost;
import '../models/metrics.dart';
import '../state/compose_actions.dart';
import '../state/monitor_cubit.dart';
import '../state/hub_cubit.dart';
import '../data/disk_scanner.dart';
import '../data/host_source.dart';
import '../data/log_source.dart';
import '../data/security_source.dart';
import '../data/process_source.dart';
import '../state/mcp_cubit.dart';
import '../state/disk_usage_cubit.dart';
import '../state/host_cubit.dart';
import '../state/log_cubit.dart';
import '../state/security_cubit.dart';
import '../state/process_cubit.dart';
import '../state/settings_cubit.dart';
import '../state/resources_cubit.dart';
import 'container_actions.dart';
import 'container_menu.dart';
import 'container_detail_page.dart';
import 'dialogs/login_dialog.dart';
import 'dialogs/quick_jump.dart';
import 'dialogs/run_dialog.dart';
import 'pages/compose_page.dart';
import 'pages/hub_page.dart';
import 'pages/mcp_page.dart';
import 'pages/disk_usage_page.dart';
import 'pages/processes_page.dart';
import '../data/page_store.dart';
import 'pages/logs_page.dart';
import 'pages/security_page.dart';
import 'pages/services_page.dart';
import 'pages/system_pages.dart';
import 'pages/settings_page.dart';
import 'pages/images_page.dart';
import 'pages/networks_page.dart';
import 'pages/volumes_page.dart';
import 'format.dart';
import 'theme.dart';
import 'side_nav.dart';
import 'terminal_page.dart';
import 'side_panels.dart';
import 'widgets/bar_chart.dart';
import 'widgets/callout.dart';
import 'widgets/message_panel.dart';
import 'widgets/panel.dart';
import 'widgets/meter_bar.dart';
import 'widgets/skeleton.dart';
import 'widgets/sparkline.dart';
import 'widgets/status_pill.dart';

/// Window widths at which the layout gains a sidebar / right-hand column.
const _sidebarBreakpoint = 1100.0;
const _rightColumnBreakpoint = 1320.0;

/// Content width at which the container table replaces stacked rows.
const _tableBreakpoint = 840.0;

class DashboardPage extends StatefulWidget {
  const DashboardPage({
    super.key,
    required this.controller,
    required this.resources,
    required this.hub,
    required this.mcp,
    this.processes,
    this.host,
    this.disk,
    this.security,
    this.logs,
    this.pageStore,
    required this.settings,
    required this.compose,
    required this.onConfigure,
    required this.openDetail,
  });

  final MonitorCubit controller;
  final ResourcesCubit resources;
  final HubCubit hub;
  final McpCubit mcp;

  /// Host processes; created on first use when not supplied.
  final ProcessCubit? processes;

  /// Machine-wide metrics; created on first use when not supplied.
  final HostCubit? host;

  /// Disk analysis; created on first use when not supplied.
  final DiskUsageCubit? disk;
  final SecurityCubit? security;
  final LogCubit? logs;

  /// Remembers the open page between runs; null (tests) skips it.
  final PageStore? pageStore;
  final SettingsCubit settings;
  final ComposeActions compose;
  final VoidCallback onConfigure;

  /// Builds the route for a container; injected so tests can supply fakes.
  final Route<void> Function(ContainerSummary container) openDetail;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  ContainerFilter _filter = ContainerFilter.all;
  Destination _dest = Destination.dashboard;
  final _search = TextEditingController();
  late final ProcessCubit _processes =
      widget.processes ?? ProcessCubit(ProcessSource());
  late final HostCubit _host = widget.host ?? HostCubit(HostSource());
  late final DiskUsageCubit _disk =
      widget.disk ?? DiskUsageCubit(DiskScanner());
  late final SecurityCubit _security =
      widget.security ?? SecurityCubit(SecuritySource());
  late final LogCubit _logs = widget.logs ?? LogCubit(LogSource());

  /// Whether the sidebar is shown (wide screens only).
  bool _navOpen = true;

  @override
  void initState() {
    super.initState();
    _restorePage();
    _restoreNav();
  }

  Future<void> _restoreNav() async {
    final open = await widget.pageStore?.loadNavOpen();
    if (open == null || !mounted) return;
    setState(() => _navOpen = open);
  }

  /// The quick-jump palette: every page, then every container.
  void _jump(MonitorCubit m) => showQuickJump(
    context,
    targets: [
      for (final d in Destination.values)
        JumpTarget(
          title: d.title,
          subtitle: d.host ? 'This computer' : 'Docker',
          icon: d.icon,
          onSelect: () => _go(d),
        ),
      for (final c in m.containers)
        JumpTarget(
          title: c.name,
          subtitle: '${c.image} · ${c.status}',
          icon: Icons.inventory_2_outlined,
          onSelect: () => _open(c),
        ),
    ],
  );

  void _toggleNav() {
    setState(() => _navOpen = !_navOpen);
    widget.pageStore?.saveNavOpen(_navOpen);
  }

  Future<void> _restorePage() async {
    final name = await widget.pageStore?.load();
    if (name == null || !mounted || _dest != Destination.dashboard) return;
    for (final d in Destination.values) {
      if (d.name == name && d != Destination.settings) {
        _go(d);
        return;
      }
    }
  }

  @override
  void dispose() {
    _search.dispose();
    if (widget.processes == null) _processes.close();
    if (widget.host == null) _host.close();
    if (widget.disk == null) _disk.close();
    if (widget.security == null) _security.close();
    if (widget.logs == null) _logs.close();
    super.dispose();
  }

  /// The container open inside the shell (wide screens only).
  ContainerSummary? _detail;

  /// A terminal open inside the shell: container id and name.
  (String, String)? _terminal;

  void _open(ContainerSummary c) {
    // With a sidebar the page opens inside the shell, so navigation stays
    // on screen; on phones it is a full-screen route.
    if (MediaQuery.sizeOf(context).width >= _sidebarBreakpoint &&
        widget.controller.api != null) {
      setState(() => _detail = c);
    } else {
      Navigator.of(context).push(widget.openDetail(c));
    }
  }

  Future<void> _run() => showRunDialog(
    context,
    monitor: widget.controller,
    resources: widget.resources,
  );

  /// The last page that has a tab in the phone bar.
  Destination _lastTab = Destination.dashboard;

  void _go(Destination d) => setState(() {
    if (d != Destination.settings) _lastTab = d;
    _dest = d;
    _detail = null;
    _terminal = null;
    if (d != Destination.settings) widget.pageStore?.save(d.name);
  });

  void _filterTo(ContainerFilter f) => setState(() {
    _detail = null;
    _terminal = null;
    _dest = Destination.dashboard;
    _filter = f;
  });

  static final _tabs = [
    for (final d in Destination.values)
      if (d.isTab) d,
  ];

  /// Host pages all light the System tab.
  int _tabIndex(Destination d) {
    final i = _tabs.indexOf(d.host ? Destination.system : d);
    return i < 0 ? 0 : i;
  }

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [widget.controller],
      builder: (context) {
        final m = widget.controller;
        return LayoutBuilder(
          builder: (context, box) {
            final sidebar = box.maxWidth >= _sidebarBreakpoint;
            final scaffold = Scaffold(
              appBar: sidebar
                  ? null
                  : AppBar(
                      titleSpacing: 16,
                      title: _Title(
                        controller: m,
                        section: _dest == Destination.dashboard
                            ? null
                            : _dest.label,
                      ),
                      actions: [
                        IconButton(
                          tooltip: 'Refresh now',
                          onPressed: m.link == LinkState.unconfigured
                              ? null
                              : m.refresh,
                          icon: const Icon(Icons.refresh),
                        ),
                        IconButton(
                          tooltip: 'Settings',
                          onPressed: () => _go(Destination.settings),
                          icon: Icon(
                            _dest == Destination.settings
                                ? Icons.settings
                                : Icons.settings_outlined,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      bottom: PreferredSize(
                        preferredSize: const Size.fromHeight(1),
                        child: Divider(color: context.status.hairline),
                      ),
                    ),
              floatingActionButton:
                  !sidebar &&
                      m.hasData &&
                      (_dest == Destination.dashboard ||
                          _dest == Destination.images)
                  ? FloatingActionButton.extended(
                      onPressed: _run,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Run'),
                    )
                  : null,
              bottomNavigationBar: sidebar
                  ? null
                  : NavigationBar(
                      // Eight tabs do not fit labelled on a phone ("Dashboard"
                      // wraps), so there they are icons with tooltips and
                      // screen-reader names; wider windows show every label.
                      labelBehavior: MediaQuery.sizeOf(context).width < 600
                          ? NavigationDestinationLabelBehavior.alwaysHide
                          : NavigationDestinationLabelBehavior.alwaysShow,
                      // Settings has no tab; the gear in the app bar opens it,
                      // and the tab of the page you came from stays lit.
                      selectedIndex: _tabIndex(
                        _dest == Destination.settings ? _lastTab : _dest,
                      ),
                      onDestinationSelected: (i) => _go(_tabs[i]),
                      destinations: [
                        for (final d in _tabs)
                          NavigationDestination(
                            icon: Icon(d.icon),
                            label: d.label,
                            tooltip: d.title,
                          ),
                      ],
                    ),
              body: SafeArea(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Hiding the sidebar leaves a slim icon rail.
                    if (sidebar)
                      AnimatedContainer(
                        width: _navOpen ? 264 : 72,
                        clipBehavior: Clip.hardEdge,
                        decoration: const BoxDecoration(),
                        duration: reduceMotion(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: SideNav(
                          controller: m,
                          resources: widget.resources,
                          destination: _dest,
                          onDestination: _go,
                          filter: _filter,
                          onFilter: _filterTo,
                        ),
                      ),
                    Expanded(
                      child: DecoratedBox(
                        decoration: _contentBackdrop(context),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (sidebar)
                              _TopBar(
                                navOpen: _navOpen,
                                onToggleNav: _toggleNav,
                                onSearch: () => _jump(m),
                                onAttention: () =>
                                    _filterTo(ContainerFilter.attention),
                                onToggleTheme: () => widget.settings.setTheme(
                                  Theme.of(context).brightness ==
                                          Brightness.dark
                                      ? ThemeMode.light
                                      : ThemeMode.dark,
                                ),
                                controller: m,
                                trail: _trail(m),
                                onRun: m.hasData ? _run : null,
                                onSettings: () => _go(Destination.settings),
                              ),
                            if (sidebar) const SizedBox(height: 12),
                            Expanded(
                              child: Padding(
                                // The bar runs edge to edge so its line meets the
                                // sidebar's; the page keeps its own margin.
                                padding: EdgeInsets.only(
                                  left: sidebar ? 28 : 0,
                                ),
                                child: Reveal(
                                  key: ValueKey(_dest),
                                  lift: false,
                                  child: _body(context, m, box.maxWidth),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
            // Pages inside the shell can open a terminal in place.
            final shell = sidebar && m.api != null
                ? ShellScope(
                    openTerminal: (id, name) =>
                        setState(() => _terminal = (id, name)),
                    child: scaffold,
                  )
                : scaffold;
            return sidebar
                ? CallbackShortcuts(
                    bindings: {
                      const SingleActivator(
                        LogicalKeyboardKey.keyB,
                        control: true,
                      ): _toggleNav,
                      const SingleActivator(
                        LogicalKeyboardKey.keyB,
                        meta: true,
                      ): _toggleNav,
                      const SingleActivator(
                        LogicalKeyboardKey.keyK,
                        control: true,
                      ): () =>
                          _jump(m),
                      const SingleActivator(
                        LogicalKeyboardKey.keyK,
                        meta: true,
                      ): () =>
                          _jump(m),
                    },
                    child: Focus(
                      autofocus: true,
                      skipTraversal: true,
                      child: shell,
                    ),
                  )
                : shell;
          },
        );
      },
    );
  }

  /// Breadcrumb steps after "Docker"; earlier steps link back.
  List<(String, VoidCallback?)> _trail(MonitorCubit m) {
    final open = _detail;
    final term = _terminal;
    final name = open == null
        ? null
        : (m.containerById(open.id)?.name ?? open.name);
    return [
      (_dest.title, open == null && term == null ? null : () => _go(_dest)),
      if (name != null)
        (name, term == null ? null : () => setState(() => _terminal = null)),
      if (term != null) (open == null ? term.$2 : 'Terminal', null),
    ];
  }

  Widget _body(BuildContext context, MonitorCubit m, double windowWidth) {
    // Settings must work before a host is chosen: that is where it is changed.
    if (_dest == Destination.settings) {
      return SettingsPage(
        settings: widget.settings,
        monitor: m,
        onConfigure: widget.onConfigure,
      );
    }
    // Host pages do not depend on the Docker connection.
    if (_dest.host) {
      final page = switch (_dest) {
        Destination.processes => ProcessesPage(
          controller: _processes,
          monitor: m,
          onOpenContainer: (c) {
            setState(() => _dest = Destination.dashboard);
            _open(c);
          },
        ),
        Destination.disks => DiskUsagePage(controller: _disk, host: _host),
        Destination.network => NetworkPage(controller: _host),
        Destination.sensors => SensorsPage(controller: _host),
        Destination.services => ServicesPage(controller: _host),
        Destination.security => SecurityPage(
          controller: _security,
          host: _host,
          logs: _logs,
          onOpenLogs: () => _go(Destination.logs),
        ),
        Destination.logs => LogsPage(controller: _logs),
        _ => SystemOverviewPage(controller: _host),
      };
      if (windowWidth >= _sidebarBreakpoint) return page;
      // Without a sidebar the host pages switch with a chip row.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _HostTabs(current: _dest, onSelect: _go),
          Expanded(child: page),
        ],
      );
    }
    final term = _terminal;
    if (term != null && windowWidth >= _sidebarBreakpoint && m.api != null) {
      return TerminalPage(
        key: ValueKey(term.$1),
        api: m.api!,
        containerId: term.$1,
        name: term.$2,
        onBack: () => setState(() => _terminal = null),
      );
    }
    final open = _detail;
    if (open != null && windowWidth >= _sidebarBreakpoint && m.api != null) {
      return ContainerDetailPage(
        key: ValueKey(open.id),
        monitor: m,
        api: m.api!,
        id: open.id,
        onBack: () => setState(() => _detail = null),
      );
    }
    if (m.hasData && _dest != Destination.dashboard) {
      return switch (_dest) {
        Destination.compose => ComposePage(
          monitor: m,
          actions: widget.compose,
          onOpen: _open,
        ),
        Destination.images => ImagesPage(
          monitor: m,
          resources: widget.resources,
        ),
        Destination.volumes => VolumesPage(resources: widget.resources),
        Destination.networks => NetworksPage(
          monitor: m,
          resources: widget.resources,
        ),
        Destination.hub => HubPage(
          monitor: m,
          resources: widget.resources,
          hub: widget.hub,
        ),
        Destination.mcp => McpPage(controller: widget.mcp),
        Destination.system ||
        Destination.processes ||
        Destination.disks ||
        Destination.network ||
        Destination.sensors ||
        Destination.services ||
        Destination.security ||
        Destination.logs ||
        Destination.settings ||
        Destination.dashboard => const SizedBox.shrink(),
      };
    }
    if (m.link == LinkState.unconfigured) {
      return MessagePanel(
        icon: Icons.dns_outlined,
        title: 'Choose a Docker host',
        body:
            'Point the app at a Docker daemon to see its containers, their '
            'health, and live CPU and memory.',
        actions: [
          FilledButton(
            onPressed: widget.onConfigure,
            child: const Text('Set up connection'),
          ),
        ],
      );
    }

    if (!m.hasData) {
      if (m.link == LinkState.error) {
        final e = m.error!;
        return MessagePanel(
          icon: Icons.link_off,
          tone: context.status.bad,
          title: 'Can\'t reach Docker',
          body: e.message,
          hint: e.hint,
          actions: [
            FilledButton(onPressed: m.refresh, child: const Text('Try again')),
            OutlinedButton(
              onPressed: widget.onConfigure,
              child: const Text('Change host'),
            ),
          ],
        );
      }
      return const DashboardSkeleton();
    }

    final stale = m.link == LinkState.error;
    final rightColumn = windowWidth >= _rightColumnBreakpoint;

    final main = LayoutBuilder(
      builder: (context, box) {
        final phone = box.maxWidth < 600;
        final table = box.maxWidth >= _tableBreakpoint;
        final pad = phone ? 12.0 : 20.0;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            pad,
            16,
            pad,
            // Room to scroll past the floating Run button.
            windowWidth < _sidebarBreakpoint ? 96 : 24,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Summary(
                controller: m,
                onShowAttention: () =>
                    setState(() => _filter = ContainerFilter.attention),
              ),
              if (!phone) ...[
                const SizedBox(height: 16),
                _FleetChart(controller: m),
              ],
              const SizedBox(height: 16),
              _ContainersPanel(
                controller: m,
                filter: _filter,
                search: _search,
                table: table,
                phone: phone,
                stale: stale,
                onFilter: (f) => setState(() => _filter = f),
                onQuery: () => setState(() {}),
                onOpen: _open,
                emptyState: _emptyState(context, m),
              ),
            ],
          ),
        );
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (stale)
          _StaleBanner(
            controller: m,
            padding: const EdgeInsets.symmetric(horizontal: 20),
          ),
        Expanded(
          child: rightColumn
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: main),
                    SizedBox(
                      width: 340,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(0, 16, 20, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            HostCard(controller: m),
                            const SizedBox(height: 16),
                            MemoryMix(controller: m),
                            const SizedBox(height: 16),
                            AttentionList(
                              controller: m,
                              onOpen: _open,
                              onShowAll: () => setState(
                                () => _filter = ContainerFilter.attention,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                )
              : main,
        ),
      ],
    );
  }

  Widget _emptyState(BuildContext context, MonitorCubit m) {
    if (m.containers.isEmpty) {
      return const MessagePanel(
        icon: Icons.inventory_2_outlined,
        title: 'No containers on this host',
        body:
            'Docker is reachable but nothing has been created yet. Containers '
            'appear here as soon as you run one.',
        hint: 'docker run -d --name web nginx',
      );
    }
    return MessagePanel(
      icon: Icons.search_off,
      title: 'No matching containers',
      body: 'Nothing matches the current filter or search.',
      actions: [
        OutlinedButton(
          onPressed: () => setState(() {
            _filter = ContainerFilter.all;
            _search.clear();
          }),
          child: const Text('Clear filters'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------

/// Title row shown above the content when the sidebar is visible.
/// A quiet icon button for the top bar, with an optional count badge.
class _BarIcon extends StatelessWidget {
  const _BarIcon({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.badge = 0,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final int badge;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    icon: Badge(
      isLabelVisible: badge > 0,
      label: Text('$badge'),
      backgroundColor: context.status.bad,
      textColor: Colors.black,
      child: Icon(icon, size: 20, color: context.scheme.onSurfaceVariant),
    ),
  );
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.navOpen,
    required this.onToggleNav,
    required this.onSearch,
    required this.onAttention,
    required this.onToggleTheme,
    required this.controller,
    required this.trail,
    required this.onRun,
    required this.onSettings,
  });
  final MonitorCubit controller;
  final VoidCallback onSettings;
  final bool navOpen;
  final VoidCallback onToggleNav;
  final VoidCallback onSearch;
  final VoidCallback onAttention;
  final VoidCallback onToggleTheme;

  /// Breadcrumb steps after "Docker"; a step with a callback is a link.
  final List<(String, VoidCallback?)> trail;
  final VoidCallback? onRun;

  @override
  Widget build(BuildContext context) {
    final m = controller;
    final updated = m.updatedAt;
    return Container(
      // 65 matches the sidebar header, so the two hairlines are one line.
      height: 65,
      padding: const EdgeInsets.fromLTRB(28, 0, 20, 0),
      decoration: BoxDecoration(
        // Light: the same white as the sidebar, so header and bar are one band.
        color: Theme.of(context).brightness == Brightness.dark
            ? context.scheme.surface.withValues(alpha: 0.85)
            : context.status.chrome,
        border: Border(bottom: BorderSide(color: context.status.hairline)),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: navOpen
                ? 'Hide sidebar (Ctrl+B)'
                : 'Show sidebar (Ctrl+B)',
            onPressed: onToggleNav,
            visualDensity: VisualDensity.compact,
            icon: Icon(
              navOpen ? Icons.menu_open : Icons.menu,
              size: 20,
              color: context.scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Row(
              children: [
                // Breadcrumb: app, then page.
                Text(
                  'Docker',
                  style: context.text.bodyMedium?.copyWith(
                    color: context.scheme.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
                _chevron(context),
                for (var i = 0; i < trail.length; i++) ...[
                  if (i > 0) _chevron(context),
                  if (trail[i].$2 != null)
                    InkWell(
                      onTap: trail[i].$2,
                      borderRadius: BorderRadius.circular(4),
                      child: Text(
                        trail[i].$1,
                        style: context.text.bodyMedium?.copyWith(
                          color: context.scheme.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                    )
                  else
                    Flexible(
                      child: Text(
                        trail[i].$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodyMedium?.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
                const SizedBox(width: 12),
                LivePill(link: m.link),
                if (updated != null && m.link == LinkState.live) ...[
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      'Updated ${formatClock(updated)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall?.copyWith(
                        color: context.scheme.onSurfaceVariant,
                        fontFeatures: tabular,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          // Search or jump: a field-shaped button on wide windows, an icon
          // when space is tight.
          if (MediaQuery.sizeOf(context).width >= 1280)
            Tooltip(
              message: 'Search or jump to (Ctrl+K)',
              child: OutlinedButton.icon(
                onPressed: onSearch,
                // Light: the page tone, so the field reads on the white bar.
                style: Theme.of(context).brightness == Brightness.dark
                    ? null
                    : OutlinedButton.styleFrom(
                        backgroundColor: context.scheme.surface,
                      ),
                icon: const Icon(Icons.search, size: 18),
                label: SizedBox(
                  width: 132,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Search',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Text(
                        'Ctrl K',
                        maxLines: 1,
                        softWrap: false,
                        style: context.text.labelSmall?.copyWith(
                          color: context.scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            _BarIcon(
              tooltip: 'Search or jump to (Ctrl+K)',
              icon: Icons.search,
              onPressed: onSearch,
            ),
          const SizedBox(width: 4),
          _BarIcon(
            tooltip: m.attentionCount == 0
                ? 'Nothing needs attention'
                : '${m.attentionCount} need${m.attentionCount == 1 ? 's' : ''} attention',
            icon: m.attentionCount == 0
                ? Icons.notifications_none
                : Icons.notifications_active_outlined,
            badge: m.attentionCount,
            onPressed: m.hasData ? onAttention : null,
          ),
          _BarIcon(
            tooltip: 'Refresh now',
            icon: Icons.refresh,
            onPressed: m.link == LinkState.unconfigured ? null : m.refresh,
          ),
          _BarIcon(
            tooltip: Theme.of(context).brightness == Brightness.dark
                ? 'Switch to light theme'
                : 'Switch to dark theme',
            icon: Theme.of(context).brightness == Brightness.dark
                ? Icons.light_mode_outlined
                : Icons.dark_mode_outlined,
            onPressed: onToggleTheme,
          ),
          const SizedBox(width: 8),
          _AccountMenu(monitor: m, onRun: onRun, onSettings: onSettings),
        ],
      ),
    );
  }
}

Widget _chevron(BuildContext context) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 6),
  child: Icon(
    Icons.chevron_right,
    size: 16,
    color: context.scheme.onSurfaceVariant,
  ),
);

class _Title extends StatelessWidget {
  const _Title({required this.controller, this.section});
  final MonitorCubit controller;

  /// Shown instead of the host name when not on the dashboard.
  final String? section;

  @override
  Widget build(BuildContext context) {
    final m = controller;
    final c = context.status;
    final (Color color, String label) = switch (m.link) {
      LinkState.live => (c.ok, 'Live'),
      LinkState.connecting => (c.warn, 'Connecting'),
      LinkState.error => (c.bad, 'Offline'),
      LinkState.unconfigured => (c.idle, 'Not connected'),
    };
    final host = section ?? m.host?.name ?? m.endpoint?.label ?? 'Sysdeck';
    final updated = m.updatedAt;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          host,
          overflow: TextOverflow.ellipsis,
          style: context.text.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        Semantics(
          liveRegion: true,
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  updated != null && m.link == LinkState.live
                      ? '$label · ${formatClock(updated)}'
                      : label,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall?.copyWith(
                    color: context.scheme.onSurfaceVariant,
                    fontFeatures: tabular,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StaleBanner extends StatelessWidget {
  const _StaleBanner({required this.controller, required this.padding});
  final MonitorCubit controller;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final at = controller.updatedAt;
    return Callout.bar(
      color: context.status.bad,
      icon: Icons.warning_amber,
      padding: padding.copyWith(top: 8, bottom: 8),
      text:
          'Connection lost${at != null ? ' — showing data from ${formatClock(at)}' : ''}. '
          'Retrying…',
      trailing: TextButton(
        onPressed: controller.refresh,
        child: const Text('Retry now'),
      ),
    );
  }
}

// ---- summary --------------------------------------------------------------

class _Summary extends StatelessWidget {
  const _Summary({required this.controller, required this.onShowAttention});

  final MonitorCubit controller;
  final VoidCallback onShowAttention;

  @override
  Widget build(BuildContext context) {
    final m = controller;
    final c = context.status;
    final host = m.host;
    final attention = m.attentionCount;
    final cpuCap = (host?.cpuCount ?? 0) * 100.0;
    final memCap = host?.memoryBytes ?? 0;
    final cpuFrac = cpuCap > 0 ? m.totalCpuPercent / cpuCap : null;
    final memFrac = memCap > 0 ? m.totalMemBytes / memCap : null;

    List<Widget> tiles({required bool compact, required bool short}) => [
      _Stat(
        label: 'Running',
        value: '${m.runningCount}',
        badge: compact ? null : 'of ${m.containers.length}',
      ),
      _Stat(
        label: short ? 'Attention' : 'Needs attention',
        semanticLabel: 'Needs attention',
        value: '$attention',
        valueColor: attention > 0 ? c.bad : null,
        badge: compact ? null : (attention > 0 ? 'Review' : 'Clear'),
        badgeColor: attention > 0 ? c.bad : c.ok,
        onTap: attention > 0 ? onShowAttention : null,
      ),
      _Stat(
        label: 'Stopped',
        value: '${m.stoppedCount}',
        badge: compact ? null : 'idle',
        badgeColor: c.idle,
      ),
      _Stat(
        label: 'CPU',
        value: formatPercent(m.totalCpuPercent),
        detail: cpuCap > 0
            ? 'of ${cpuCap.round()}% (${host!.cpuCount} cores)'
            : null,
        badge: cpuFrac != null ? '${(cpuFrac * 100).round()}%' : null,
        meter: cpuFrac,
      ),
      _Stat(
        label: 'Memory',
        value: formatBytes(m.totalMemBytes),
        detail: memCap > 0 ? 'of ${formatBytes(memCap)}' : null,
        badge: memFrac != null ? '${(memFrac * 100).round()}%' : null,
        meter: memFrac,
      ),
    ];

    // 5 across when there is room; otherwise 3 compact + 2 detailed so the
    // container list starts higher on phones.
    return LayoutBuilder(
      builder: (context, box) {
        final single = box.maxWidth >= 720;
        Widget row(List<Widget> items) => IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: items[i]),
              ],
            ],
          ),
        );
        if (single) {
          return row(tiles(compact: false, short: box.maxWidth < 1000));
        }
        final t = tiles(compact: true, short: true);
        return Column(
          children: [
            row(t.sublist(0, 3)),
            const SizedBox(height: 12),
            row(t.sublist(3)),
          ],
        );
      },
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    this.semanticLabel,
    this.detail,
    this.valueColor,
    this.badge,
    this.badgeColor,
    this.meter,
    this.onTap,
  });

  final String label;
  final String? semanticLabel;
  final String value;
  final String? detail;
  final Color? valueColor;
  final String? badge;
  final Color? badgeColor;
  final double? meter;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final child = Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The pill drops under the label when the card is narrow.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.bodySmall?.copyWith(
                  color: context.scheme.onSurfaceVariant,
                ),
              ),
              if (badge != null) PillBadge(badge!, color: badgeColor),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: context.text.headlineMedium?.copyWith(
              fontSize: 28,
              letterSpacing: -1,
              fontWeight: FontWeight.w600,
              color: valueColor,
              fontFeatures: tabular,
            ),
          ),
          if (meter != null) ...[
            const SizedBox(height: 8),
            MeterBar(fraction: meter!),
          ],
          if (detail != null) ...[
            const SizedBox(height: 6),
            Text(
              detail!,
              style: context.text.bodySmall?.copyWith(
                color: context.scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
    return Semantics(
      container: true,
      label:
          '${semanticLabel ?? label}: $value${detail != null ? ', $detail' : ''}'
          '${onTap != null ? ', tap to review' : ''}',
      button: onTap != null,
      excludeSemantics: true,
      onTap: onTap,
      child: DecoratedBox(
        decoration: cardDecoration(context),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(cardRadius),
          clipBehavior: Clip.antiAlias,
          child: onTap == null ? child : InkWell(onTap: onTap, child: child),
        ),
      ),
    );
  }
}

// ---- fleet chart ----------------------------------------------------------

enum _FleetMetric { cpu, memory, network }

class _FleetChart extends StatefulWidget {
  const _FleetChart({required this.controller});
  final MonitorCubit controller;

  @override
  State<_FleetChart> createState() => _FleetChartState();
}

class _FleetChartState extends State<_FleetChart> {
  _FleetMetric _metric = _FleetMetric.cpu;

  @override
  Widget build(BuildContext context) {
    final history = widget.controller.fleetHistory;
    final (
      String title,
      double Function(FleetPoint) pick,
      String Function(double) fmt,
    ) = switch (_metric) {
      _FleetMetric.cpu => (
        'Fleet CPU',
        (p) => p.cpuPercent,
        (v) => formatPercent(v),
      ),
      _FleetMetric.memory => (
        'Fleet memory',
        (p) => p.memBytes.toDouble(),
        (v) => formatBytes(v),
      ),
      _FleetMetric.network => (
        'Fleet network',
        (p) => p.netRate,
        (v) => formatRate(v),
      ),
    };
    final values = history.map(pick).toList();
    final latest = values.isEmpty ? null : values.last;

    final labels = {
      _FleetMetric.cpu: 'CPU',
      _FleetMetric.memory: 'Memory',
      _FleetMetric.network: 'Network',
    };

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 10,
            spacing: 16,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: context.text.bodySmall?.copyWith(
                      color: context.scheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    latest == null ? '—' : fmt(latest),
                    style: context.text.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: tabular,
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final k in _FleetMetric.values) ...[
                    ChoiceChip(
                      label: Text(labels[k]!),
                      selected: _metric == k,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _metric = k),
                      side: BorderSide(
                        color: _metric == k
                            ? context.scheme.primary
                            : context.status.hairline,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          BarChart(
            values: values,
            formatValue: fmt,
            labelFor: (i) => formatClock(history[i].at),
          ),
        ],
      ),
    );
  }
}

// ---- containers panel -----------------------------------------------------

class _ContainersPanel extends StatelessWidget {
  const _ContainersPanel({
    required this.controller,
    required this.filter,
    required this.search,
    required this.table,
    required this.phone,
    required this.stale,
    required this.onFilter,
    required this.onQuery,
    required this.onOpen,
    required this.emptyState,
  });

  final MonitorCubit controller;
  final ContainerFilter filter;
  final TextEditingController search;
  final bool table;
  final bool phone;
  final bool stale;
  final ValueChanged<ContainerFilter> onFilter;
  final VoidCallback onQuery;
  final ValueChanged<ContainerSummary> onOpen;
  final Widget emptyState;

  @override
  Widget build(BuildContext context) {
    final m = controller;
    final visible = m.filtered(filter, search.text);
    final inset = phone ? 12.0 : 16.0;

    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 16, inset, 12),
            child: _Filters(
              controller: m,
              filter: filter,
              search: search,
              onFilter: onFilter,
              onQuery: onQuery,
            ),
          ),
          if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: emptyState,
            )
          else ...[
            if (table) ...[
              Divider(color: context.status.hairline),
              const Padding(
                padding: EdgeInsets.only(top: 8, left: 4, right: 4),
                child: _TableHeader(),
              ),
            ],
            Opacity(
              opacity: stale ? 0.55 : 1,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: table ? 4 : inset - 4,
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < visible.length; i++) ...[
                      if (i > 0 || !table)
                        Divider(color: context.status.hairline),
                      () {
                        final c = visible[i];
                        final series = m.seriesFor(c.id);
                        final action = Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ContainerActionButton(
                              monitor: m,
                              id: c.id,
                              name: c.name,
                              state: c.state,
                            ),
                            ContainerMenu(
                              monitor: m,
                              id: c.id,
                              name: c.name,
                              state: c.state,
                            ),
                          ],
                        );
                        return table
                            ? _WideRow(
                                c: c,
                                series: series,
                                onTap: () => onOpen(c),
                                action: action,
                              )
                            : _CompactRow(
                                c: c,
                                series: series,
                                onTap: () => onOpen(c),
                                action: action,
                              );
                      }(),
                    ],
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---- filters --------------------------------------------------------------

class _Filters extends StatelessWidget {
  const _Filters({
    required this.controller,
    required this.filter,
    required this.search,
    required this.onFilter,
    required this.onQuery,
  });

  final MonitorCubit controller;
  final ContainerFilter filter;
  final TextEditingController search;
  final ValueChanged<ContainerFilter> onFilter;
  final VoidCallback onQuery;

  @override
  Widget build(BuildContext context) {
    final m = controller;
    int count(ContainerFilter f) => m.filtered(f, '').length;
    final labels = {
      ContainerFilter.all: 'All',
      ContainerFilter.running: 'Running',
      ContainerFilter.attention: 'Attention',
      ContainerFilter.stopped: 'Stopped',
    };

    final chips = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final f in ContainerFilter.values) ...[
            ChoiceChip(
              label: Text('${labels[f]} ${count(f)}'),
              selected: filter == f,
              showCheckmark: false,
              onSelected: (_) => onFilter(f),
              side: BorderSide(
                color: filter == f
                    ? context.scheme.primary
                    : context.status.hairline,
              ),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );

    final field = TextField(
      controller: search,
      onChanged: (_) => onQuery(),
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        labelText: 'Search name, image, port or ID',
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () {
                  search.clear();
                  onQuery();
                },
              ),
      ),
    );

    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 640
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: chips),
                const SizedBox(width: 16),
                SizedBox(width: 320, child: field),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [field, const SizedBox(height: 10), chips],
            ),
    );
  }
}

// ---- rows -----------------------------------------------------------------

final _healthSuffix = RegExp(r'\s*\((healthy|unhealthy|health: starting)\)');
String _uptime(ContainerSummary c) => c.status.replaceAll(_healthSuffix, '');

class _TableHeader extends StatelessWidget {
  const _TableHeader();

  @override
  Widget build(BuildContext context) {
    final style = context.text.labelSmall?.copyWith(
      color: context.scheme.onSurfaceVariant,
      letterSpacing: 0.8,
    );
    Widget h(String t, {int? flex, double? width}) {
      final w = Text(t.toUpperCase(), style: style);
      return width != null
          ? SizedBox(width: width, child: w)
          : Expanded(flex: flex ?? 1, child: w);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: ExcludeSemantics(
        child: Row(
          children: [
            h('Container', flex: 5),
            h('Status', width: 124),
            h('CPU', width: 132),
            h('Memory', width: 150),
            h('Ports', flex: 3),
            h('Uptime / exit', flex: 3),
            h('', width: 96),
          ],
        ),
      ),
    );
  }
}

class _Name extends StatelessWidget {
  const _Name(this.c);
  final ContainerSummary c;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        c.name,
        overflow: TextOverflow.ellipsis,
        style: context.text.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
      Text(
        c.image,
        overflow: TextOverflow.ellipsis,
        style: context.text.bodySmall?.copyWith(
          color: context.scheme.onSurfaceVariant,
          fontFamily: monoFont,
          fontFamilyFallback: monoFamilies,
        ),
      ),
    ],
  );
}

String _rowLabel(ContainerSummary c, MetricPoint? p) =>
    '${c.name}, ${c.state.label}${c.health != Health.none ? ', ${c.health.name}' : ''}'
    '${p != null ? ', CPU ${formatPercent(p.cpuPercent)}, memory ${formatBytes(p.memUsed)}' : ''}';

class _WideRow extends StatelessWidget {
  const _WideRow({
    required this.c,
    required this.series,
    required this.onTap,
    required this.action,
  });

  final ContainerSummary c;
  final MetricSeries? series;
  final VoidCallback onTap;

  /// Start/kill control, kept outside the row's tap target.
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final p = series?.latest;
    final muted = context.text.bodySmall?.copyWith(
      color: context.scheme.onSurfaceVariant,
    );
    final content = Semantics(
      button: true,
      label: _rowLabel(c, p),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Expanded(flex: 5, child: _Name(c)),
              SizedBox(
                width: 124,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: StatusPill(
                    state: c.state,
                    health: c.health,
                    exitCode: c.exitCode,
                  ),
                ),
              ),
              SizedBox(
                width: 132,
                child: Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: _CpuCell(series: series, running: c.isRunning),
                ),
              ),
              SizedBox(
                width: 150,
                child: _MemCell(point: p, running: c.isRunning),
              ),
              Expanded(
                flex: 3,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Text(
                    c.ports.isEmpty
                        ? '—'
                        : c.ports.map((p) => p.label).join('\n'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: muted?.copyWith(
                      fontFamily: monoFont,
                      fontFamilyFallback: monoFamilies,
                    ),
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  _uptime(c),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: content),
        SizedBox(width: 96, child: Center(child: action)),
      ],
    );
  }
}

class _CpuCell extends StatelessWidget {
  const _CpuCell({required this.series, required this.running});
  final MetricSeries? series;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final p = series?.latest;
    if (!running || p == null) {
      return Text(
        running ? '…' : '—',
        style: TextStyle(color: context.scheme.onSurfaceVariant),
      );
    }
    final hot = p.cpuPercent >= 90;
    final color = hot ? context.status.bad : context.scheme.primary;
    return Row(
      children: [
        SizedBox(
          width: 52,
          child: Text(
            formatPercent(p.cpuPercent),
            style: TextStyle(
              fontFeatures: tabular,
              fontWeight: FontWeight.w600,
              color: hot ? color : null,
            ),
          ),
        ),
        Expanded(
          child: Sparkline(
            values: series!.recent(60).map((e) => e.cpuPercent).toList(),
            color: color,
          ),
        ),
      ],
    );
  }
}

class _MemCell extends StatelessWidget {
  const _MemCell({required this.point, required this.running});
  final MetricPoint? point;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final p = point;
    if (!running || p == null) {
      return Text(
        running ? '…' : '—',
        style: TextStyle(color: context.scheme.onSurfaceVariant),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            p.memLimit > 0
                ? '${formatBytes(p.memUsed)} / ${formatBytes(p.memLimit)}'
                : formatBytes(p.memUsed),
            style: const TextStyle(fontFeatures: tabular, fontSize: 13),
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          MeterBar(fraction: p.memLimit > 0 ? p.memUsed / p.memLimit : 0),
        ],
      ),
    );
  }
}

class _CompactRow extends StatelessWidget {
  const _CompactRow({
    required this.c,
    required this.series,
    required this.onTap,
    required this.action,
  });

  final ContainerSummary c;
  final MetricSeries? series;
  final VoidCallback onTap;

  /// Start/kill control, kept outside the row's tap target.
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final p = series?.latest;
    final content = Semantics(
      button: true,
      label: _rowLabel(c, p),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _Name(c)),
                  const SizedBox(width: 8),
                  StatusPill(
                    state: c.state,
                    health: c.health,
                    exitCode: c.exitCode,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (c.isRunning && p != null)
                Row(
                  children: [
                    Expanded(child: _CpuCell(series: series, running: true)),
                    const SizedBox(width: 16),
                    Expanded(child: _MemCell(point: p, running: true)),
                  ],
                )
              else
                Text(
                  _uptime(c),
                  style: context.text.bodySmall?.copyWith(
                    color: context.scheme.onSurfaceVariant,
                  ),
                ),
              if (c.ports.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  c.ports.map((p) => p.label).join('  '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall?.copyWith(
                    color: context.scheme.onSurfaceVariant,
                    fontFamily: monoFont,
                    fontFamilyFallback: monoFamilies,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: content),
        SizedBox(width: 96, child: Center(child: action)),
      ],
    );
  }
}

/// Default route used by the app; tests can substitute their own.
Route<void> detailRoute(MonitorCubit monitor, ContainerSummary c) =>
    MaterialPageRoute<void>(
      builder: (_) =>
          ContainerDetailPage(monitor: monitor, api: monitor.api!, id: c.id),
    );

/// Switches between the host pages when there is no sidebar.
class _HostTabs extends StatelessWidget {
  const _HostTabs({required this.current, required this.onSelect});
  final Destination current;
  final ValueChanged<Destination> onSelect;

  @override
  Widget build(BuildContext context) {
    // A plain scrolling row, not a lazy list, so every chip exists for
    // screen readers and can be scrolled to.
    return SizedBox(
      height: 52,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            for (final d in Destination.values)
              if (d.host)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: Icon(d.icon, size: 18),
                    label: Text(d == Destination.system ? 'Overview' : d.label),
                    selected: current == d,
                    onSelected: (_) => onSelect(d),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// The account avatar in the top bar. Opens a small menu: who is signed in
/// to the registry (and which host is connected), Settings, and Sign out.
class _AccountMenu extends StatelessWidget {
  const _AccountMenu({
    required this.monitor,
    required this.onRun,
    required this.onSettings,
  });
  final MonitorCubit monitor;
  final VoidCallback? onRun;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [monitor],
      builder: (context) {
        final u = monitor.registryUser;
        final c = context.status;
        final accent = context.scheme.primary;
        final name = u?.username;
        final host = u == null ? null : registryHost(u.serverAddress);
        final (Color dot, String link) = switch (monitor.link) {
          LinkState.live => (c.ok, 'Connected'),
          LinkState.connecting => (c.warn, 'Connecting'),
          LinkState.error => (c.bad, 'Offline'),
          LinkState.unconfigured => (c.idle, 'Not connected'),
        };
        final initial = (name == null || name.isEmpty)
            ? null
            : name.characters.first.toUpperCase();
        return PopupMenuButton<String>(
          tooltip: name == null ? 'Account' : 'Account: $name',
          position: PopupMenuPosition.under,
          offset: const Offset(0, 8),
          constraints: const BoxConstraints(minWidth: 232),
          onSelected: (v) {
            switch (v) {
              case 'run':
                onRun?.call();
              case 'settings':
                onSettings();
              case 'in':
                showLoginDialog(context, monitor);
              case 'machine':
                final messenger = ScaffoldMessenger.of(context);
                monitor.syncMachineLogin(force: true).then((who) {
                  messenger
                    ..clearSnackBars()
                    ..showSnackBar(
                      SnackBar(
                        content: Text(
                          who == null
                              ? 'No Docker Hub login found on this computer. '
                                    'Run "docker login" or sign in to Docker '
                                    'Desktop, and it connects by itself.'
                              : 'Connected as $who from this computer',
                        ),
                      ),
                    );
                });
              case 'out':
                monitor.logoutRegistry();
                ScaffoldMessenger.of(context)
                  ..clearSnackBars()
                  ..showSnackBar(
                    SnackBar(
                      content: Text(
                        'Signed out of ${registryHost(u!.serverAddress)}',
                      ),
                    ),
                  );
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem<String>(
              enabled: false,
              height: 56,
              child: Row(
                children: [
                  _Avatar(initial: initial, size: 32),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name ?? 'Not signed in',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: context.scheme.onSurface,
                          ),
                        ),
                        if (monitor.state.registryFromMachine)
                          Text(
                            'Docker Hub, from this computer',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.bodySmall?.copyWith(
                              color: context.accentText,
                            ),
                          ),
                        Row(
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: dot,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                host == null ? link : '$host · $link',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodySmall?.copyWith(
                                  color: context.scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const PopupMenuDivider(height: 1),
            if (onRun != null)
              _item('run', Icons.add_box_outlined, 'Run container'),
            _item('settings', Icons.settings_outlined, 'Settings'),
            const PopupMenuDivider(height: 1),
            if (u == null) ...[
              if (monitor.canUseMachineLogin)
                _item(
                  'machine',
                  Icons.computer_outlined,
                  'Use this computer\'s login',
                  enabled: monitor.api != null,
                ),
              _item(
                'in',
                Icons.login,
                'Sign in to registry',
                enabled: monitor.api != null,
              ),
            ] else
              _item(
                'out',
                Icons.logout,
                monitor.state.registryFromMachine ? 'Disconnect' : 'Sign out',
              ),
          ],
          child: Semantics(
            button: true,
            excludeSemantics: true,
            label: name == null ? 'Account' : 'Account: $name',
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: _Avatar(initial: initial, size: 34, ring: accent),
            ),
          ),
        );
      },
    );
  }

  PopupMenuItem<String> _item(
    String value,
    IconData icon,
    String label, {
    bool enabled = true,
  }) => PopupMenuItem<String>(
    value: value,
    enabled: enabled,
    height: 40,
    child: Builder(
      builder: (context) => Row(
        children: [
          Icon(icon, size: 18, color: context.scheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Text(label, style: context.text.bodyMedium),
        ],
      ),
    ),
  );
}

/// A round avatar: the account's initial, or a person glyph when signed out.
class _Avatar extends StatelessWidget {
  const _Avatar({required this.initial, required this.size, this.ring});
  final String? initial;
  final double size;
  final Color? ring;

  @override
  Widget build(BuildContext context) {
    final accent = context.scheme.primary;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: accent.withValues(alpha: 0.12),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: initial == null
          ? Icon(
              Icons.person_outline,
              size: size * 0.55,
              color: context.accentText,
            )
          : Text(
              initial!,
              style: context.text.labelLarge?.copyWith(
                color: context.accentText,
                fontWeight: FontWeight.w700,
                fontSize: size * 0.4,
              ),
            ),
    );
  }
}

/// The page behind the cards. Light: a cool wash, a shade brighter at the
/// top. Dark: deep ink with a faint teal glow rising from the top left.
BoxDecoration _contentBackdrop(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final base = context.scheme.surface;
  if (dark) {
    return BoxDecoration(
      color: base,
      gradient: RadialGradient(
        center: const Alignment(-0.7, -1.2),
        radius: 1.3,
        colors: [
          context.scheme.primary.withValues(alpha: 0.10),
          base.withValues(alpha: 0),
        ],
      ),
    );
  }
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [const Color(0xFFF8F9FC), base],
    ),
  );
}
