import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:systems/app.dart';
import 'package:systems/data/cli_runner.dart' show CliResult;
import 'package:systems/data/daemon_config_file.dart';
import 'package:systems/data/kubectl.dart';
import 'package:systems/data/settings_store.dart';
import 'package:systems/models/kube.dart';
import 'package:systems/state/daemon_config_cubit.dart';
import 'package:systems/state/kube_cubit.dart';
import 'package:systems/models/app_settings.dart';
import 'package:systems/models/docker_models.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/models/metrics.dart';
import 'package:systems/state/monitor_cubit.dart';
import 'package:systems/state/settings_cubit.dart';
import 'package:systems/ui/connection_dialog.dart';

import 'fakes.dart';

const _info = {
  'Name': 'build-box',
  'ServerVersion': '29.10.0',
  'NCPU': 8,
  'MemTotal': 16 * 1024 * 1024 * 1024,
  'OperatingSystem': 'Debian GNU/Linux 13',
  'KernelVersion': '6.12.118',
  'Architecture': 'x86_64',
  'Driver': 'overlayfs',
  'CgroupDriver': 'systemd',
  'CgroupVersion': '2',
  'LoggingDriver': 'json-file',
  'DefaultRuntime': 'runc',
  'Runtimes': {'runc': {}, 'io.containerd.runc.v2': {}},
  'DockerRootDir': '/var/lib/docker',
  'LiveRestoreEnabled': true,
  'RegistryConfig': {
    'Mirrors': ['https://mirror.example/'],
    'InsecureRegistryCIDRs': ['127.0.0.0/8', '10.0.0.0/8'],
  },
  'SecurityOptions': ['name=seccomp,profile=builtin', 'name=cgroupns'],
  'Containers': 4,
  'ContainersRunning': 2,
  'ContainersPaused': 0,
  'ContainersStopped': 2,
  'Images': 9,
};

class FakeDaemonFile implements DaemonConfigFile {
  FakeDaemonFile(this.text, {this.denyWrite = false});
  String? text;
  bool denyWrite;
  String? backup;
  @override
  String get path => '/etc/docker/daemon.json';
  @override
  Future<String?> read() async => text;
  @override
  Future<void> write(String t) async {
    if (denyWrite) throw const DaemonConfigException('No permission to write.');
    backup = text;
    text = t;
  }
}

const _nodes =
    '{"items":[{"metadata":{"name":"desktop-control-plane","labels":'
    '{"node-role.kubernetes.io/control-plane":""}},"status":{"conditions":'
    '[{"type":"Ready","status":"True"}],"nodeInfo":{"kubeletVersion":"v1.34.1"}}}]}';

Kubectl fakeKubectl(Map<String, CliResult> script) =>
    (args) async =>
        script[args.join(' ')] ?? const CliResult(1, '', 'unexpected call');

final _kubeUp = {
  'version --client -o json': const CliResult(
    0,
    '{"clientVersion":{"gitVersion":"v1.34.1"}}',
    '',
  ),
  'config current-context': const CliResult(0, 'docker-desktop\n', ''),
  'get nodes -o json --request-timeout=8s': const CliResult(0, _nodes, ''),
};

void main() {
  group('Kubernetes', () {
    test('parses kubectl output', () {
      expect(
        KubeStatus.parseClientVersion(
          '{"clientVersion":{"gitVersion":"v1.2"}}',
        ),
        'v1.2',
      );
      final n = KubeStatus.parseNodes(_nodes).single;
      expect(
        (n.name, n.ready, n.version),
        ('desktop-control-plane', true, 'v1.34.1'),
      );
      expect(n.roles, ['control-plane']);
      expect(KubeStatus.parseNodes('not json'), isEmpty);
    });

    test('reports each way a cluster can be unavailable', () async {
      final none = KubeCubit(
        kubectl: fakeKubectl({
          'version --client -o json': const CliResult(
            127,
            '',
            'kubectl was not found.',
          ),
        }),
      );
      await none.refresh();
      expect(none.status.state, KubeState.noKubectl);

      final noCtx = KubeCubit(
        kubectl: fakeKubectl({
          ..._kubeUp,
          'config current-context': const CliResult(
            1,
            '',
            'error: current-context is not set',
          ),
        }),
      );
      await noCtx.refresh();
      expect(noCtx.status.state, KubeState.noContext);

      final down = KubeCubit(
        kubectl: fakeKubectl({
          ..._kubeUp,
          'get nodes -o json --request-timeout=8s': const CliResult(
            1,
            '',
            'connection refused\nmore',
          ),
        }),
      );
      await down.refresh();
      expect(down.status.state, KubeState.unreachable);
      expect(down.status.detail, 'connection refused');

      final up = KubeCubit(kubectl: fakeKubectl(_kubeUp));
      await up.refresh();
      expect(up.status.state, KubeState.ready);
      expect(up.status.context, 'docker-desktop');
      expect(up.status.nodes, hasLength(1));
    });
  });

  group('daemon.json', () {
    test('validates before saving and keeps a backup', () async {
      expect(DaemonConfigCubit.validate('{"a": 1}'), isNull);
      expect(DaemonConfigCubit.validate(''), isNull);
      expect(DaemonConfigCubit.validate('[1]'), contains('object'));
      expect(DaemonConfigCubit.validate('{oops'), contains('Not valid JSON'));

      final file = FakeDaemonFile('{"debug":false}');
      final c = DaemonConfigCubit(file: file);
      await c.load();
      expect(c.savedText, '{"debug":false}');
      expect(await c.save('{oops'), isFalse);
      expect(file.text, '{"debug":false}');
      expect(await c.save('{"debug":true}'), isTrue);
      expect(file.backup, '{"debug":false}');
      expect(file.text, contains('"debug": true'));
      expect(c.justSaved, isTrue);
    });

    test('a refused write is reported, not thrown', () async {
      final c = DaemonConfigCubit(file: FakeDaemonFile(null, denyWrite: true));
      await c.load();
      expect(c.exists, isFalse);
      expect(await c.save('{}'), isFalse);
      expect(c.error, contains('No permission'));
    });
  });

  group('system containers', () {
    test(
      'hiding them removes them from the lists, showing restores them',
      () async {
        final api = FakeDockerApi([
          container('web'),
          container('k8s_dns_dns-1_kube-system_abc_0'),
        ]);
        final monitor = MonitorCubit(
          apiFactory: (_) => api,
          interval: const Duration(seconds: 30),
        );
        await monitor.connect(const DockerEndpoint.socket());
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(monitor.containers, hasLength(2));
        final settings = SettingsCubit(monitor);
        await settings.setHideKubeSystem(true);
        expect(monitor.containers.map((c) => c.name), ['web']);
        expect(monitor.runningCount, 1);
        await settings.setHideKubeSystem(false);
        expect(monitor.containers, hasLength(2));
        monitor.close();
      },
    );

    test('kube-system pods are recognised', () {
      final sys = container('k8s_coredns_coredns-1_kube-system_abc_0');
      final mine = container('web');
      expect(sys.isKubeSystem, isTrue);
      expect(mine.isKubeSystem, isFalse);
    });
  });

  group('AppSettings', () {
    test('round-trips through JSON', () {
      const s = AppSettings(
        themeMode: ThemeMode.dark,
        refresh: Duration(seconds: 10),
        history: Duration(minutes: 15),
      );
      expect(AppSettings.fromJson(s.toJson()), s);
    });

    test('bad or missing values fall back instead of breaking start-up', () {
      final s = AppSettings.fromJson({
        'theme': 'neon',
        'refreshSeconds': -4,
        'historyMinutes': 'lots',
      });
      expect(s, const AppSettings());
      const keep = AppSettings(refresh: Duration(seconds: 30));
      expect(AppSettings.fromJson({}, fallback: keep), keep);
    });
  });

  group('SettingsStore', () {
    test('saves and loads, and reports nothing saved as null', () async {
      SharedPreferences.setMockInitialValues({});
      final store = SettingsStore();
      expect(await store.load(), isNull);
      await store.save(const AppSettings(themeMode: ThemeMode.light));
      expect((await store.load())!.themeMode, ThemeMode.light);
    });

    test('a damaged file is ignored', () async {
      SharedPreferences.setMockInitialValues({'app_settings': '{nope'});
      expect(await SettingsStore().load(), isNull);
    });
  });

  group('SettingsCubit', () {
    late FakeDockerApi api;
    late MonitorCubit monitor;

    setUp(() {
      api = FakeDockerApi([container('db')]);
      monitor = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(seconds: 30),
      );
    });
    tearDown(() => monitor.close());

    test('starts from what the monitor was built with', () {
      final c = SettingsCubit(monitor);
      expect(c.settings.refresh, const Duration(seconds: 30));
      c.close();
    });

    test('changes reach the running monitor and are saved', () async {
      SharedPreferences.setMockInitialValues({});
      final store = SettingsStore();
      final c = SettingsCubit(monitor, store: store);
      await c.setRefresh(const Duration(seconds: 5));
      await c.setHistory(const Duration(minutes: 15));
      await c.setTheme(ThemeMode.dark);
      expect(monitor.interval, const Duration(seconds: 5));
      expect(monitor.historyWindow, const Duration(minutes: 15));
      final saved = (await store.load())!;
      expect(saved.themeMode, ThemeMode.dark);
      expect(saved.refresh, const Duration(seconds: 5));
      c.close();
    });

    test('load applies what was saved last time', () async {
      SharedPreferences.setMockInitialValues({});
      final store = SettingsStore();
      await store.save(
        const AppSettings(
          themeMode: ThemeMode.light,
          refresh: Duration(seconds: 10),
        ),
      );
      final c = SettingsCubit(monitor, store: store);
      await c.load();
      expect(c.themeMode, ThemeMode.light);
      expect(monitor.interval, const Duration(seconds: 10));
      c.close();
    });

    test('with nothing saved, load leaves the monitor alone', () async {
      SharedPreferences.setMockInitialValues({});
      final c = SettingsCubit(monitor, store: SettingsStore());
      await c.load();
      expect(monitor.interval, const Duration(seconds: 30));
      c.close();
    });

    test('reset restores the defaults', () async {
      final c = SettingsCubit(monitor);
      await c.setRefresh(const Duration(seconds: 1));
      await c.reset();
      expect(c.settings, const AppSettings());
      expect(monitor.interval, const Duration(seconds: 3));
      c.close();
    });
  });

  group('live changes in the monitor', () {
    test('a shorter interval polls sooner without reconnecting', () async {
      final api = FakeDockerApi([container('db')]);
      final m = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(minutes: 5),
      );
      await m.connect(const DockerEndpoint.socket());
      final before = api.polls;
      m.interval = const Duration(milliseconds: 20);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(api.polls, greaterThan(before));
      m.close();
    });

    test('a shorter history window drops older chart points at once', () {
      final s = MetricSeries();
      final t0 = DateTime(2026, 1, 1);
      for (var i = 0; i < 100; i++) {
        s.add(
          RawStats(
            at: t0.add(Duration(minutes: i)),
            cpuTotal: i * 1000,
            systemCpu: i * 100000,
            onlineCpus: 1,
            memUsed: 1,
            memLimit: 2,
            netRx: 0,
            netTx: 0,
            blockRead: 0,
            blockWrite: 0,
            pids: 1,
          ),
        );
      }
      final before = s.points.length;
      s.window = const Duration(minutes: 5);
      expect(s.points.length, lessThan(before));
      expect(s.points.length, lessThanOrEqualTo(5));
      expect(s.latest, isNotNull);
    });
  });

  group('HostInfo', () {
    test('reads the engine details out of /info', () {
      final h = HostInfo.fromJson(_info);
      expect(h.storageDriver, 'overlayfs');
      expect(h.cgroupVersion, '2');
      expect(h.runtimes, ['io.containerd.runc.v2', 'runc']);
      expect(h.liveRestore, isTrue);
      expect(h.registryMirrors, ['https://mirror.example/']);
      expect(h.containersRunning, 2);
      expect(h.images, 9);
    });

    test('an old or sparse /info still parses', () {
      final h = HostInfo.fromJson({'Name': 'x'});
      expect(h.runtimes, isEmpty);
      expect(h.liveRestore, isFalse);
      expect(h.images, 0);
    });
  });

  group('Settings page', () {
    late FakeDockerApi api;
    late FakeDaemonFile daemon;

    setUp(() {
      daemon = FakeDaemonFile('{"debug": false}');
      api = FakeDockerApi([
        container('db'),
        container('k8s_dns_x_kube-system_1_0'),
      ])..hostInfo = HostInfo.fromJson(_info);
    });

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> pumpApp(
      WidgetTester t, {
      Size size = const Size(1440, 3600),
    }) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          apiFactory: (_) => api,
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          kubectl: fakeKubectl(_kubeUp),
          daemonConfigFile: daemon,
        ),
      );
      await settle(t);
    }

    Future<void> finish(WidgetTester t) => t.pumpWidget(const SizedBox());

    testWidgets('opens from the sidebar and shows the daemon read-only', (
      t,
    ) async {
      await pumpApp(t);
      await t.tap(find.text('Settings').first);
      await settle(t);
      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('Docker Engine'), findsOneWidget);
      expect(find.text('overlayfs'), findsOneWidget);
      expect(find.text('/var/lib/docker'), findsOneWidget);
      expect(find.text('https://mirror.example/'), findsOneWidget);
      // The loopback range is noise; the real one is listed.
      expect(find.text('10.0.0.0/8'), findsOneWidget);
      expect(find.text('127.0.0.0/8'), findsNothing);
      await finish(t);
    });

    testWidgets('choosing Dark switches the whole app', (t) async {
      await pumpApp(t);
      await t.tap(find.text('Settings').first);
      await settle(t);
      expect(
        t.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.system,
      );
      await t.tap(find.text('Dark'));
      await settle(t);
      expect(
        t.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      await finish(t);
    });

    testWidgets('the refresh interval and chart history can be changed', (
      t,
    ) async {
      await pumpApp(t);
      await t.tap(find.text('Settings').first);
      await settle(t);
      await t.tap(find.text('5 minutes'));
      await settle(t);
      expect(find.text('Reset to defaults'), findsOneWidget);
      await t.tap(find.text('Reset to defaults'));
      await settle(t);
      expect(
        t
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Reset to defaults'),
            )
            .onPressed,
        isNull,
      );
      await finish(t);
    });

    testWidgets(
      'shows the Kubernetes cluster and hides its system containers',
      (t) async {
        await pumpApp(t);
        await t.tap(find.text('Settings').first);
        await settle(t);
        expect(find.text('Kubernetes'), findsWidgets);
        expect(find.text('docker-desktop'), findsOneWidget);
        expect(find.text('Running'), findsWidgets);
        expect(find.textContaining('desktop-control-plane'), findsOneWidget);
        final monitor = t.widget<Switch>(find.byType(Switch));
        expect(monitor.value, isFalse);
        await t.tap(find.byType(Switch));
        await settle(t);
        expect(t.widget<Switch>(find.byType(Switch)).value, isTrue);
        await finish(t);
      },
    );

    testWidgets('edits daemon.json, refusing invalid JSON', (t) async {
      await pumpApp(t);
      await t.tap(find.text('Settings').first);
      await settle(t);
      expect(find.text('/etc/docker/daemon.json'), findsOneWidget);
      final field = find.widgetWithText(TextField, 'daemon.json');
      await t.ensureVisible(field);
      await t.enterText(field, '{oops');
      await settle(t);
      expect(find.textContaining('Not valid JSON'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
            .onPressed,
        isNull,
      );
      await t.enterText(field, '{"debug": true}');
      await settle(t);
      await t.tap(find.widgetWithText(FilledButton, 'Save'));
      await settle(t);
      expect(daemon.text, contains('"debug": true'));
      expect(find.textContaining('Restart Docker'), findsOneWidget);
      await finish(t);
    });

    testWidgets('Change host opens the connection dialog', (t) async {
      await pumpApp(t);
      await t.tap(find.text('Settings').first);
      await settle(t);
      await t.tap(find.text('Change host…'));
      await settle(t);
      expect(find.byType(ConnectionDialog), findsOneWidget);
      await finish(t);
    });

    testWidgets('on a phone the gear opens it and no tab is added', (t) async {
      await pumpApp(t, size: const Size(375, 800));
      expect(find.byType(NavigationDestination), findsNWidgets(8));
      await t.tap(find.byTooltip('Settings'));
      await settle(t);
      expect(find.text('Appearance'), findsOneWidget);
      expect(find.byType(NavigationDestination), findsNWidgets(8));
      expect(t.takeException(), isNull);
      await finish(t);
    });

    testWidgets('fits a tablet', (t) async {
      await pumpApp(t, size: const Size(768, 1024));
      await t.tap(find.byTooltip('Settings'));
      await settle(t);
      await t.scrollUntilVisible(
        find.text('Docker Engine'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Docker Engine'), findsOneWidget);
      expect(t.takeException(), isNull);
      await finish(t);
    });
  });
}
