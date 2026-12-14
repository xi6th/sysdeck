import 'package:flutter/material.dart';
import '../widgets/blocs_builder.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';

import '../../models/app_settings.dart';
import '../../models/app_version.dart';
import '../../data/cli_runner.dart' show composeCliSupported;
import '../../models/docker_models.dart';
import '../../models/kube.dart';
import '../../state/daemon_config_cubit.dart';
import '../../state/kube_cubit.dart';
import '../../state/monitor_cubit.dart';
import '../../state/settings_cubit.dart';
import '../dialogs/login_dialog.dart';
import '../format.dart';
import '../open_url.dart';
import '../theme.dart';
import '../widgets/page_header.dart';
import '../widgets/panel.dart';
import '../widgets/setting_row.dart';
import '../widgets/skeleton.dart' show Reveal;

/// The app's own preferences, the connection, and a read-only look at how
/// the connected daemon is configured.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.settings,
    required this.monitor,
    required this.onConfigure,
  });

  final SettingsCubit settings;
  final MonitorCubit monitor;
  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SettingsCubit, AppSettings>(
      bloc: settings,
      builder: (context, _) => BlocsBuilder(
        blocs: [monitor],
        builder: (context) {
          return LayoutBuilder(
            builder: (context, box) {
              final phone = box.maxWidth < 600;
              final pad = phone ? 12.0 : 20.0;
              final panels = <Widget>[
                _AppearancePanel(settings: settings),
                _MonitoringPanel(settings: settings),
                _HostPanel(monitor: monitor, onConfigure: onConfigure),
                if (settings.kube != null)
                  _KubernetesPanel(settings: settings, kube: settings.kube!),
                _EnginePanel(host: monitor.host),
                if (settings.daemonConfig != null)
                  _DaemonConfigPanel(
                    config: settings.daemonConfig!,
                    local: composeCliSupported(monitor.endpoint),
                  ),
                if (monitor.host != null) _NetworkPanel(host: monitor.host),
                if (monitor.host != null) _ResourcesPanel(host: monitor.host),
                const _NotHerePanel(),
                _AboutPanel(version: settings.version),
              ];
              return ListView(
                padding: EdgeInsets.fromLTRB(pad, 16, pad, 88),
                children: [
                  PageHeader(
                    title: 'Settings',
                    eyebrow: 'PREFERENCES',
                    phone: phone,
                    subtitle:
                        'Preferences for this app, and how the '
                        'connected Docker daemon is set up.',
                  ),
                  for (final (i, panel) in panels.indexed) ...[
                    const SizedBox(height: 16),
                    Reveal(index: i, lift: false, child: panel),
                  ],
                ],
              );
            },
          );
        },
      ),
    );
  }
}

// ---- appearance ------------------------------------------------------------

class _AppearancePanel extends StatelessWidget {
  const _AppearancePanel({required this.settings});
  final SettingsCubit settings;

  @override
  Widget build(BuildContext context) {
    return Panel(
      title: 'Appearance',
      child: SettingRow(
        first: true,
        label: 'Theme',
        help: 'System follows your operating system\'s light or dark mode.',
        control: SegmentedButton<ThemeMode>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: ThemeMode.system,
              label: Text('System'),
              icon: Icon(Icons.brightness_auto_outlined, size: 18),
            ),
            ButtonSegment(
              value: ThemeMode.light,
              label: Text('Light'),
              icon: Icon(Icons.light_mode_outlined, size: 18),
            ),
            ButtonSegment(
              value: ThemeMode.dark,
              label: Text('Dark'),
              icon: Icon(Icons.dark_mode_outlined, size: 18),
            ),
          ],
          selected: {settings.themeMode},
          onSelectionChanged: (s) => settings.setTheme(s.first),
        ),
      ),
    );
  }
}

// ---- monitoring ------------------------------------------------------------

String _durationLabel(Duration d) {
  if (d.inHours >= 1 && d.inMinutes % 60 == 0) {
    final h = d.inHours;
    return '$h hour${h == 1 ? '' : 's'}';
  }
  if (d.inMinutes >= 1 && d.inSeconds % 60 == 0) {
    return '${d.inMinutes} minutes';
  }
  final s = d.inSeconds;
  return '$s second${s == 1 ? '' : 's'}';
}

class _MonitoringPanel extends StatelessWidget {
  const _MonitoringPanel({required this.settings});
  final SettingsCubit settings;

  @override
  Widget build(BuildContext context) {
    final s = settings.settings;
    // Keep a value that came from elsewhere (a test, an old setting)
    // selectable instead of failing to match any choice.
    final refresh = {...refreshChoices, s.refresh}.toList()..sort();
    final history = {...historyChoices, s.history}.toList()..sort();
    return Panel(
      title: 'Monitoring',
      trailing: TextButton(
        onPressed: s == const AppSettings() ? null : settings.reset,
        child: const Text('Reset to defaults'),
      ),
      child: Column(
        children: [
          SettingRow(
            first: true,
            label: 'Refresh every',
            help:
                'How often containers and live stats are read. Container '
                'changes also show up straight away.',
            control: DropdownButton<Duration>(
              value: s.refresh,
              underline: const SizedBox.shrink(),
              items: [
                for (final d in refresh)
                  DropdownMenuItem(value: d, child: Text(_durationLabel(d))),
              ],
              onChanged: (d) {
                if (d != null) settings.setRefresh(d);
              },
            ),
          ),
          SettingRow(
            label: 'Chart history',
            help: 'How far back the CPU, memory and network charts reach.',
            control: SegmentedButton<Duration>(
              showSelectedIcon: false,
              segments: [
                for (final d in history)
                  ButtonSegment(value: d, label: Text(_durationLabel(d))),
              ],
              selected: {s.history},
              onSelectionChanged: (v) => settings.setHistory(v.first),
            ),
          ),
        ],
      ),
    );
  }
}

// ---- host ------------------------------------------------------------------

class _HostPanel extends StatelessWidget {
  const _HostPanel({required this.monitor, required this.onConfigure});
  final MonitorCubit monitor;
  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    final e = monitor.endpoint;
    final (label, color) = switch (monitor.link) {
      LinkState.live => ('Connected', c.ok),
      LinkState.connecting => ('Connecting', c.warn),
      LinkState.error => ('Unreachable', c.bad),
      LinkState.unconfigured => ('Not set up', c.idle),
    };
    return Panel(
      title: 'Docker host',
      child: Column(
        children: [
          SettingRow(
            first: true,
            label: e?.label ?? 'No host chosen',
            help: monitor.error?.message ?? monitor.host?.name,
            control: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PillBadge(label, color: color),
                OutlinedButton.icon(
                  onPressed: onConfigure,
                  icon: const Icon(Icons.dns_outlined, size: 18),
                  label: const Text('Change host…'),
                ),
              ],
            ),
          ),
          SettingRow(
            label: 'Registry account',
            help:
                'Used when pulling private images. Kept in memory for this '
                'session only.',
            control: RegistryButton(monitor: monitor),
          ),
        ],
      ),
    );
  }
}

// ---- engine (read-only) ----------------------------------------------------

String _list(List<String> v, {String none = 'None'}) =>
    v.isEmpty ? none : v.join(', ');

class _EnginePanel extends StatelessWidget {
  const _EnginePanel({required this.host});
  final HostInfo? host;

  @override
  Widget build(BuildContext context) {
    final h = host;
    return Panel(
      title: 'Docker Engine',
      trailing: const PillBadge('Read-only'),
      child: h == null
          ? Text(
              'Connect to a Docker host to see how its engine is set up.',
              style: context.text.bodyMedium?.copyWith(
                color: context.scheme.onSurfaceVariant,
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FactRow('Version', h.serverVersion),
                FactRow('Operating system', h.os),
                FactRow(
                  'Kernel',
                  [
                    h.kernelVersion,
                    h.architecture,
                  ].where((e) => e.isNotEmpty).join(' · '),
                ),
                FactRow('Storage driver', h.storageDriver),
                FactRow('Data directory', h.rootDir),
                FactRow(
                  'Cgroups',
                  [
                    if (h.cgroupDriver.isNotEmpty) h.cgroupDriver,
                    if (h.cgroupVersion.isNotEmpty) 'v${h.cgroupVersion}',
                  ].join(' · '),
                ),
                FactRow('Logging driver', h.loggingDriver),
                FactRow(
                  'Runtimes',
                  h.runtimes.isEmpty
                      ? h.defaultRuntime
                      : '${h.runtimes.join(', ')} (default ${h.defaultRuntime})',
                ),
                FactRow('Live restore', h.liveRestore ? 'On' : 'Off'),
                FactRow('Registry mirrors', _list(h.registryMirrors)),
                FactRow(
                  'Insecure registries',
                  _list(
                    h.insecureRegistries
                        .where((r) => !r.startsWith('127.'))
                        .toList(),
                  ),
                ),
                FactRow('Security options', _list(h.securityOptions)),
                const SizedBox(height: 8),
                Text(
                  'These come from the daemon. To change them, edit '
                  'daemon.json on the Docker host (usually '
                  '/etc/docker/daemon.json) and restart Docker.',
                  style: context.text.bodySmall?.copyWith(
                    color: context.scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
    );
  }
}

class _ResourcesPanel extends StatelessWidget {
  const _ResourcesPanel({required this.host});
  final HostInfo? host;

  @override
  Widget build(BuildContext context) {
    final h = host;
    if (h == null) return const SizedBox.shrink();
    return Panel(
      title: 'Host resources',
      trailing: const PillBadge('Read-only'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FactRow('CPUs', '${h.cpuCount}'),
          FactRow(
            'Memory',
            h.memoryBytes > 0 ? formatBytes(h.memoryBytes) : '',
          ),
          FactRow(
            'Containers',
            '${h.containers} total · ${h.containersRunning} running · '
                '${h.containersPaused} paused · ${h.containersStopped} stopped',
          ),
          FactRow('Images', '${h.images}'),
          const SizedBox(height: 8),
          Text(
            'This is what Docker can use. Limits are set on the host '
            '(or in Docker Desktop\'s own settings), not through the Engine '
            'API.',
            style: context.text.bodySmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

// ---- what is missing, and why ----------------------------------------------

/// Which build this is, so a bug report can name it.
class _AboutPanel extends StatelessWidget {
  const _AboutPanel({required this.version});

  final Future<AppVersion> version;

  static const _repo = 'https://github.com/xi6th/sysdeck';

  @override
  Widget build(BuildContext context) {
    return Panel(
      title: 'About',
      child: FutureBuilder<AppVersion>(
        future: version,
        builder: (context, snap) {
          final v = snap.data;
          final c = context.status;
          final color = switch (v?.channel) {
            ReleaseChannel.stable => c.ok,
            ReleaseChannel.rc || ReleaseChannel.beta => c.warn,
            ReleaseChannel.alpha || ReleaseChannel.dev => c.idle,
            null => c.idle,
          };
          return Column(
            children: [
              SettingRow(
                first: true,
                label: 'Sysdeck',
                help: v == null
                    ? 'Reading the version…'
                    : switch (v.channel) {
                        ReleaseChannel.stable => 'A stable release.',
                        ReleaseChannel.rc =>
                          'A release candidate: nearly final, still being '
                              'tested.',
                        ReleaseChannel.beta =>
                          'A beta: feature complete, may still have bugs.',
                        ReleaseChannel.alpha =>
                          'An alpha: early, expect rough edges.',
                        ReleaseChannel.dev =>
                          'Built from source, not from a release.',
                      },
                control: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SelectableText(
                      v?.name ?? '…',
                      style: context.text.titleMedium?.copyWith(
                        fontFamily: 'Geist Mono',
                      ),
                    ),
                    if (v != null) PillBadge(v.channel.label, color: color),
                  ],
                ),
              ),
              SettingRow(
                label: 'Source and releases',
                help: 'Free and open source under the MIT licence.',
                control: OutlinedButton.icon(
                  onPressed: () => openInBrowser(context, _repo),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('GitHub'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _NotHerePanel extends StatelessWidget {
  const _NotHerePanel();

  @override
  Widget build(BuildContext context) {
    return Panel(
      title: 'Not available here',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Docker Desktop keeps these in its own backend, which this app '
            'does not talk to. A plain Docker Engine has no equivalent, so '
            'they are left out rather than shown as switches that do nothing. '
            'Turning a Kubernetes cluster on or off is one of them: that is '
            'done by Docker Desktop, kind or minikube.',
            style: context.text.bodyMedium?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in const [
                'CPU, memory, swap and disk limits',
                'Resource saver',
                'File sharing',
                'Extensions',
                'Docker Offload',
                'Gordon and Model Runner',
                'Start at sign-in',
                'Software updates',
                'Notifications',
              ])
                Chip(
                  label: Text(t),
                  visualDensity: VisualDensity.compact,
                  side: BorderSide(color: context.status.hairline),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---- kubernetes ------------------------------------------------------------

class _KubernetesPanel extends StatefulWidget {
  const _KubernetesPanel({required this.settings, required this.kube});
  final SettingsCubit settings;
  final KubeCubit kube;

  @override
  State<_KubernetesPanel> createState() => _KubernetesPanelState();
}

class _KubernetesPanelState extends State<_KubernetesPanel> {
  @override
  void initState() {
    super.initState();
    if (widget.kube.status.state == KubeState.unknown) widget.kube.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    return BlocsBuilder(
      blocs: [widget.kube],
      builder: (context) {
        final k = widget.kube.status;
        final (label, color) = switch (k.state) {
          KubeState.unknown => ('Checking', c.idle),
          KubeState.noKubectl => ('kubectl not found', c.idle),
          KubeState.noContext => ('No cluster selected', c.warn),
          KubeState.unreachable => ('Unreachable', c.bad),
          KubeState.ready => ('Running', c.ok),
        };
        return Panel(
          title: 'Kubernetes',
          trailing: IconButton(
            tooltip: 'Check again',
            onPressed: widget.kube.busy ? null : widget.kube.refresh,
            icon: widget.kube.busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, size: 20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingRow(
                first: true,
                label: k.context.isEmpty ? 'Cluster' : k.context,
                help: switch (k.state) {
                  KubeState.noKubectl =>
                    'Install kubectl to see the cluster your tools are using.',
                  KubeState.noContext =>
                    'kubectl has no current context. Start a cluster '
                        '(Docker Desktop, kind, minikube) or pick one with '
                        '`kubectl config use-context`.',
                  KubeState.unreachable =>
                    k.detail.isEmpty ? 'The cluster did not answer.' : k.detail,
                  KubeState.ready =>
                    '${k.nodes.length} node${k.nodes.length == 1 ? '' : 's'}'
                        '${k.clientVersion.isEmpty ? '' : ' · kubectl ${k.clientVersion}'}',
                  KubeState.unknown => null,
                },
                control: PillBadge(label, color: color),
              ),
              for (final n in k.nodes)
                FactRow(
                  n.name,
                  [
                    n.ready ? 'Ready' : 'Not ready',
                    if (n.roles.isNotEmpty) n.roles.join(', '),
                    if (n.version.isNotEmpty) n.version,
                  ].join(' · '),
                ),
              SettingRow(
                label: 'Hide Kubernetes system containers',
                help:
                    'Leaves kube-system pods (API server, DNS, proxy) out of '
                    'the container lists and totals, as Docker Desktop does.',
                control: Switch(
                  value: widget.settings.settings.hideKubeSystem,
                  onChanged: widget.settings.setHideKubeSystem,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---- daemon.json -----------------------------------------------------------

class _DaemonConfigPanel extends StatefulWidget {
  const _DaemonConfigPanel({required this.config, required this.local});
  final DaemonConfigCubit config;
  final bool local;

  @override
  State<_DaemonConfigPanel> createState() => _DaemonConfigPanelState();
}

class _DaemonConfigPanelState extends State<_DaemonConfigPanel> {
  final _text = TextEditingController();
  String? _problem;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    if (widget.local) _load();
  }

  Future<void> _load() async {
    await widget.config.load();
    if (!mounted) return;
    setState(() {
      _text.text = widget.config.savedText;
      _problem = null;
      _dirty = false;
    });
  }

  Future<void> _save() async {
    final ok = await widget.config.save(_text.text);
    if (!mounted || !ok) return;
    setState(() {
      _text.text = widget.config.savedText;
      _dirty = false;
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final muted = context.text.bodySmall?.copyWith(
      color: context.scheme.onSurfaceVariant,
    );
    if (!widget.local) {
      return Panel(
        title: 'Daemon configuration',
        child: Text(
          'daemon.json lives on the Docker host. This app can only edit it '
          'when it is connected to the Docker running on this machine.',
          style: muted,
        ),
      );
    }
    return BlocsBuilder(
      blocs: [widget.config],
      builder: (context) {
        final cfg = widget.config;
        final canSave = _dirty && _problem == null && !cfg.busy;
        return Panel(
          title: 'Daemon configuration',
          trailing: TextButton.icon(
            onPressed: cfg.busy ? null : _load,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Reload'),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                cfg.path,
                style: context.text.bodySmall?.copyWith(
                  fontFamily: monoFont,
                  fontFamilyFallback: monoFamilies,
                  color: context.scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              if (cfg.loaded && !cfg.exists && cfg.error == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'This file does not exist yet. Saving creates it.',
                    style: muted,
                  ),
                ),
              TextField(
                controller: _text,
                enabled: cfg.loaded && !cfg.busy,
                minLines: 6,
                maxLines: 16,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                enableSuggestions: false,
                inputFormatters: [FilteringTextInputFormatter.deny('\u0000')],
                style: const TextStyle(
                  fontFamily: monoFont,
                  fontFamilyFallback: monoFamilies,
                  fontSize: 13,
                ),
                decoration: InputDecoration(
                  labelText: 'daemon.json',
                  hintText:
                      '{\n  "registry-mirrors": ["https://mirror.example"]\n}',
                  border: const OutlineInputBorder(),
                  errorText: _problem,
                ),
                onChanged: (v) => setState(() {
                  _dirty = v != cfg.savedText;
                  _problem = DaemonConfigCubit.validate(v);
                }),
              ),
              if (cfg.error != null) ...[
                const SizedBox(height: 8),
                Text(
                  cfg.error!,
                  style: context.text.bodySmall?.copyWith(
                    color: context.status.bad,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    onPressed: canSave ? _save : null,
                    child: const Text('Save'),
                  ),
                  if (cfg.justSaved)
                    Text(
                      'Saved. Restart Docker for the change to take effect '
                      '(the old file is kept as daemon.json.bak).',
                      style: muted,
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---- network and proxies (read-only) ---------------------------------------

class _NetworkPanel extends StatelessWidget {
  const _NetworkPanel({required this.host});
  final HostInfo? host;

  @override
  Widget build(BuildContext context) {
    final h = host;
    if (h == null) return const SizedBox.shrink();
    return Panel(
      title: 'Network and proxies',
      trailing: const PillBadge('Read-only'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FactRow('HTTP proxy', h.httpProxy),
          FactRow('HTTPS proxy', h.httpsProxy),
          FactRow('No proxy', h.noProxy),
          FactRow(
            'Default address pools',
            _list(h.addressPools, none: 'Docker\'s built-in ranges'),
          ),
          const SizedBox(height: 8),
          Text(
            'Proxies are the ones the daemon itself uses to pull images. '
            'Set them with "proxies" and "default-address-pools" in '
            'daemon.json above.',
            style: context.text.bodySmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
