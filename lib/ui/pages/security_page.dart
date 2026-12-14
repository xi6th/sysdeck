import 'dart:async';
import '../widgets/blocs_builder.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/host_metrics.dart';
import '../../models/log_entry.dart';
import '../../models/security.dart';
import '../../state/host_cubit.dart';
import '../../state/log_cubit.dart';
import '../../state/security_cubit.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets/host_widgets.dart';
import '../widgets/message_panel.dart';
import '../widgets/page_header.dart';
import '../widgets/panel.dart';
import '../widgets/skeleton.dart';
import '../widgets/usage_color.dart';

Color _stateColor(BuildContext context, CheckState s) => switch (s) {
  CheckState.pass => context.status.ok,
  CheckState.warn => context.status.warn,
  CheckState.fail => context.status.bad,
  CheckState.unknown => context.status.idle,
};

IconData _stateIcon(CheckState s) => switch (s) {
  CheckState.pass => Icons.check_circle_outline,
  CheckState.warn => Icons.error_outline,
  CheckState.fail => Icons.gpp_bad_outlined,
  CheckState.unknown => Icons.help_outline,
};

/// How this computer is set up, who has been using it, and what is open to
/// the network. Everything is read-only: it reports, with the command to
/// run yourself, and never changes a setting.
class SecurityPage extends StatefulWidget {
  const SecurityPage({
    super.key,
    required this.controller,
    required this.host,
    required this.logs,
    required this.onOpenLogs,
  });
  final SecurityCubit controller;
  final HostCubit host;
  final LogCubit logs;
  final VoidCallback onOpenLogs;

  @override
  State<SecurityPage> createState() => _SecurityPageState();
}

enum _Show { all, attention }

class _SecurityPageState extends State<SecurityPage> {
  Timer? _timer;
  _Show _show = _Show.all;
  SecurityCubit get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    if (_c.report == null) _c.refresh();
    widget.host.refreshPorts();
    if (widget.logs.analysis == null && !widget.logs.loading) {
      widget.logs.load();
    }
    _timer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (!_c.loading) _c.refresh();
      widget.host.refreshPorts();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_c.supported) {
      return const MessagePanel(
        icon: Icons.shield_outlined,
        title: 'Security checks are not available here',
        body: 'They need Linux. The Docker pages work as usual.',
      );
    }
    return BlocsBuilder(
      blocs: [_c, widget.host, widget.logs],
      builder: (context) => LayoutBuilder(
        builder: (context, box) {
          final phone = box.maxWidth < 600;
          final pad = phone ? 12.0 : 20.0;
          final r = _c.report;
          final header = PageHeader(
            eyebrow: 'THIS COMPUTER',
            title: 'Security',
            subtitle:
                'How this computer is set up, who has used it and what is '
                'open to the network. Read-only: nothing is changed for you.',
            phone: phone,
            actions: [
              OutlinedButton.icon(
                onPressed: _c.loading ? null : _c.refresh,
                icon: _c.loading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 18),
                label: Text(_c.loading ? 'Checking…' : 'Check again'),
              ),
            ],
          );
          if (r == null) {
            return ListView(
              padding: EdgeInsets.fromLTRB(pad, 16, pad, 88),
              children: [
                header,
                const SizedBox(height: 12),
                if (_c.error != null)
                  SizedBox(
                    height: 260,
                    child: MessagePanel(
                      icon: Icons.shield_outlined,
                      tone: context.status.bad,
                      title: 'Could not run the checks',
                      body: _c.error!.message,
                      hint: _c.error!.hint,
                    ),
                  )
                else
                  const SizedBox(height: 420, child: ListSkeleton()),
              ],
            );
          }
          final ports = widget.host.ports.where((p) => p.exposed).toList();
          final dockerTcp = ports.where((p) => p.port == 2375).toList();
          final exposed = _exposure(ports, dockerTcp);
          final checks = [...r.checks, exposed];
          final shown = [
            for (final c in checks)
              if (_show == _Show.all ||
                  c.state == CheckState.fail ||
                  c.state == CheckState.warn)
                c,
          ];
          // Worst first: fail, warn, unknown, pass.
          int rank(CheckState s) => switch (s) {
            CheckState.fail => 0,
            CheckState.warn => 1,
            CheckState.unknown => 2,
            CheckState.pass => 3,
          };
          shown.sort((a, b) => rank(a.state).compareTo(rank(b.state)));
          final filter = SegmentedButton<_Show>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(value: _Show.all, label: Text('All')),
              ButtonSegment(
                value: _Show.attention,
                label: Text('Needs attention'),
              ),
            ],
            selected: {_show},
            onSelectionChanged: (s) => setState(() => _show = s.first),
          );
          final passing = checks
              .where((c) => c.state == CheckState.pass)
              .length;
          final fails = checks.where((c) => c.state == CheckState.fail).length;
          final warns = checks.where((c) => c.state == CheckState.warn).length;
          final level = fails > 0
              ? Level.bad
              : warns > 0
              ? Level.warn
              : Level.ok;
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, 16, pad, 88),
            children: [
              header,
              const SizedBox(height: 12),
              TileGrid(
                tiles: [
                  StatTile(
                    label: 'Checks passing',
                    value: '$passing of ${checks.length}',
                    level: level,
                    fraction: checks.isEmpty ? 0 : passing / checks.length,
                    sub: fails + warns == 0
                        ? 'Nothing needs attention'
                        : '${fails + warns} need attention',
                  ),
                  StatTile(
                    label: 'Need fixing',
                    value: '$fails',
                    level: fails > 0 ? Level.bad : Level.ok,
                    sub: fails > 0 ? 'Serious findings' : 'None',
                  ),
                  StatTile(
                    label: 'Open to the network',
                    value: widget.host.portsLoaded ? '${ports.length}' : '…',
                    level: !widget.host.portsLoaded
                        ? null
                        : dockerTcp.isNotEmpty
                        ? Level.bad
                        : ports.isEmpty
                        ? Level.ok
                        : Level.warn,
                    sub: 'Ports listening on all interfaces',
                  ),
                  StatTile(
                    label: 'Open sessions',
                    value: '${r.sessions.length}',
                    level: r.sessions.any((s) => s.remote)
                        ? Level.warn
                        : Level.ok,
                    sub: r.sessions.any((s) => s.remote)
                        ? 'Includes a remote login'
                        : 'All local',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _Activity(logs: widget.logs, onOpenLogs: widget.onOpenLogs),
              const SizedBox(height: 12),
              Section(
                title: 'Checks',
                trailing: phone ? null : filter,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (phone) ...[filter, const SizedBox(height: 12)],
                    shown.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              'Nothing needs attention.',
                              style: context.text.bodyMedium,
                            ),
                          )
                        : CardGrid(
                            minWidth: 320,
                            children: [
                              for (final c in shown) _CheckCard(check: c),
                            ],
                          ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _Sessions(report: r),
              const SizedBox(height: 12),
              _Logins(report: r),
            ],
          );
        },
      ),
    );
  }

  /// Listening ports that other machines can reach, as one check.
  SecurityCheck _exposure(List<ListeningPort> ports, List<ListeningPort> tcp) {
    if (!widget.host.portsLoaded) {
      return const SecurityCheck(
        id: 'ports',
        group: 'Network',
        title: 'Open ports',
        state: CheckState.unknown,
        detail: 'Reading the listening ports…',
      );
    }
    if (tcp.isNotEmpty) {
      return const SecurityCheck(
        id: 'ports',
        group: 'Network',
        title: 'Open ports',
        state: CheckState.fail,
        detail: 'The Docker API is listening on port 2375 with no encryption.',
        advice:
            'Anyone who can reach it controls Docker, and so this whole '
            'computer. Use the local socket, or TLS on 2376.',
      );
    }
    if (ports.isEmpty) {
      return const SecurityCheck(
        id: 'ports',
        group: 'Network',
        title: 'Open ports',
        state: CheckState.pass,
        detail: 'Nothing listens on the network, only on this computer.',
      );
    }
    final names = {
      for (final p in ports) '${p.process ?? 'unknown'} (${p.port})',
    }.take(6).join(', ');
    return SecurityCheck(
      id: 'ports',
      group: 'Network',
      title: 'Open ports',
      state: CheckState.warn,
      detail: '${ports.length} listening on all interfaces: $names.',
      advice:
          'Each one is reachable from the network. Close what you do not '
          'need; see the Network page for details.',
    );
  }
}

class _CheckCard extends StatelessWidget {
  const _CheckCard({required this.check});
  final SecurityCheck check;

  @override
  Widget build(BuildContext context) {
    final col = _stateColor(context, check.state);
    final muted = context.scheme.onSurfaceVariant;
    return Semantics(
      container: true,
      label:
          '${check.title}, ${check.state.word}. ${check.detail}'
          '${check.advice == null ? '' : ' ${check.advice}'}',
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.status.surfaceRaised,
          borderRadius: BorderRadius.circular(controlRadius + 4),
          border: Border.all(
            color: check.state == CheckState.pass
                ? context.status.hairline
                : col.withValues(alpha: 0.55),
          ),
        ),
        child: ExcludeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(_stateIcon(check.state), size: 20, color: col),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      check.title,
                      style: context.text.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  PillBadge(check.state.word, color: col),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                check.group,
                style: context.text.labelSmall?.copyWith(color: muted),
              ),
              const SizedBox(height: 8),
              Text(check.detail, style: context.text.bodySmall),
              if (check.advice != null) ...[
                const SizedBox(height: 6),
                Text(
                  check.advice!,
                  style: context.text.bodySmall?.copyWith(color: muted),
                ),
              ],
              if (check.command != null) ...[
                const SizedBox(height: 10),
                _Command(check.command!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A command to run yourself, with a copy button. The app never runs it.
class _Command extends StatelessWidget {
  const _Command(this.command);
  final String command;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 2, 2, 2),
      decoration: BoxDecoration(
        color: context.scheme.onSurface.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(controlRadius),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              command,
              style: context.text.bodySmall?.copyWith(
                fontFamily: monoFont,
                fontFamilyFallback: monoFamilies,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Copy command',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.copy, size: 16),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: command));
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  const SnackBar(
                    content: Text('Copied. Run it in a terminal yourself.'),
                  ),
                );
            },
          ),
        ],
      ),
    );
  }
}

/// Authentication events from the journal over the last day.
class _Activity extends StatelessWidget {
  const _Activity({required this.logs, required this.onOpenLogs});
  final LogCubit logs;
  final VoidCallback onOpenLogs;

  @override
  Widget build(BuildContext context) {
    final a = logs.analysis;
    int count(LogCategory c) => a?.categories[c]?.count ?? 0;
    final failed = count(LogCategory.authFailure);
    final items = <(LogCategory, String, IconData)>[
      (LogCategory.authFailure, 'Failed logins', Icons.lock_person_outlined),
      (LogCategory.sudo, 'Admin commands', Icons.admin_panel_settings_outlined),
      (LogCategory.login, 'Logins', Icons.login),
      (LogCategory.accountChange, 'Account changes', Icons.manage_accounts),
    ];
    return Section(
      title: 'Activity in the journal · last ${logs.range.label}',
      trailing: TextButton(
        onPressed: onOpenLogs,
        child: const Text('Open logs'),
      ),
      child: a == null
          ? Text(
              logs.error != null
                  ? 'Could not read the logs: ${logs.error!.message}'
                  : 'Reading the logs…',
              style: context.text.bodySmall,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (a.limited)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      'Only your own messages are visible, so failed logins '
                      'and sudo use by others do not show here. The Logs page '
                      'explains how to allow it.',
                      style: context.text.bodySmall?.copyWith(
                        color: context.status.warn,
                      ),
                    ),
                  ),
                CardGrid(
                  minWidth: 200,
                  maxColumns: 4,
                  children: [
                    for (final (cat, label, icon) in items)
                      _Count(
                        icon: icon,
                        label: label,
                        value: count(cat),
                        color: cat == LogCategory.authFailure && failed > 0
                            ? context.status.bad
                            : cat == LogCategory.accountChange && count(cat) > 0
                            ? context.status.warn
                            : null,
                      ),
                  ],
                ),
              ],
            ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({
    required this.icon,
    required this.label,
    required this.value,
    this.color,
  });
  final IconData icon;
  final String label;
  final int value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final col = color ?? context.scheme.onSurface;
    return Semantics(
      container: true,
      label: '$label: $value',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(color: context.status.hairline),
            borderRadius: BorderRadius.circular(controlRadius + 2),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: color ?? context.scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatCount(value),
                      style: context.text.titleMedium?.copyWith(
                        color: col,
                        fontWeight: FontWeight.w600,
                        fontFeatures: tabular,
                      ),
                    ),
                    Text(
                      label,
                      style: context.text.labelSmall?.copyWith(
                        color: context.scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Sessions extends StatelessWidget {
  const _Sessions({required this.report});
  final SecurityReport report;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    return Section(
      title: 'Open sessions',
      child: report.sessions.isEmpty
          ? Text('No sessions reported.', style: context.text.bodySmall)
          : Column(
              children: [
                for (final s in report.sessions)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(
                          s.remote
                              ? Icons.public
                              : Icons.desktop_windows_outlined,
                          size: 18,
                          color: s.remote ? context.status.warn : muted,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${s.user} · ${s.type.isEmpty ? 'session ${s.id}' : s.type}'
                            '${s.tty.isEmpty ? '' : ' on ${s.tty}'}'
                            '${s.seat.isEmpty ? '' : ' · ${s.seat}'}',
                            style: context.text.bodyMedium,
                          ),
                        ),
                        if (s.remote)
                          PillBadge(
                            s.remoteHost.isEmpty
                                ? 'Remote'
                                : 'From ${s.remoteHost}',
                            color: context.status.warn,
                          ),
                        if (s.since.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              s.since,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodySmall?.copyWith(
                                color: muted,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _Logins extends StatelessWidget {
  const _Logins({required this.report});
  final SecurityReport report;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    return Section(
      title: 'Recent logins',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (report.logins.isEmpty)
            Text(
              'No login history was readable.',
              style: context.text.bodySmall,
            )
          else
            for (final l in report.logins)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Icon(
                      l.remote ? Icons.public : Icons.person_outline,
                      size: 18,
                      color: l.remote ? context.status.warn : muted,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${l.user} · ${l.terminal}'
                        '${l.remote ? ' · from ${l.from}' : ''}',
                        style: context.text.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '${l.when}  ${l.status}',
                        textAlign: TextAlign.end,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodySmall?.copyWith(
                          color: l.active ? context.status.ok : muted,
                          fontFeatures: tabular,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          const Divider(height: 24),
          Text(
            'Failed login attempts',
            style: context.text.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          if (report.failedLoginsNote != null)
            Text(
              '${report.failedLoginsNote} To see them here, add your account '
              'to that group, then sign in again.',
              style: context.text.bodySmall?.copyWith(color: muted),
            )
          else if (report.failedLogins.isEmpty)
            Text('None recorded.', style: context.text.bodySmall)
          else
            for (final l in report.failedLogins)
              Text(
                l,
                style: context.text.bodySmall?.copyWith(
                  fontFamily: monoFont,
                  fontFamilyFallback: monoFamilies,
                  color: context.status.bad,
                ),
              ),
        ],
      ),
    );
  }
}
