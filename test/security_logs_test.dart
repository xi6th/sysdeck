import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/app.dart';
import 'package:systems/data/log_analyzer.dart';
import 'package:systems/data/log_source.dart';
import 'package:systems/data/log_source_io.dart';
import 'package:systems/data/security_source.dart';
import 'package:systems/data/security_source_io.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/models/log_entry.dart';
import 'package:systems/models/security.dart';

import 'fakes.dart';
import 'host_test.dart' show FakeHostSource, snap;

String line(DateTime t, int pri, String ident, String msg, {String? unit}) =>
    jsonEncode({
      '__REALTIME_TIMESTAMP': '${t.microsecondsSinceEpoch}',
      'PRIORITY': '$pri',
      'SYSLOG_IDENTIFIER': ident,
      'MESSAGE': msg,
      '_SYSTEMD_UNIT': ?unit,
      '_PID': '42',
      '__CURSOR': 'c-${t.microsecondsSinceEpoch}',
    });

final now = DateTime(2026, 12, 13, 12);

String journal() => [
  line(
    now.subtract(const Duration(minutes: 5)),
    6,
    'sudo',
    'alex : TTY=pts/0 ; PWD=/home ; USER=root ; COMMAND=/usr/bin/apt update',
  ),
  line(
    now.subtract(const Duration(minutes: 9)),
    5,
    'sudo',
    'pam_unix(sudo:auth): authentication failure; user=alex',
  ),
  for (var i = 0; i < 4; i++)
    line(
      now.subtract(Duration(minutes: 20 + i)),
      4,
      'sshd',
      'Failed password for invalid user admin from 10.0.0.$i port 5${i}22 ssh2',
    ),
  for (var i = 0; i < 3; i++)
    line(
      now.subtract(Duration(minutes: 30 + i)),
      3,
      'kernel',
      'nvme0n1: I/O error, dev nvme0n1, sector 12$i',
    ),
  line(
    now.subtract(const Duration(hours: 2)),
    6,
    'systemd',
    'Failed to start foo.service - Foo.',
    unit: 'foo.service',
  ),
  line(
    now.subtract(const Duration(hours: 3)),
    6,
    'kernel',
    'usb 1-2: new high-speed USB device number 7',
  ),
  line(now.subtract(const Duration(hours: 3)), 6, 'chatty', 'tick'),
  'not json at all',
].join('\n');

class FakeLogs implements LogSource {
  FakeLogs({this.limited = false});
  final bool limited;
  final reads = <Duration>[];
  final fresh = <LogEntry>[];
  @override
  Future<LogDelta?> readNew(String cursor) async {
    final out = List<LogEntry>.of(fresh);
    fresh.clear();
    return LogDelta(out, 'c2');
  }

  @override
  bool get supported => true;
  @override
  Future<LogAnalysis> read({required Duration range, int limit = 30000}) async {
    reads.add(range);
    return analyzeRaw(
      journal(),
      from: now.subtract(range),
      to: now,
      truncated: false,
      limited: limited,
    );
  }
}

class FakeSecurity implements SecuritySource {
  @override
  bool get supported => true;
  @override
  Future<SecurityReport> read() async => SecurityReport(
    checks: const [
      SecurityCheck(
        id: 'a',
        group: 'Network',
        title: 'Firewall',
        state: CheckState.pass,
        detail: 'Running: ufw.',
      ),
      SecurityCheck(
        id: 'b',
        group: 'Updates',
        title: 'Software updates',
        state: CheckState.fail,
        detail: '3 updates waiting, 2 of them security fixes.',
        advice: 'Security updates close known holes.',
        command: 'sudo apt update && sudo apt upgrade',
      ),
      SecurityCheck(
        id: 'c',
        group: 'Access',
        title: 'Docker group',
        state: CheckState.warn,
        detail: 'alex is in the docker group (that includes you).',
      ),
    ],
    logins: const [
      LoginRecord(
        user: 'alex',
        terminal: 'tty1',
        from: '',
        when: 'Sat Dec 12 22:40',
        status: 'still logged in',
        active: true,
      ),
    ],
    sessions: const [
      ActiveSession(
        id: '2',
        user: 'alex',
        seat: 'seat0',
        tty: 'tty1',
        type: 'wayland',
        remote: false,
        remoteHost: '',
        since: 'Sat 2026-12-12 22:40',
      ),
    ],
    failedLogins: const [],
    failedLoginsNote: 'Failed logins are kept in /var/log/btmp.',
    checkedAt: now,
  );
}

void main() {
  group('log analysis', () {
    final entries = parseJournal(journal());
    final a = analyze(
      entries,
      from: now.subtract(const Duration(hours: 24)),
      to: now,
    );

    test('parses journal JSON, newest first, skipping junk', () {
      expect(entries, hasLength(12));
      expect(entries.first.source, 'sudo');
      expect(entries.first.time.isAfter(entries.last.time), isTrue);
    });

    test('counts by priority and groups the sources', () {
      expect(a.errors, 3);
      expect(a.warnings, 4);
      expect(a.sources.first.name, 'sshd');
      expect(a.buckets, hasLength(48));
      expect(a.buckets.fold<int>(0, (n, b) => n + b.total), 12);
    });

    test('finds security-relevant events by kind', () {
      expect(a.categories[LogCategory.authFailure]!.count, 5);
      // A refused sudo is a failed login, not an admin command.
      expect(a.categories[LogCategory.sudo]!.count, 1);
      expect(a.categories[LogCategory.hardware]!.count, 3);
      expect(a.categories[LogCategory.serviceFailure]!.count, 1);
      expect(a.categories[LogCategory.usb]!.count, 1);
      expect(a.categories.containsKey(LogCategory.crash), isFalse);
    });

    test('groups repeats whatever the numbers and addresses', () {
      final top = a.recurring.first;
      expect(top.count, 4);
      expect(top.source, 'sshd');
      expect(blur('port 5122 from 10.0.0.3'), blur('port 8 from 9.9.9.9'));
      expect(
        a.recurring.any((r) => r.source == 'kernel' && r.count == 3),
        isTrue,
      );
    });
  });

  group('sources', () {
    test(
      'LinuxLogSource asks journalctl read-only and flags limited access',
      () async {
        final calls = <List<String>>[];
        final src = LinuxLogSource(
          run: (exe, args) async {
            calls.add([exe, ...args]);
            if (exe == 'id' && args.first == '-Gn') {
              return ProcessResult(0, 0, 'alex sudo docker', '');
            }
            if (exe == 'id') return ProcessResult(0, 0, '1000', '');
            if (exe == 'getent') {
              return ProcessResult(0, 0, 'systemd-journal:x:999:', '');
            }
            return ProcessResult(0, 0, journal(), '');
          },
        );
        final a = await src.read(range: const Duration(hours: 24));
        expect(a.limited, isTrue);
        expect(a.entries, hasLength(12));
        final j = calls.firstWhere((c) => c.first == 'journalctl');
        expect(j, containsAll(['--no-pager', '-o', 'json', '-r']));
        expect(
          calls.every((c) => ['id', 'getent', 'journalctl'].contains(c.first)),
          isTrue,
        );
      },
    );

    test(
      'uses sg when the account is in the group but the session is old',
      () async {
        final calls = <List<String>>[];
        final src = LinuxLogSource(
          run: (exe, args) async {
            calls.add([exe, ...args]);
            if (exe == 'id' && args.first == '-Gn') {
              return ProcessResult(0, 0, 'alex sudo docker', '');
            }
            if (exe == 'id' && args.first == '-un') {
              return ProcessResult(0, 0, 'alex', '');
            }
            if (exe == 'id') return ProcessResult(0, 0, '1000', '');
            if (exe == 'getent') {
              return ProcessResult(
                0,
                0,
                'systemd-journal:x:999:alex,bob\n',
                '',
              );
            }
            return ProcessResult(0, 0, journal(), '');
          },
        );
        final a = await src.read(range: const Duration(hours: 1));
        expect(a.limited, isFalse);
        final sg = calls.firstWhere((c) => c.first == 'sg');
        expect(sg[1], 'systemd-journal');
        expect(sg[3], startsWith("journalctl '--no-pager'"));
        // A cursor holds `;`, so it must stay quoted.
        final d = await src.readNew('s=ab12;i=3f;b=00');
        expect(d, isNotNull);
        final after = calls.lastWhere((c) => c.first == 'sg');
        expect(after[3], contains("'--after-cursor=s=ab12;i=3f;b=00'"));
        // A cursor with anything odd in it is refused outright.
        expect(await src.readNew("x'; rm -rf ~; '"), isNull);
      },
    );

    test('new entries are appended without re-reading the journal', () {
      final entries = parseJournal(journal());
      final a = analyze(
        entries,
        from: now.subtract(const Duration(hours: 24)),
        to: now,
        cursor: 'c1',
      );
      final fresh = [
        LogEntry(
          time: now.add(const Duration(seconds: 3)),
          priority: 3,
          source: 'sshd',
          message:
              'Failed password for invalid user admin from 10.9.9.9 port 5922 ssh2',
        ),
        LogEntry(
          time: now.add(const Duration(seconds: 2)),
          priority: 4,
          source: 'sshd',
          message:
              'Failed password for invalid user admin from 10.8.8.8 port 5822 ssh2',
        ),
      ];
      final b = appendEntries(
        a,
        fresh,
        to: now.add(const Duration(seconds: 4)),
        range: const Duration(hours: 24),
        cursor: 'c2',
      );
      expect(b.entries.length, a.entries.length + 2);
      expect(b.entries.first.time, fresh.first.time);
      expect(b.errors, a.errors + 1);
      expect(
        b.categories[LogCategory.authFailure]!.count,
        a.categories[LogCategory.authFailure]!.count + 2,
      );
      expect(b.categories[LogCategory.authFailure]!.latest.first, fresh.first);
      expect(b.recurring.first.count, 6);
      expect(b.cursor, 'c2');
      expect(b.buckets.fold<int>(0, (n, x) => n + x.total), 14);
    });

    test('parses `last` whatever the column layout', () {
      final r = parseLast('''
alex    tty1                          Sat Dec 12 22:40   still logged in
bob      pts/0        203.0.113.9      Fri Dec 11 09:15 - 09:50  (00:35)
reboot   system boot  6.12.118+deb13   Sat Dec 12 22:40   still running

wtmpdb begins Sat Dec 12 22:40:37 2026
''');
      expect(r, hasLength(2));
      expect(r[0].active, isTrue);
      expect(r[0].remote, isFalse);
      expect(r[1].user, 'bob');
      expect(r[1].remote, isTrue);
      expect(r[1].from, '203.0.113.9');
      expect(r[1].status, contains('00:35'));
    });

    test(
      'security checks read a throwaway tree, never the real system',
      () async {
        final root = Directory.systemTemp.createTempSync(
          'zz-docker-monitor-sec-',
        );
        addTearDown(() => root.deleteSync(recursive: true));
        void put(String rel, String text) {
          final f = File('${root.path}/$rel')..createSync(recursive: true);
          f.writeAsStringSync(text);
        }

        put(
          'etc/passwd',
          'root:x:0:0::/root:/bin/bash\nmallory:x:0:0::/:/bin/sh\n',
        );
        put('etc/group', 'docker:x:999:alex,bob\nsudo:x:27:alex\n');
        put('proc/sys/kernel/randomize_va_space', '0\n');
        put('proc/sys/kernel/kptr_restrict', '1\n');
        put('sys/module/apparmor/parameters/enabled', 'Y\n');
        put('home/.ssh/id_ed25519', 'KEY');
        Process.runSync('chmod', ['644', '${root.path}/home/.ssh/id_ed25519']);
        final ran = <String>[];
        final src = LinuxSecuritySource(
          root: root.path,
          home: '${root.path}/home',
          run: (exe, args) async {
            ran.add(exe);
            return ProcessResult(0, 1, '', 'not here');
          },
        );
        final r = await src.read();
        SecurityCheck check(String id) =>
            r.checks.firstWhere((c) => c.id == id);
        expect(check('uid0').state, CheckState.fail);
        expect(check('uid0').detail, contains('mallory'));
        expect(check('aslr').state, CheckState.warn);
        expect(check('kptr').state, CheckState.pass);
        expect(check('mac').state, CheckState.pass);
        expect(check('dockergroup').state, CheckState.warn);
        expect(check('sshkeys').state, CheckState.fail);
        expect(check('sshkeys').command, startsWith('chmod 600'));
        expect(check('firewall').state, CheckState.warn);
        expect(r.failedLoginsNote, contains('btmp'));
        // Only read-only programs were run.
        const readOnly = {
          'systemctl',
          'mokutil',
          'lsblk',
          'apt',
          'last',
          'lastb',
          'loginctl',
        };
        expect(ran.toSet().difference(readOnly), isEmpty);
      },
    );

    test('the real machine can be read without errors', () async {
      final s = await SecuritySource().read();
      expect(s.checks, isNotEmpty);
      final l = await LogSource().read(range: const Duration(hours: 1));
      expect(l.buckets, hasLength(48));
    }, skip: !Platform.isLinux);
  });

  group('pages', () {
    late FakeLogs logs;
    setUp(() => logs = FakeLogs());

    Future<void> open(
      WidgetTester t,
      String page, {
      Size size = const Size(1440, 2400),
      bool limited = false,
    }) async {
      logs = FakeLogs(limited: limited);
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          apiFactory: (_) => FakeDockerApi([container('web')]),
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          hostSource: FakeHostSource(snap()),
          logSource: logs,
          securitySource: FakeSecurity(),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      if (size.width < 600) {
        await t.tap(find.text('System'));
        await t.pump(const Duration(milliseconds: 300));
        await t.ensureVisible(find.text(page));
        await t.pump();
        await t.tap(find.text(page));
      } else {
        await t.tap(find.text(page).first);
      }
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
    }

    testWidgets('Logs summarises, lists events and filters by tapping', (
      t,
    ) async {
      await open(t, 'Logs');
      expect(logs.reads.single, const Duration(hours: 24));
      expect(find.text('Events that matter'), findsOneWidget);
      expect(find.text('Failed logins'), findsOneWidget);
      expect(find.text('Disk & hardware errors'), findsOneWidget);
      expect(find.text('Problems that keep coming back'), findsOneWidget);
      expect(find.textContaining('Only your own messages'), findsNothing);

      final before = find.textContaining('tick', findRichText: true);
      expect(before, findsWidgets);
      await t.tap(find.text('Disk & hardware errors'));
      await t.pump(const Duration(milliseconds: 400));
      // Only the three disk errors remain in the list, with a chip to undo.
      expect(find.textContaining('tick'), findsNothing);
      expect(find.textContaining('I/O error'), findsWidgets);
      expect(find.text('3 match'), findsOneWidget);
      await t.tap(find.text('Clear filters'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('tick'), findsWidgets);

      // The time window re-reads.
      await t.tap(find.text('6h'));
      await t.pump(const Duration(milliseconds: 300));
      expect(logs.reads.last, const Duration(hours: 6));
    });

    testWidgets('Logs follows the journal live, and can be paused', (t) async {
      await open(t, 'Logs');
      expect(find.byType(FilterChip), findsOneWidget);
      expect(find.textContaining('Live'), findsWidgets);
      expect(find.textContaining('NEW-LIVE-LINE'), findsNothing);
      logs.fresh.add(
        LogEntry(
          time: DateTime.now(),
          priority: 6,
          source: 'tailer',
          message: 'NEW-LIVE-LINE appeared',
        ),
      );
      await t.pump(const Duration(seconds: 4));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('NEW-LIVE-LINE'), findsOneWidget);
      expect(find.textContaining('+1'), findsOneWidget);
      // Paused: nothing more arrives.
      await t.tap(find.byType(FilterChip));
      await t.pump();
      expect(find.text('Paused'), findsOneWidget);
      logs.fresh.add(
        LogEntry(
          time: DateTime.now(),
          priority: 6,
          source: 'tailer',
          message: 'LATE-LINE',
        ),
      );
      await t.pump(const Duration(seconds: 7));
      expect(find.textContaining('LATE-LINE'), findsNothing);
    });

    testWidgets('Logs explains limited access and how to get more', (t) async {
      await open(t, 'Logs', limited: true);
      expect(find.text('Only your own messages are visible'), findsOneWidget);
      expect(find.textContaining('systemd-journal'), findsWidgets);
    });

    testWidgets('Security lists the worst first, with a command to copy', (
      t,
    ) async {
      await open(t, 'Security');
      expect(find.text('Checks passing'), findsOneWidget);
      expect(find.text('1 of 4'), findsOneWidget);
      final fix = t.getTopLeft(find.text('Software updates')).dy;
      final warn = t.getTopLeft(find.text('Docker group')).dy;
      final ok = t.getTopLeft(find.text('Firewall')).dy;
      expect(fix, lessThanOrEqualTo(warn));
      expect(warn, lessThanOrEqualTo(ok));
      expect(find.text('sudo apt update && sudo apt upgrade'), findsOneWidget);
      expect(find.byTooltip('Copy command'), findsWidgets);
      // Failed logins explain why they are blank.
      expect(find.textContaining('btmp'), findsOneWidget);
      // The journal activity is there, linking to the logs.
      expect(find.text('Open logs'), findsOneWidget);
      await t.tap(find.text('Open logs'));
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('Events that matter'), findsOneWidget);
    });

    testWidgets('both pages fit a phone', (t) async {
      await open(t, 'Security', size: const Size(375, 2400));
      expect(find.text('Checks'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.text('Logs'));
      await t.pump();
      await t.tap(find.text('Logs'));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      expect(find.byTooltip('Read the logs again'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });
}
