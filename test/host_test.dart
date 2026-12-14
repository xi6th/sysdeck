import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:systems/app.dart';
import 'package:systems/data/endpoint_store.dart';
import 'package:systems/data/host_source.dart';
import 'package:systems/data/host_source_io.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/models/host_metrics.dart';
import 'package:systems/ui/theme.dart';
import 'package:systems/ui/widgets/panel.dart';
import 'package:systems/ui/widgets/time_series_chart.dart';
import 'package:systems/ui/widgets/usage_color.dart';

import 'disk_fakes.dart';
import 'fakes.dart';

HostSnapshot snap({
  double cpu = 92,
  double mem = 0.5,
  List<BatteryInfo> batteries = const [],
  List<TempSensor>? temps,
}) => HostSnapshot(
  info: const HostInfo(
    hostname: 'build-box',
    os: 'Debian GNU/Linux 13',
    kernel: '6.12.0',
    cpuModel: 'Test CPU',
  ),
  at: DateTime(2026),
  cpuPercent: cpu,
  cores: 4,
  perCore: [cpu, 10, 70, 30],
  memTotal: 16 << 30,
  memUsed: (mem * (16 << 30)).round(),
  memCached: 2 << 30,
  swapTotal: 0,
  swapUsed: 0,
  load1: 1,
  load5: 1,
  load15: 1,
  uptime: const Duration(hours: 3),
  disks: const [
    DiskUsage(
      device: '/dev/nvme0n1p2',
      mount: '/',
      fs: 'ext4',
      total: 100 << 30,
      used: 95 << 30,
    ),
    DiskUsage(
      device: '/dev/sda1',
      mount: '/data',
      fs: 'ext4',
      total: 100 << 30,
      used: 20 << 30,
    ),
  ],
  diskIo: const [DiskIo('nvme0n1', 1024, 2048)],
  nets: const [
    NetIface(
      name: 'eth0',
      up: true,
      rxBytes: 1 << 30,
      txBytes: 1 << 20,
      rxRate: 2048,
      txRate: 512,
      rxErrors: 0,
      txErrors: 0,
    ),
    NetIface(
      name: 'veth123',
      up: true,
      rxBytes: 1,
      txBytes: 1,
      rxRate: 0,
      txRate: 0,
      rxErrors: 0,
      txErrors: 0,
    ),
  ],
  temps:
      temps ??
      const [
        TempSensor(
          chip: 'coretemp',
          label: 'Package id 0',
          celsius: 88,
          high: 90,
          critical: 100,
        ),
        TempSensor(chip: 'nvme', label: 'Composite', celsius: 40),
      ],
  fans: const [FanSensor('thinkpad', 'fan1', 2300)],
  batteries: batteries,
  processCount: 321,
);

class FakeHostSource implements HostSource {
  FakeHostSource(this.s);
  HostSnapshot s;
  @override
  bool get supported => true;
  @override
  Future<HostSnapshot> read() async => s;
  @override
  Future<List<ListeningPort>> ports() async => const [
    ListeningPort(
      proto: 'tcp',
      address: '0.0.0.0',
      port: 22,
      process: 'sshd',
      pid: 7,
    ),
    ListeningPort(proto: 'tcp', address: '127.0.0.1', port: 5432),
  ];
  @override
  Future<List<ServiceUnit>> services() async => const [
    ServiceUnit(
      name: 'ssh',
      load: 'loaded',
      active: 'active',
      sub: 'running',
      description: 'OpenSSH server',
    ),
    ServiceUnit(
      name: 'broken',
      load: 'loaded',
      active: 'failed',
      sub: 'failed',
      description: 'A failed unit',
    ),
    ServiceUnit(
      name: 'idle',
      load: 'loaded',
      active: 'inactive',
      sub: 'dead',
      description: 'Not running',
    ),
  ];
}

void main() {
  test('levels: green under 60%, amber to 85%, red above', () {
    expect(usageLevel(0.2), Level.ok);
    expect(usageLevel(0.6), Level.warn);
    expect(usageLevel(0.84), Level.warn);
    expect(usageLevel(0.85), Level.bad);
    expect(tempLevel(50), Level.ok);
    expect(tempLevel(75), Level.warn);
    expect(tempLevel(90), Level.bad);
    // Against the chip's own limits: 88 °C with high 90 / crit 100.
    expect(tempLevel(88, high: 90, critical: 100), Level.warn);
    expect(tempLevel(96, high: 90, critical: 100), Level.bad);
    expect(batteryLevel(5, charging: false), Level.bad);
    expect(batteryLevel(5, charging: true), Level.ok);
    expect(batteryLevel(20, charging: false), Level.warn);
  });

  group('pages', () {
    Future<void> open(
      WidgetTester t,
      String item, {
      Size size = const Size(1440, 1600),
    }) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          apiFactory: (_) => FakeDockerApi([container('web')]),
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          hostSource: FakeHostSource(snap()),
          diskScanner: FakeScanner(),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      await t.tap(
        find
            .descendant(
              of: find.byType(NavigationRail).evaluate().isEmpty
                  ? find.byType(Scaffold).first
                  : find.byType(Scaffold).first,
              matching: find.text(item),
            )
            .first,
      );
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
    }

    Color? colorOf(WidgetTester t, String text) =>
        t.widget<Text>(find.text(text).first).style?.color;

    testWidgets('overview colour-codes by load', (t) async {
      await open(t, 'System overview');
      expect(find.text('System overview'), findsWidgets);
      final status = StatusColors.light;
      expect(colorOf(t, '92%'), status.bad);
      expect(colorOf(t, '8.0 GiB'), status.ok);
      expect(colorOf(t, '88 °C'), status.warn);
      expect(find.text('CPU3'), findsOneWidget);
      expect(find.textContaining('Critical: over 85%'), findsOneWidget);
    });

    testWidgets('network lists interfaces and flags exposed ports', (t) async {
      await open(t, 'Network');
      expect(find.text('eth0'), findsOneWidget);
      expect(find.text('veth123'), findsNothing);
      await t.tap(find.text('Hide Docker & virtual'));
      await t.pump();
      expect(find.text('veth123'), findsOneWidget);
      expect(find.text('Reachable'), findsOneWidget);
      expect(find.text('Local only'), findsOneWidget);
      expect(find.text('TCP 0.0.0.0:22'), findsOneWidget);
    });

    testWidgets('sensors colour against the chip limits', (t) async {
      await open(t, 'Sensors');
      // A dial for the chip, a bar in the sensor list.
      expect(find.text('Package id 0'), findsWidgets);
      // Each chip has its own section.
      expect(find.text('coretemp'), findsWidgets);
      expect(find.text('nvme'), findsWidgets);
      expect(find.text('All sensors'), findsNothing);
      // The last match is the limit bar's reading; the legend value is plain.
      Color? bar(String text) =>
          t.widget<Text>(find.text(text).last).style?.color;
      expect(bar('88 °C'), StatusColors.light.warn);
      expect(bar('40 °C'), StatusColors.light.ok);
    });

    testWidgets('overview shows memory as parts of a whole', (t) async {
      await open(t, 'System overview');
      expect(find.text('Memory'), findsWidgets);
      expect(find.text('In use'), findsOneWidget);
      expect(find.text('Cache'), findsOneWidget);
      expect(find.text('CPU3'), findsOneWidget);
    });

    testWidgets('fans and battery sit side by side, without line charts', (
      t,
    ) async {
      for (final size in [const Size(1440, 1000), const Size(375, 1400)]) {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          SysdeckApp(
            apiFactory: (_) => FakeDockerApi([container('web')]),
            initialEndpoint: const DockerEndpoint.socket(),
            interval: const Duration(seconds: 30),
            hostSource: FakeHostSource(
              snap(
                batteries: const [
                  BatteryInfo(name: 'BAT0', percent: 85, status: 'Charging'),
                ],
              ),
            ),
            diskScanner: FakeScanner(),
          ),
        );
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 150));
        }
        if (size.width > 1000) {
          await t.tap(find.text('Sensors').first);
        } else {
          await t.tap(find.text('System'));
          for (var i = 0; i < 8; i++) {
            await t.pump(const Duration(milliseconds: 150));
          }
          await t.ensureVisible(find.text('Sensors'));
          await t.pump();
          await t.tap(find.text('Sensors'));
        }
        for (var i = 0; i < 12; i++) {
          await t.pump(const Duration(milliseconds: 150));
        }
        expect(find.text('Fans'), findsOneWidget);
        expect(find.text('Battery'), findsOneWidget);
        expect(find.text('85%'), findsOneWidget);
        if (size.width > 1000) {
          // Same row: the two sections share a top edge.
          expect(
            t.getTopLeft(find.text('Fans')).dy,
            t.getTopLeft(find.text('Battery')).dy,
          );
          // And the same size.
          Size panel(String title) => t.getSize(
            find
                .ancestor(of: find.text(title), matching: find.byType(Panel))
                .first,
          );
          expect(panel('Fans').height, panel('Battery').height);
        }
        expect(find.byType(TimeSeriesChart), findsNothing);
        expect(t.takeException(), isNull);
      }
    });

    testWidgets('sensors draw fans as dials', (t) async {
      await open(t, 'Sensors');
      expect(find.text('rpm'), findsWidgets);
      expect(find.text('2300'), findsOneWidget);
    });

    testWidgets('a restart opens the page that was open', (t) async {
      SharedPreferences.setMockInitialValues({'last_page': 'sensors'});
      t.view.physicalSize = const Size(1440, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          store: EndpointStore(),
          apiFactory: (_) => FakeDockerApi([container('web')]),
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          hostSource: FakeHostSource(snap()),
          diskScanner: FakeScanner(),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      expect(find.text('Temperatures'), findsOneWidget);
    });

    testWidgets('services show failed first', (t) async {
      await open(t, 'Services');
      expect(find.text('broken'), findsOneWidget);
      double y(String n) => t.getTopLeft(find.text(n)).dy;
      expect(y('broken'), lessThan(y('ssh')));
      expect(y('ssh'), lessThan(y('idle')));
    });

    testWidgets('phone switches host pages with chips', (t) async {
      t.view.physicalSize = const Size(375, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          apiFactory: (_) => FakeDockerApi([container('web')]),
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          hostSource: FakeHostSource(snap()),
          diskScanner: FakeScanner(),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      await t.tap(find.text('System'));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      expect(find.text('Overview'), findsOneWidget);
      // The chip row scrolls sideways; bring the chip into view first.
      await t.ensureVisible(find.text('Disks'));
      await t.pump();
      await t.tap(find.text('Disks'));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      await t.scrollUntilVisible(
        find.text('Drives & partitions'),
        300,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Drives & partitions'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('Linux host source (read-only)', () {
    test('reads real metrics', () async {
      final src = LinuxHostSource();
      await src.read();
      final s = await src.read();
      expect(s.cores, greaterThan(0));
      expect(s.perCore.length, s.cores);
      expect(s.memTotal, greaterThan(0));
      expect(s.memUsed, lessThanOrEqualTo(s.memTotal));
      expect(s.disks, isNotEmpty);
      expect(s.nets.any((n) => n.name == 'lo'), isTrue);
      expect(s.info.hostname, isNotEmpty);
      expect(s.processCount, greaterThan(0));
      expect(s.cpuPercent, inInclusiveRange(0, 100));
    }, skip: Platform.isLinux ? false : 'Linux only');

    test(
      'lists listening ports and services when the tools exist',
      () async {
        final src = LinuxHostSource();
        if (File('/usr/bin/ss').existsSync() || File('/bin/ss').existsSync()) {
          final p = await src.ports();
          expect(p.every((x) => x.port > 0), isTrue);
        }
        if (File('/usr/bin/systemctl').existsSync() ||
            File('/bin/systemctl').existsSync()) {
          final u = await src.services();
          expect(u, isNotEmpty);
        }
      },
      skip: Platform.isLinux ? false : 'Linux only',
    );
  });
}
