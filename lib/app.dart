import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:package_info_plus/package_info_plus.dart';

import 'data/cli_runner.dart';
import 'data/page_store.dart';
import 'data/daemon_config_file.dart';
import 'data/kubectl.dart';
import 'data/docker_api.dart';
import 'data/docker_transport.dart';
import 'data/endpoint_store.dart';
import 'models/docker_models.dart';
import 'models/app_settings.dart';
import 'models/endpoint.dart';
import 'data/hub_api.dart';
import 'data/registry_login_source.dart';
import 'data/web_login.dart';
import 'data/settings_store.dart';
import 'state/compose_actions.dart';
import 'state/daemon_config_cubit.dart';
import 'state/kube_cubit.dart';
import 'state/hub_cubit.dart';
import 'data/disk_scanner.dart';
import 'data/log_source.dart';
import 'data/security_source.dart';
import 'data/host_source.dart';
import 'data/process_source.dart';
import 'state/mcp_cubit.dart';
import 'state/disk_usage_cubit.dart';
import 'state/log_cubit.dart';
import 'state/security_cubit.dart';
import 'state/host_cubit.dart';
import 'state/process_cubit.dart';
import 'state/settings_cubit.dart';
import 'state/monitor_cubit.dart';
import 'state/resources_cubit.dart';
import 'ui/connection_dialog.dart';
import 'ui/dashboard_page.dart';
import 'ui/theme.dart';

Future<String> _packageVersion() async =>
    (await PackageInfo.fromPlatform()).version;

DockerApi defaultApiFactory(DockerEndpoint e) =>
    DockerClient(createTransport(e));

class SysdeckApp extends StatefulWidget {
  const SysdeckApp({
    super.key,
    this.apiFactory = defaultApiFactory,
    this.store,
    this.initialEndpoint,
    this.interval = const Duration(seconds: 3),
    this.hubApi,
    this.loginSource,
    this.webLogin,
    this.cli,
    this.settingsStore,
    this.kubectl,
    this.daemonConfigFile,
    this.processSource,
    this.hostSource,
    this.diskScanner,
    this.securitySource,
    this.logSource,
    this.versionLoader = _packageVersion,
  });

  final ApiFactory apiFactory;

  /// Null skips persistence (tests).
  final EndpointStore? store;

  /// Skips loading the saved endpoint when set (tests).
  final DockerEndpoint? initialEndpoint;
  final Duration interval;

  /// Overridable for tests; defaults to the real Docker Hub.
  final HubApi? hubApi;

  /// Where this computer's Docker login is read from; null leaves the app
  /// to sign-in by hand only.
  final RegistryLoginSource? loginSource;

  /// Signs in through the browser; null leaves only the token form.
  final WebLogin? webLogin;

  /// Overridable for tests; defaults to running the real `docker`.
  final CliRunner? cli;

  /// Null skips persisting preferences (tests).
  final SettingsStore? settingsStore;

  /// Overridable for tests; defaults to running the real `kubectl`.
  final Kubectl? kubectl;

  /// Overridable for tests; defaults to this machine's daemon.json.
  final DaemonConfigFile? daemonConfigFile;

  /// Overridable for tests; defaults to reading this machine's /proc.
  final ProcessSource? processSource;

  /// Overridable for tests; defaults to reading this machine's /proc.
  final HostSource? hostSource;

  /// Overridable for tests; defaults to running `du` and `find`.
  final DiskScanner? diskScanner;

  /// Replaceable for tests.
  final SecuritySource? securitySource;
  final LogSource? logSource;

  /// Reads the app's version text; replaceable for tests.
  final Future<String> Function() versionLoader;

  @override
  State<SysdeckApp> createState() => _SysdeckAppState();
}

class _SysdeckAppState extends State<SysdeckApp> {
  final _navigator = GlobalKey<NavigatorState>();
  final _pages = PageStore();
  late final MonitorCubit _monitor = MonitorCubit(
    apiFactory: widget.apiFactory,
    interval: widget.interval,
    loginSource: widget.loginSource,
    webLogin: widget.webLogin,
  );
  late final ResourcesCubit _resources;
  late final ComposeActions _compose;
  late final HubCubit _hub;
  late final McpCubit _mcp;
  late final ProcessCubit _processes;
  late final HostCubit _host;
  late final DiskUsageCubit _disk;
  late final SecurityCubit _security;
  late final LogCubit _logs;
  late final KubeCubit _kube;
  late final DaemonConfigCubit _daemonConfig;
  late final SettingsCubit _settings;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _resources = ResourcesCubit(_monitor);
    _compose = ComposeActions(_monitor);
    _hub = HubCubit(_monitor, api: widget.hubApi);
    _mcp = McpCubit(_monitor, cli: widget.cli);
    _processes = ProcessCubit(widget.processSource ?? ProcessSource());
    _host = HostCubit(widget.hostSource ?? HostSource());
    _disk = DiskUsageCubit(widget.diskScanner ?? DiskScanner());
    _security = SecurityCubit(widget.securitySource ?? SecuritySource());
    _logs = LogCubit(widget.logSource ?? LogSource());
    _kube = KubeCubit(kubectl: widget.kubectl);
    _daemonConfig = DaemonConfigCubit(file: widget.daemonConfigFile);
    _settings = SettingsCubit(
      _monitor,
      store: widget.settingsStore,
      kube: _kube,
      daemonConfig: _daemonConfig,
      versionLoader: widget.versionLoader,
    );
    // Stop polling while the app is in the background.
    _lifecycle = AppLifecycleListener(
      onHide: _monitor.pause,
      onShow: _monitor.resume,
    );
    _start();
  }

  Future<void> _start() async {
    await _settings.load();
    if (!mounted) return;
    final endpoint =
        widget.initialEndpoint ??
        await widget.store?.load() ??
        DockerEndpoint.platformDefault();
    if (!mounted) return;
    if (endpoint != null) await _monitor.connect(endpoint);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _resources.close();
    _hub.close();
    _mcp.close();
    _processes.close();
    _host.close();
    _disk.close();
    _security.close();
    _logs.close();
    _settings.close();
    _kube.close();
    _daemonConfig.close();
    _monitor.close();
    super.dispose();
  }

  Future<HostInfo> _test(DockerEndpoint endpoint) async {
    final api = widget.apiFactory(endpoint);
    try {
      return await api.info();
    } finally {
      api.close();
    }
  }

  Future<void> _configure() async {
    final context = _navigator.currentContext;
    if (context == null) return;
    final chosen = await showDialog<DockerEndpoint>(
      context: context,
      builder: (_) => ConnectionDialog(current: _monitor.endpoint, test: _test),
    );
    if (chosen == null) return;
    await widget.store?.save(chosen);
    await _monitor.connect(chosen);
  }

  @override
  Widget build(BuildContext context) {
    // The app owns these cubits; everything below can read them from context.
    return MultiBlocProvider(
      providers: [
        BlocProvider<MonitorCubit>.value(value: _monitor),
        BlocProvider<ResourcesCubit>.value(value: _resources),
        BlocProvider<HubCubit>.value(value: _hub),
        BlocProvider<McpCubit>.value(value: _mcp),
        BlocProvider<ProcessCubit>.value(value: _processes),
        BlocProvider<HostCubit>.value(value: _host),
        BlocProvider<DiskUsageCubit>.value(value: _disk),
        BlocProvider<SecurityCubit>.value(value: _security),
        BlocProvider<LogCubit>.value(value: _logs),
        BlocProvider<KubeCubit>.value(value: _kube),
        BlocProvider<DaemonConfigCubit>.value(value: _daemonConfig),
        BlocProvider<SettingsCubit>.value(value: _settings),
      ],
      child: BlocBuilder<SettingsCubit, AppSettings>(
        buildWhen: (a, b) => a.themeMode != b.themeMode,
        builder: (context, settings) => MaterialApp(
          navigatorKey: _navigator,
          title: 'Sysdeck',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: settings.themeMode,
          home: DashboardPage(
            controller: _monitor,
            resources: _resources,
            compose: _compose,
            hub: _hub,
            mcp: _mcp,
            processes: _processes,
            host: _host,
            disk: _disk,
            security: _security,
            logs: _logs,
            pageStore: widget.store == null ? null : _pages,
            settings: _settings,
            onConfigure: _configure,
            openDetail: (c) => detailRoute(_monitor, c),
          ),
        ),
      ),
    );
  }
}
