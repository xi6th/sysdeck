import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/app.dart';
import 'package:systems/data/disk_scanner_io.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/data/lsblk_parser.dart';
import 'package:systems/data/os_detect.dart';
import 'package:systems/models/disk_scan.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/ui/theme.dart';

import 'disk_fakes.dart';
import 'fakes.dart';
import 'host_test.dart' show FakeHostSource, snap;

void main() {
  osDetectionTests();
  group('lsblk', () {
    test('every partition is listed, mounted or not', () {
      final d = parseLsblk(lsblk);
      expect(d.map((x) => x.name), ['nvme0n1', 'sdb', 'loop0']);
      final nvme = d.first;
      expect(nvme.model, 'WD_BLACK SN850X');
      expect(nvme.partitions.map((p) => p.name), [
        'nvme0n1p1',
        'nvme0n1p2',
        'nvme0n1p3',
        'nvme0n1p4',
      ]);
      final win = nvme.partitions[0];
      expect(win.title, 'Windows');
      expect(win.mounted, isFalse);
      expect(win.hasFilesystem, isTrue);
      final root = nvme.partitions[1];
      expect(root.mountpoint, '/');
      expect(root.isSystemMount, isTrue);
      expect(root.usedFraction, closeTo(0.95, 0.001));
      expect(nvme.partitions[2].isSwap, isTrue);
      expect(nvme.partitions[2].hasFilesystem, isFalse);
      expect(nvme.partitions[3].encrypted, isTrue);
      expect(d[1].removable, isTrue);
      expect(d[1].model, 'SanDisk Cruzer');
      expect(d[2].isLoop, isTrue);
    });

    test('garbage input gives an empty list, not a crash', () {
      expect(parseLsblk('{}'), isEmpty);
      expect(parseLsblk('{"blockdevices":[1,"x"]}'), isEmpty);
    });

    test(
      'the real lsblk on this machine parses (read-only)',
      () async {
        final s = LinuxDiskScanner();
        final d = await s.blockDevices();
        expect(d, isNotEmpty);
        expect(d.every((x) => x.path.startsWith('/dev/')), isTrue);
      },
      skip: Platform.isLinux ? false : 'Linux only',
    );
  });

  group('mount and unmount (no real device is touched)', () {
    ProcessResult ok(String out) => ProcessResult(0, 0, out, '');

    test('mount runs udisksctl and returns the mount point', () async {
      final calls = <List<String>>[];
      final s = LinuxDiskScanner(
        run: (e, a) async {
          calls.add([e, ...a]);
          return ok('Mounted /dev/sdb1 at /media/me/USB STICK.');
        },
      );
      expect(await s.mount('/dev/sdb1'), '/media/me/USB STICK');
      expect(calls.single, ['udisksctl', 'mount', '-b', '/dev/sdb1']);
    });

    test('unmount runs udisksctl unmount', () async {
      final calls = <List<String>>[];
      final s = LinuxDiskScanner(
        run: (e, a) async {
          calls.add([e, ...a]);
          return ok('Unmounted /dev/sdb1.');
        },
      );
      await s.unmount('/dev/sdb1');
      expect(calls.single, ['udisksctl', 'unmount', '-b', '/dev/sdb1']);
    });

    test('only real /dev paths are accepted', () async {
      var ran = false;
      final s = LinuxDiskScanner(
        run: (e, a) async {
          ran = true;
          return ok('');
        },
      );
      for (final bad in [
        'sdb1',
        '/etc/passwd',
        '/dev/../etc/shadow',
        '--help',
        '/dev/sd b',
      ]) {
        await expectLater(s.mount(bad), throwsA(isA<DockerException>()));
      }
      expect(ran, isFalse);
    });

    test('a refusal surfaces its reason', () async {
      final s = LinuxDiskScanner(
        run: (e, a) async =>
            ProcessResult(0, 1, '', 'Not authorized to perform operation'),
      );
      await expectLater(
        s.mount('/dev/sdb1'),
        throwsA(
          isA<DockerException>().having(
            (e) => e.message,
            'message',
            contains('Not authorized'),
          ),
        ),
      );
    });

    test('a missing udisksctl says how to install it', () async {
      final s = LinuxDiskScanner(
        run: (e, a) async => throw const ProcessException('udisksctl', []),
      );
      await expectLater(
        s.mount('/dev/sdb1'),
        throwsA(
          isA<DockerException>().having(
            (e) => e.hint,
            'hint',
            contains('udisks2'),
          ),
        ),
      );
    });
  });

  group('LinuxDiskScanner on a throwaway folder', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('zz-docker-monitor-disk-');
      Directory('${dir.path}/big').createSync();
      File(
        '${dir.path}/big/blob.bin',
      ).writeAsBytesSync(List.filled(3 << 20, 1));
      Directory('${dir.path}/small').createSync();
      File('${dir.path}/small/a.txt').writeAsStringSync('hello');
      File('${dir.path}/loose.bin').writeAsBytesSync(List.filled(2 << 20, 2));
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test(
      'du lists folders and files biggest first',
      () async {
        final s = LinuxDiskScanner();
        final last = await s.scan(dir.path).last;
        expect(last.done, isTrue);
        final names = last.entries.map((e) => e.name).toList();
        expect(names.first, 'big');
        expect(names, containsAll(['big', 'loose.bin', 'small']));
        expect(last.entries.firstWhere((e) => e.name == 'big').isDir, isTrue);
        expect(
          last.entries.firstWhere((e) => e.name == 'loose.bin').isDir,
          isFalse,
        );
        expect(last.total, greaterThan(5 << 20));
      },
      skip: Platform.isLinux ? false : 'Linux only',
    );

    test(
      'a deep tree adds up to what du reports, folders show at once',
      () async {
        // Deeper than the split, so the parallel part is exercised.
        for (var i = 0; i < 4; i++) {
          final d = Directory('${dir.path}/big/l1/l2-$i/l3')
            ..createSync(recursive: true);
          File('${d.path}/f.bin').writeAsBytesSync(List.filled(1 << 20, i));
          File(
            '${dir.path}/big/l1/l2-$i/top.bin',
          ).writeAsBytesSync(List.filled(1 << 19, i));
        }
        final updates = await LinuxDiskScanner().scan(dir.path).toList();
        // The first update already names the folders, still being measured.
        expect(updates.first.done, isFalse);
        expect(updates.first.entries.map((e) => e.name), contains('big'));
        final last = updates.last;
        expect(last.done, isTrue);
        expect(last.entries.any((e) => e.pending), isFalse);
        final du = await Process.run('du', ['-sx', '-B1', dir.path]);
        final expected = int.parse('${du.stdout}'.split('\t').first);
        // du also counts the folders' own blocks; allow for those.
        expect((last.total - expected).abs(), lessThan(256 << 10));
        final big = last.entries.firstWhere((e) => e.name == 'big');
        expect(big.bytes, greaterThan(7 << 20));
      },
      skip: Platform.isLinux ? false : 'Linux only',
    );

    test(
      'cancelling stops the scan quickly',
      () async {
        final done = Completer<void>();
        final sub = LinuxDiskScanner().scan(dir.path).listen((_) {});
        await Future<void>.delayed(const Duration(milliseconds: 20));
        unawaited(sub.cancel().then((_) => done.complete()));
        await done.future.timeout(const Duration(seconds: 3));
      },
      skip: Platform.isLinux ? false : 'Linux only',
    );

    test(
      'biggest files finds the large ones anywhere below',
      () async {
        final s = LinuxDiskScanner();
        final last = await s.biggestFiles(dir.path, minBytes: 1 << 20).last;
        expect(last.entries.map((e) => e.name), ['blob.bin', 'loose.bin']);
        expect(last.entries.first.parent, '${dir.path}/big');
      },
      skip: Platform.isLinux ? false : 'Linux only',
    );

    test('a missing or relative path is an error, not a crash', () async {
      final s = LinuxDiskScanner();
      await expectLater(s.scan('/nope/zz-missing'), emitsError(anything));
      await expectLater(s.scan('relative'), emitsError(anything));
    });

    test('Nautilus: folders open, files are selected', () async {
      final calls = <(String, List<String>)>[];
      final s = LinuxDiskScanner(launch: (e, a) async => calls.add((e, a)));
      expect(await s.reveal('${dir.path}/big'), isTrue);
      expect(await s.reveal('${dir.path}/big/blob.bin'), isTrue);
      expect(calls[0].$1, 'nautilus');
      expect(calls[0].$2, ['${dir.path}/big']);
      expect(calls[1].$1, 'nautilus');
      expect(calls[1].$2, ['--select', '${dir.path}/big/blob.bin']);
    });

    test('without Nautilus it falls back to the default opener', () async {
      final calls = <String>[];
      final s = LinuxDiskScanner(
        launch: (e, a) async {
          calls.add('$e ${a.join(' ')}');
          if (e == 'nautilus') throw const ProcessException('nautilus', []);
        },
      );
      expect(await s.reveal('${dir.path}/big/blob.bin'), isTrue);
      expect(calls.last, 'xdg-open ${dir.path}/big');
    });

    test('paths that do not exist or are not absolute are refused', () async {
      final calls = <String>[];
      final s = LinuxDiskScanner(launch: (e, a) async => calls.add(e));
      expect(await s.reveal('${dir.path}/gone'), isFalse);
      expect(await s.reveal('-rf'), isFalse);
      expect(calls, isEmpty);
    });
  });

  group('page', () {
    late FakeScanner scanner;
    setUp(() => scanner = FakeScanner());

    Future<void> open(
      WidgetTester t, {
      Size size = const Size(1440, 1800),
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
          diskScanner: scanner,
        ),
      );
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      if (size.width < 600) {
        await t.tap(find.text('System'));
        await t.pump(const Duration(milliseconds: 300));
        await t.ensureVisible(find.text('Disks'));
        await t.pump();
        await t.tap(find.text('Disks'));
      } else {
        await t.tap(find.text('Disks').first);
      }
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
    }

    testWidgets('scans the whole system partition, colours by share', (
      t,
    ) async {
      await open(t);
      expect(scanner.scanned.first, '/');
      expect(find.text('videos'), findsOneWidget);
      final status = StatusColors.light;
      Color? color(String text) => t.widget<Text>(find.text(text)).style?.color;
      expect(color('80.0 GiB'), status.bad);
      expect(color('15.0 GiB'), status.ok);
      expect(find.textContaining('2 items could not be read'), findsOneWidget);

      // A file opens in Files; a folder opens in the tree instead.
      await t.tap(find.text('notes.txt'));
      await t.pump();
      expect(scanner.revealed, ['//notes.txt']);
    });

    testWidgets('a folder opens as a tree with sizes, and closes again', (
      t,
    ) async {
      await open(t);
      expect(find.text('videos'), findsOneWidget);
      await t.tap(find.text('videos'));
      await t.pump(const Duration(milliseconds: 300));
      // Its contents appear nested under it, measured against it.
      expect(scanner.scanned.last, '//videos');
      expect(find.text('videos'), findsNWidgets(2));
      expect(find.text('80.0 GiB'), findsNWidgets(2));
      expect(find.bySemanticsLabel(RegExp('^Collapse ')), findsOneWidget);
      // Nested folders open in turn.
      await t.tap(find.text('cache').first);
      await t.pump(const Duration(milliseconds: 300));
      expect(scanner.scanned.last, '//videos/cache');
      expect(find.bySemanticsLabel(RegExp('^Collapse ')), findsNWidgets(2));
      // Closing the top folder hides everything under it.
      await t.tap(find.text('videos').first);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('videos'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Collapse ')), findsNothing);
    });

    testWidgets('scan inside drills into a folder', (t) async {
      await open(t);
      await t.tap(find.byTooltip('Scan inside videos'));
      await t.pump(const Duration(milliseconds: 300));
      expect(scanner.scanned.last, '//videos');
      expect(find.byTooltip('Scan inside notes.txt'), findsNothing);
      await t.tap(find.byTooltip('Up one folder'));
      await t.pump(const Duration(milliseconds: 300));
      expect(scanner.scanned.last, '/');
      // No shortcut chips: partitions are the way in.
      expect(find.text('Home'), findsNothing);
      expect(find.textContaining('Whole disk'), findsNothing);
    });

    /// The page is a lazy list: scroll a row into existence first.
    Future<void> scrollTo(WidgetTester t, Finder f) => t.scrollUntilVisible(
      f,
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );

    testWidgets('the Disks page shows totals and live activity', (t) async {
      await open(t);
      expect(find.text('Disks'), findsWidgets);
      expect(find.text('Fullest filesystem'), findsOneWidget);
      expect(find.text('Used'), findsOneWidget);
      expect(find.text('Read'), findsOneWidget);
      expect(find.text('Write'), findsOneWidget);
      await scrollTo(t, find.text('Disk activity'));
      expect(find.text('nvme0n1'), findsWidgets);
    });

    testWidgets('lists every partition, including unmounted ones', (t) async {
      await open(t);
      expect(find.text('Drives & partitions'), findsOneWidget);
      expect(find.text('Windows'), findsOneWidget);
      expect(find.text('Not mounted'), findsWidgets);
      expect(find.text('USBSTICK'), findsOneWidget);
      expect(find.text('Removable'), findsOneWidget);
      // Loop devices stay hidden until asked for.
      expect(find.textContaining('loop0'), findsNothing);
      await t.tap(find.text('Show 1 snap/loop'));
      await t.pump();
      expect(find.textContaining('/dev/loop0'), findsWidgets);
      // Fullness is colour-coded.
      expect(
        t.widget<Text>(find.text('95% full').first).style?.color,
        StatusColors.light.bad,
      );
    });

    testWidgets('a mounted partition is analysed on tap', (t) async {
      await open(t);
      await t.tap(find.textContaining('Mounted at /').first);
      await t.pump(const Duration(milliseconds: 300));
      expect(scanner.scanned.last, '/');
    });

    testWidgets('an unmounted partition asks, mounts, then analyses', (
      t,
    ) async {
      await open(t);
      await scrollTo(t, find.text('USBSTICK'));
      await t.tap(find.text('USBSTICK'));
      await t.pumpAndSettle();
      expect(find.text('Mount USBSTICK?'), findsOneWidget);
      expect(scanner.mounted, isEmpty);
      await t.tap(find.text('Mount and analyse'));
      await t.pumpAndSettle();
      expect(scanner.mounted, ['/dev/sdb1']);
      expect(scanner.scanned.last, '/media/me/DATA');
    });

    testWidgets('declining the mount does nothing', (t) async {
      await open(t);
      await scrollTo(t, find.text('USBSTICK'));
      await t.tap(find.text('USBSTICK'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(scanner.mounted, isEmpty);
    });

    testWidgets('swap and encrypted partitions explain themselves', (t) async {
      await open(t);
      await t.tap(find.text('nvme0n1p3'));
      await t.pump();
      expect(find.textContaining('swap space'), findsOneWidget);
      await t.tap(find.text('nvme0n1p4'));
      await t.pump();
      expect(find.textContaining('is encrypted'), findsOneWidget);
      expect(scanner.mounted, isEmpty);
    });

    testWidgets('system mounts cannot be unmounted from here', (t) async {
      await open(t);
      await t.tap(find.byTooltip('Actions for nvme0n1p2'));
      await t.pumpAndSettle();
      final item = t.widget<PopupMenuItem<String>>(
        find.widgetWithText(PopupMenuItem<String>, 'Unmount (system mount)'),
      );
      expect(item.enabled, isFalse);
    });

    testWidgets('biggest files mode rescans', (t) async {
      await open(t);
      await t.tap(find.text('Biggest files'));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(scanner.modes.last, 'files');
    });

    testWidgets('fits a phone', (t) async {
      await open(t, size: const Size(375, 800));
      expect(t.takeException(), isNull);
    });
  });
}

void osDetectionTests() {
  group('operating system labels', () {
    Partition part({
      String? mp,
      String? fs = 'ext4',
      String? label,
      String? type,
    }) => Partition(
      name: 'sdz1',
      path: '/dev/sdz1',
      type: 'part',
      size: 1,
      mountpoints: [?mp],
      depth: 1,
      fstype: fs,
      label: label,
      partType: type,
    );

    test('reads os-release, Windows folder and EFI entries (mounted)', () async {
      final root = Directory.systemTemp.createTempSync('zz-docker-monitor-os-');
      addTearDown(() => root.deleteSync(recursive: true));
      final linux = Directory('${root.path}/linux/etc')
        ..createSync(recursive: true);
      File('${linux.path}/os-release').writeAsStringSync(
        'NAME="Debian GNU/Linux"\nPRETTY_NAME="Debian GNU/Linux 13 (trixie)"\n',
      );
      Directory(
        '${root.path}/win/Windows/System32',
      ).createSync(recursive: true);
      Directory('${root.path}/esp/EFI/Microsoft').createSync(recursive: true);
      Directory('${root.path}/esp/EFI/debian').createSync(recursive: true);
      Directory('${root.path}/esp/EFI/BOOT').createSync(recursive: true);

      expect(
        await detectOperatingSystem(part(mp: '${root.path}/linux')),
        'Debian GNU/Linux 13 (trixie)',
      );
      expect(
        await detectOperatingSystem(part(mp: '${root.path}/win', fs: 'ntfs')),
        'Windows',
      );
      expect(
        await detectOperatingSystem(part(mp: '${root.path}/esp', fs: 'vfat')),
        'Boots Debian · Windows',
      );
      expect(await detectOperatingSystem(part(mp: root.path)), isNull);
    });

    test('unmounted partitions are judged by type and label only', () async {
      expect(
        await detectOperatingSystem(
          part(fs: 'ntfs', type: 'Windows recovery environment'),
        ),
        'Windows recovery',
      );
      expect(
        await detectOperatingSystem(part(fs: 'ntfs', label: 'Windows')),
        'Windows',
      );
      expect(
        await detectOperatingSystem(part(fs: 'ntfs', label: 'Shared')),
        isNull,
      );
    });
  });
}
