import 'package:flutter/material.dart';

import '../models/resources.dart';
import '../state/monitor_cubit.dart';
import '../state/resources_cubit.dart';
import 'theme.dart';
import 'widgets/app_mark.dart';
import 'widgets/panel.dart';
import 'widgets/skeleton.dart';

/// Top-level sections of the app.
enum Destination {
  dashboard('Dashboard', Icons.space_dashboard_outlined),
  compose('Compose', Icons.account_tree_outlined),
  images('Images', Icons.layers_outlined),
  volumes('Volumes', Icons.storage_outlined),
  networks('Networks', Icons.lan_outlined),
  hub('Hub', Icons.cloud_outlined, heading: 'Docker Hub'),
  mcp('MCP', Icons.hub_outlined, heading: 'MCP Toolkit'),
  system(
    'System',
    Icons.monitor_heart_outlined,
    heading: 'System overview',
    host: true,
  ),
  processes('Processes', Icons.memory_outlined, host: true),
  disks('Disks', Icons.sd_storage_outlined, heading: 'Disks', host: true),
  network('Network', Icons.swap_vert, host: true),
  sensors('Sensors', Icons.thermostat_outlined, host: true),
  services('Services', Icons.settings_suggest_outlined, host: true),
  security('Security', Icons.shield_outlined, host: true),
  logs('Logs', Icons.receipt_long_outlined, host: true),
  settings('Settings', Icons.settings_outlined);

  const Destination(this.label, this.icon, {this.heading, this.host = false});
  final String label;
  final IconData icon;
  final String? heading;

  /// A page about this computer rather than Docker.
  final bool host;

  /// Whether it has its own tab in the phone bar. The host pages share the
  /// System tab and switch between each other with a chip row.
  bool get isTab => this != settings && (!host || this == system);

  /// Full name for headings; [label] is kept short for the phone tab bar.
  String get title => heading ?? label;
}

/// Left rail on wide screens: sections, container filters, and connection
/// status.
class SideNav extends StatefulWidget {
  const SideNav({
    super.key,
    required this.controller,
    required this.resources,
    required this.destination,
    required this.onDestination,
    required this.filter,
    required this.onFilter,
  });

  final MonitorCubit controller;
  final ResourcesCubit resources;
  final Destination destination;
  final ValueChanged<Destination> onDestination;
  final ContainerFilter filter;
  final ValueChanged<ContainerFilter> onFilter;

  @override
  State<SideNav> createState() => _SideNavState();
}

class _SideNavState extends State<SideNav> {
  /// Sections the user folded away.
  final _closed = <String>{};

  MonitorCubit get controller => widget.controller;
  ResourcesCubit get resources => widget.resources;
  Destination get destination => widget.destination;
  ValueChanged<Destination> get onDestination => widget.onDestination;
  ContainerFilter get filter => widget.filter;
  ValueChanged<ContainerFilter> get onFilter => widget.onFilter;

  /// Below this width the sidebar is an icon rail; the dashboard animates
  /// between the two, so the layout follows the width it is given.
  static const _railBelow = 180.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _nav(context, box.maxWidth < _railBelow),
  );

  Widget _nav(BuildContext context, bool compact) {
    final m = controller;
    int count(ContainerFilter f) => m.filtered(f, '').length;
    int? count0(Destination d) => switch (d) {
      Destination.compose =>
        m.hasData ? ComposeProject.group(m.containers).length : null,
      Destination.images =>
        resources.imagesLoaded ? resources.images.length : null,
      Destination.volumes =>
        resources.volumesLoaded ? resources.volumes.length : null,
      Destination.networks =>
        resources.networksLoaded ? resources.networks.length : null,
      Destination.hub ||
      Destination.mcp ||
      Destination.system ||
      Destination.processes ||
      Destination.disks ||
      Destination.network ||
      Destination.sensors ||
      Destination.services ||
      Destination.security ||
      Destination.logs ||
      Destination.settings ||
      Destination.dashboard => null,
    };
    int? count1(Destination d) => count0(d);
    final items = <(ContainerFilter, String, IconData)>[
      (ContainerFilter.all, 'Dashboard', Icons.space_dashboard_outlined),
      (ContainerFilter.running, 'Running', Icons.play_circle_outline),
      (ContainerFilter.attention, 'Attention', Icons.error_outline),
      (ContainerFilter.stopped, 'Stopped', Icons.stop_circle_outlined),
    ];

    // A section heading that folds its items away. The active page keeps
    // a dot on a folded heading so you can still tell where you are.
    Widget section(
      String text, {
      bool first = false,
      required bool active,
      required List<Widget> children,
    }) {
      final open = !_closed.contains(text);
      void toggle() => setState(() {
        open ? _closed.add(text) : _closed.remove(text);
      });
      final label = context.text.labelSmall?.copyWith(
        color: context.scheme.onSurfaceVariant,
        fontWeight: FontWeight.w600,
        fontSize: 10.5,
        letterSpacing: 1.1,
      );
      final slow = reduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 180);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            margin: EdgeInsets.only(top: first ? 0 : 14),
            child: Semantics(
              button: true,
              expanded: open,
              label: text,
              onTap: toggle,
              child: ExcludeSemantics(
                child: InkWell(
                  borderRadius: BorderRadius.circular(controlRadius),
                  onTap: toggle,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                    child: Row(
                      children: [
                        Expanded(child: Text(text.toUpperCase(), style: label)),
                        if (!open && active)
                          Container(
                            width: 6,
                            height: 6,
                            margin: const EdgeInsets.only(right: 8),
                            decoration: BoxDecoration(
                              color: context.scheme.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        AnimatedRotation(
                          turns: open ? 0 : -0.25,
                          duration: slow,
                          child: Icon(
                            Icons.expand_more,
                            size: 16,
                            color: context.scheme.onSurfaceVariant.withValues(
                              alpha: 0.7,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          ClipRect(
            clipper: const _VerticalClip(),
            child: AnimatedAlign(
              duration: slow,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              heightFactor: open ? 1 : 0,
              child: open
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ),
        ],
      );
    }

    _NavItem entry(
      String label,
      IconData icon,
      int? count,
      bool selected,
      VoidCallback onTap, {
      bool alert = false,
    }) => _NavItem(
      label: label,
      icon: icon,
      count: count,
      selected: selected,
      onTap: onTap,
      compact: compact,
      alert: alert && (count ?? 0) > 0,
    );
    final containerItems = [
      for (final (f, label, icon) in items)
        entry(
          label,
          icon,
          m.hasData ? count(f) : null,
          destination == Destination.dashboard && filter == f,
          () => onFilter(f),
          alert: f == ContainerFilter.attention,
        ),
      for (final d in Destination.values.skip(1))
        if (d != Destination.settings && !d.host)
          entry(
            d.title,
            d.icon,
            count1(d),
            destination == d,
            () => onDestination(d),
          ),
    ];
    final hostItems = [
      for (final d in Destination.values)
        if (d.host)
          entry(
            d.title,
            d.icon,
            null,
            destination == d,
            () => onDestination(d),
          ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: context.status.chrome,
        border: Border(right: BorderSide(color: context.status.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 65,
            padding: compact
                ? EdgeInsets.zero
                : const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: context.status.hairline),
              ),
            ),
            child: compact
                ? const Center(child: AppMark(size: 36))
                : Row(
                    children: [
                      const AppMark(size: 36),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Sysdeck',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                                letterSpacing: -0.5,
                              ),
                            ),
                            Text(
                              m.host?.name ?? 'No host',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodySmall?.copyWith(
                                color: context.scheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
          Expanded(
            child: ListView(
              padding: compact
                  ? const EdgeInsets.fromLTRB(10, 12, 10, 8)
                  : const EdgeInsets.fromLTRB(12, 12, 12, 8),
              children: compact
                  // The rail keeps every page one tap away: icons only, with
                  // a hairline where the two groups meet.
                  ? [
                      ...containerItems,
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Divider(
                          height: 1,
                          color: context.status.hairline,
                        ),
                      ),
                      ...hostItems,
                    ]
                  : [
                      section(
                        'Containers',
                        first: true,
                        active:
                            !destination.host &&
                            destination != Destination.settings,
                        children: containerItems,
                      ),
                      section(
                        'This computer',
                        active: destination.host,
                        children: hostItems,
                      ),
                    ],
            ),
          ),
          Container(
            padding: compact
                ? const EdgeInsets.fromLTRB(10, 8, 10, 12)
                : const EdgeInsets.fromLTRB(12, 8, 12, 12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.status.hairline)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                entry(
                  Destination.settings.title,
                  Destination.settings.icon,
                  null,
                  destination == Destination.settings,
                  () => onDestination(Destination.settings),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.label,
    required this.icon,
    required this.count,
    required this.selected,
    required this.onTap,
    this.compact = false,
    this.alert = false,
  });

  final String label;
  final IconData icon;
  final int? count;
  final bool selected;
  final VoidCallback onTap;

  /// Icon only, for the rail; the label moves to a tooltip.
  final bool compact;

  /// Colours the count red: something here needs a look.
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final accent = context.scheme.primary;
    final bad = context.status.bad;
    // One signal for "you are here": a soft tint, an accent icon and a
    // heavier label. No fills or bars stacked on top of each other.
    final icon0 = SizedBox(
      width: 24,
      height: 24,
      child: Icon(
        icon,
        size: 18,
        color: selected ? context.accentText : context.scheme.onSurfaceVariant,
      ),
    );
    final gutter = compact ? 10.0 : 12.0;
    final item = Semantics(
      button: true,
      selected: selected,
      label: count == null ? label : '$label, $count',
      excludeSemantics: true,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Material(
              color: selected
                  ? accent.withValues(alpha: 0.1)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(controlRadius),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                hoverColor: context.scheme.onSurface.withValues(alpha: 0.04),
                child: compact
                    ? SizedBox(height: 36, child: Center(child: icon0))
                    : Container(
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Row(
                          children: [
                            icon0,
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodyMedium?.copyWith(
                                  fontSize: 13,
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: selected
                                      ? context.accentText
                                      : context.scheme.onSurface.withValues(
                                          alpha: 0.78,
                                        ),
                                ),
                              ),
                            ),
                            if (count != null)
                              Container(
                                padding: alert
                                    ? const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 1,
                                      )
                                    : EdgeInsets.zero,
                                decoration: alert
                                    ? BoxDecoration(
                                        color: bad.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(99),
                                      )
                                    : null,
                                child: Text(
                                  '$count',
                                  style: context.text.bodySmall?.copyWith(
                                    color: alert
                                        ? bad
                                        : context.scheme.onSurfaceVariant,
                                    fontWeight: alert
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    fontSize: 12,
                                    fontFeatures: tabular,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
              ),
            ),
            // The marker: a wedge on the sidebar's left edge pointing at the
            // active row.
            Positioned(
              left: -gutter,
              width: gutter,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: AnimatedSlide(
                  offset: Offset(selected ? 0 : -0.8, 0),
                  duration: reduceMotion(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  child: AnimatedOpacity(
                    opacity: selected ? 1 : 0,
                    duration: reduceMotion(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    child: CustomPaint(painter: _NotchPainter(accent)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return compact
        ? Tooltip(
            message: count == null ? label : '$label ($count)',
            child: item,
          )
        : item;
  }
}

/// Pill used in headers: live state at a glance.
class LivePill extends StatelessWidget {
  const LivePill({super.key, required this.link});
  final LinkState link;

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    final (Color color, String label) = switch (link) {
      LinkState.live => (c.ok, 'Live'),
      LinkState.connecting => (c.warn, 'Connecting'),
      LinkState.error => (c.bad, 'Offline'),
      LinkState.unconfigured => (c.idle, 'Not connected'),
    };
    return Semantics(liveRegion: true, child: PillBadge(label, color: color));
  }
}

/// Clips the folding section top and bottom only, so the active marker can
/// sit out in the gutter beside the rows.
class _VerticalClip extends CustomClipper<Rect> {
  const _VerticalClip();
  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-16, 0, size.width + 16, size.height);
  @override
  bool shouldReclip(_VerticalClip old) => false;
}

/// A right-pointing wedge whose flat side sits on the sidebar's left edge.
class _NotchPainter extends CustomPainter {
  const _NotchPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    const depth = 6.0;
    const half = 8.0;
    final path = Path()
      ..moveTo(0, cy - half)
      ..lineTo(depth, cy)
      ..lineTo(0, cy + half)
      ..close();
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    canvas.drawPath(path, paint);
    canvas.drawPath(
      path,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_NotchPainter old) => old.color != color;
}
