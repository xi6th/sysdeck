import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/app.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/data/process_source.dart';
import 'package:systems/data/process_source_io.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/models/system_process.dart';
import 'package:systems/state/process_cubit.dart';
import 'package:systems/ui/side_nav.dart';

import 'fakes.dart';

SystemProcess proc(
  int pid,
  String name, {
  double cpu = 0,
  int mem = 1 << 20,
  int uid = 1000,
  String? container,
}) => SystemProcess(
  pid: pid,
  ppid: 1,
  name: name,
  command: '/usr/bin/$name --serve',
  user: uid == 1000 ? 'me' : 'root',
  uid: uid,
  state: 'S',
  threads: 1,
  rssBytes: mem,
  cpu: cpu,
  containerId: container,
);

class FakeProcessSource implements ProcessSource {
  FakeProcessSource(this.procs);
  List<SystemProcess> procs;
  final signals = <(int, bool)>[];
  @override
  bool get supported => true;

  @override
  Future<ProcessSnapshot> read() async => ProcessSnapshot(
    procs,
    const HostStats(
      cpuPercent: 42,
      cores: 8,
      memTotal: 16 << 30,
      memUsed: 4 << 30,
      load1: 1.5,
      load5: 1.2,
      load15: 0.9,
      uptime: Duration(hours: 5),
    ),
    4242,
    1000,
  );

  @override
  Future<void> signal(int pid, {bool force = false}) async =>
      signals.add((pid, force));
}

void main() {
  test('programs are grouped, with their processes added up', () async {
    final src = FakeProcessSource([
      proc(10, 'chrome', cpu: 1.5, mem: 400 << 20),
      proc(11, 'chrome', cpu: 2.5, mem: 300 << 20),
      proc(12, 'chrome', mem: 200 << 20),
      proc(20, 'dart', cpu: 6, mem: 500 << 20),
      proc(30, 'sshd', mem: 1 << 20, uid: 0),
    ]);
    final c = ProcessCubit(src);
    await c.refresh();
    final g = c.groups('');
    expect(g.map((x) => x.name), ['dart', 'chrome', 'sshd']);
    final chrome = g.firstWhere((x) => x.name == 'chrome');
    expect(chrome.count, 3);
    expect(chrome.cpu, closeTo(4.0, 0.001));
    expect(chrome.rssBytes, 900 << 20);
    expect(chrome.executable, '/usr/bin/chrome');
    // Sorting by memory puts the biggest group first.
    c.setSort(ProcessSort.memory);
    expect(c.groups('').first.name, 'chrome');
    // Search narrows the members, and stop-all only touches the user's own.
    expect(c.groups('chrome').single.count, 3);
    final sent = await c.stopAll(
      c.groups('').expand((x) => x.members).toList(),
    );
    expect(sent, 4);
    expect(src.signals.map((e) => e.$1), isNot(contains(30)));
    c.close();
  });

  late FakeProcessSource source;
  setUp(() {
    source = FakeProcessSource([
      proc(10, 'postgres', cpu: 3, mem: 900 << 20, uid: 999),
      proc(20, 'firefox', cpu: 55, mem: 2 << 30),
      proc(30, 'sshd', cpu: 0.1, uid: 0),
      proc(4242, 'systems', cpu: 1),
      proc(50, 'nginx', cpu: 7, container: 'b' * 64),
    ]);
  });

  group('ProcessCubit', () {
    test('sorts, filters and searches', () async {
      final c = ProcessCubit(source);
      await c.refresh();
      expect(c.view('').first.name, 'firefox');
      c.setSort(ProcessSort.memory);
      expect(c.view('').first.name, 'firefox');
      c.setSort(ProcessSort.pid);
      expect(c.view('').map((p) => p.pid), [10, 20, 30, 50, 4242]);
      c.setSort(ProcessSort.name);
      expect(c.view('').first.name, 'firefox');
      c.setMineOnly(true);
      expect(c.view('').map((p) => p.name), isNot(contains('sshd')));
      c.setMineOnly(false);
      c.setContainersOnly(true);
      expect(c.view('').map((p) => p.name), ['nginx']);
      c.setContainersOnly(false);
      expect(c.view('SSH').map((p) => p.name), ['sshd']);
      expect(c.view('20').map((p) => p.name), ['firefox']);
    });

    test(
      'only your own processes can be stopped, never itself or init',
      () async {
        final c = ProcessCubit(source);
        await c.refresh();
        expect(c.canStop(proc(20, 'firefox')), isTrue);
        expect(c.canStop(proc(30, 'sshd', uid: 0)), isFalse);
        expect(c.canStop(proc(4242, 'systems')), isFalse);
        expect(c.canStop(proc(1, 'init')), isFalse);
        await expectLater(
          c.stop(proc(30, 'sshd', uid: 0)),
          throwsA(isA<DockerException>()),
        );
        expect(source.signals, isEmpty);
        await c.stop(proc(20, 'firefox'), force: true);
        expect(source.signals, [(20, true)]);
      },
    );
  });

  group('page', () {
    Future<void> pump(WidgetTester t, Size size) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          apiFactory: (_) => FakeDockerApi([container('web')]),
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          processSource: source,
        ),
      );
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
    }

    testWidgets('lists host processes and stops one after asking', (t) async {
      await pump(t, const Size(1440, 1400));
      await t.tap(
        find.text('This computer'.toUpperCase()).evaluate().isEmpty
            ? find.text('Processes')
            : find.text('Processes'),
      );
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      expect(find.text('System processes'), findsWidgets);
      expect(find.text('firefox'), findsOneWidget);
      expect(find.text('42%'), findsOneWidget);
      // Container processes carry their container's id label.
      expect(find.text('container'), findsOneWidget);

      await t.tap(find.byTooltip('Actions for firefox'));
      await t.pumpAndSettle();
      await t.tap(find.text('Stop (SIGTERM)'));
      await t.pumpAndSettle();
      expect(find.text('Stop firefox?'), findsOneWidget);
      expect(source.signals, isEmpty);
      await t.tap(find.text('Stop process'));
      await t.pump(const Duration(milliseconds: 500));
      expect(source.signals, [(20, false)]);
      await t.pumpAndSettle(const Duration(seconds: 1));
    });

    testWidgets("other users' processes cannot be stopped", (t) async {
      await pump(t, const Size(1440, 1400));
      await t.tap(find.text('Processes'));
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      await t.tap(find.byTooltip('Actions for sshd'));
      await t.pumpAndSettle();
      final item = t.widget<PopupMenuItem<String>>(
        find.widgetWithText(PopupMenuItem<String>, 'Stop (SIGTERM)'),
      );
      expect(item.enabled, isFalse);
    });

    testWidgets('sidebar sections fold away and open again', (t) async {
      await pump(t, const Size(1440, 1400));
      Finder inNav(String text) =>
          find.descendant(of: find.byType(SideNav), matching: find.text(text));
      expect(inNav('Running'), findsOneWidget);
      expect(inNav('Images'), findsOneWidget);
      await t.tap(find.text('CONTAINERS'));
      await t.pumpAndSettle();
      // Folding Containers hides everything under it, images included.
      expect(inNav('Running'), findsNothing);
      expect(inNav('Images'), findsNothing);
      await t.tap(find.text('THIS COMPUTER'));
      await t.pumpAndSettle();
      expect(inNav('Processes'), findsNothing);
      await t.tap(find.text('CONTAINERS'));
      await t.pumpAndSettle();
      expect(inNav('Running'), findsOneWidget);
      expect(inNav('Images'), findsOneWidget);
      // The page you are on survives a fold: the nav item is only hidden.
      await t.tap(find.text('THIS COMPUTER'));
      await t.pumpAndSettle();
      await t.tap(inNav('Processes'));
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      expect(find.text('System processes'), findsWidgets);
    });

    testWidgets('fits a phone', (t) async {
      await pump(t, const Size(375, 800));
      await t.tap(find.text('System'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Processes'));
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      await t.scrollUntilVisible(
        find.text('firefox'),
        300,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('firefox'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('Linux source (reads /proc, read-only)', () {
    test(
      'sees this process and a child we start, and can stop it',
      () async {
        final src = LinuxProcessSource();
        final first = await src.read();
        expect(first.processes.any((p) => p.pid == pid), isTrue);
        expect(first.stats.memTotal, greaterThan(0));
        final child = await Process.start('sleep', ['300']);
        addTearDown(() => child.kill(ProcessSignal.sigkill));
        final second = await src.read();
        final seen = second.processes.firstWhere((p) => p.pid == child.pid);
        expect(seen.name, 'sleep');
        expect(seen.command, 'sleep 300');
        expect(seen.uid, second.selfUid);
        await src.signal(child.pid);
        expect(
          await child.exitCode.timeout(const Duration(seconds: 5)),
          isNonZero,
        );
      },
      skip: Platform.isLinux ? false : 'Linux only',
    );
  });
}
