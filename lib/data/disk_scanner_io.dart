import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/disk_scan.dart';
import 'disk_scanner.dart';
import 'docker_exception.dart';
import 'lsblk_parser.dart';
import 'os_detect.dart';

DiskScanner createDiskScanner() => LinuxDiskScanner();

/// Starts a program without waiting for it (the file manager keeps running
/// after this app closes). Replaceable in tests.
typedef Launch = Future<void> Function(String exe, List<String> args);

/// Runs a program to completion. Replaceable in tests, so nothing is ever
/// really mounted by them.
typedef Runner = Future<ProcessResult> Function(String exe, List<String> args);

Future<ProcessResult> _run0(String exe, List<String> args) =>
    Process.run(exe, args).timeout(const Duration(minutes: 2));

Future<void> _launch(String exe, List<String> args) async {
  await Process.start(exe, args, mode: ProcessStartMode.detached);
}

class LinuxDiskScanner implements DiskScanner {
  LinuxDiskScanner({Launch? launch, Runner? run})
    : _launch0 = launch ?? _launch,
      _runner = run ?? _run0;
  final Launch _launch0;
  final Runner _runner;

  @override
  bool get supported => Platform.isLinux;

  @override
  String get home => Platform.environment['HOME'] ?? '/';

  static const _maxRows = 300;
  static const _interval = Duration(milliseconds: 250);

  DiskEntry _entry(String path, int bytes) {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    return DiskEntry(
      path: path,
      bytes: bytes,
      isDir: type == FileSystemEntityType.directory,
      isLink: type == FileSystemEntityType.link,
    );
  }

  /// Runs [exe] and feeds each stdout line to [onLine]; [snapshot] builds an
  /// update every quarter second and once at the end. Killing the process on
  /// cancel is what makes "Cancel" and navigating away immediate.
  Stream<ScanUpdate> _run(
    String exe,
    List<String> args,
    void Function(String line) onLine,
    ScanUpdate Function(bool done, int unreadable) snapshot,
  ) {
    Process? proc;
    var cancelled = false;
    late final StreamController<ScanUpdate> out;
    out = StreamController<ScanUpdate>(
      onListen: () async {
        var unreadable = 0;
        try {
          proc = await Process.start(exe, args, environment: {'LC_ALL': 'C'});
          proc!.stderr
              .transform(utf8.decoder)
              .listen((s) => unreadable += '\n'.allMatches(s).length);
          var last = DateTime.now();
          await for (final line
              in proc!.stdout
                  .transform(const Utf8Decoder(allowMalformed: true))
                  .transform(const LineSplitter())) {
            onLine(line);
            if (DateTime.now().difference(last) >= _interval && !out.isClosed) {
              last = DateTime.now();
              out.add(snapshot(false, unreadable));
            }
          }
          await proc!.exitCode;
          if (!cancelled && !out.isClosed) out.add(snapshot(true, unreadable));
        } on ProcessException {
          if (!out.isClosed) {
            out.addError(
              DockerException(
                DockerErrorKind.unsupported,
                'Could not run `$exe`.',
                hint: 'Install coreutils/findutils and try again.',
              ),
            );
          }
        } finally {
          if (!out.isClosed) await out.close();
        }
      },
      onCancel: () {
        cancelled = true;
        proc?.kill();
      },
    );
    return out.stream;
  }

  String _checked(String path) {
    if (!path.startsWith('/') || !Directory(path).existsSync()) {
      throw DockerException(
        DockerErrorKind.notFound,
        '$path is not a folder that exists.',
        hint: 'Type an absolute path such as /home or /var.',
      );
    }
    return path.length > 1 && path.endsWith('/')
        ? path.substring(0, path.length - 1)
        : path;
  }

  /// Lists the folder at once (names show up straight away, folders marked
  /// "scanning" while their size grows), then measures it with several `du`
  /// runs in parallel. Each top-level folder is split two levels down, so
  /// one huge folder does not leave the other workers idle.
  ///
  /// A file hard-linked into two different folders is counted in both,
  /// where a single `du` over everything would count it once.
  @override
  Stream<ScanUpdate> scan(String path) {
    final String root;
    try {
      root = _checked(path);
    } on DockerException catch (e) {
      return Stream.error(e);
    }
    final procs = <Process>{};
    var cancelled = false;
    late final StreamController<ScanUpdate> out;
    out = StreamController<ScanUpdate>(
      onListen: () async {
        var unreadable = 0;
        final loose = <String, int>{}; // files directly in root
        final sizes = <String, int>{}; // top-level folders, still growing
        final open = <String, int>{}; // unfinished tasks per top-level folder
        final queue = <(String dir, String top, int depth)>[];
        var active = 0;

        ScanUpdate snapshot(bool done) {
          final entries = <DiskEntry>[
            for (final e in loose.entries) _entry(e.key, e.value),
            for (final e in sizes.entries)
              DiskEntry(
                path: e.key,
                bytes: e.value,
                isDir: true,
                pending: (open[e.key] ?? 0) > 0,
              ),
          ]..sort((a, b) => b.bytes.compareTo(a.bytes));
          final total =
              loose.values.fold<int>(0, (a, b) => a + b) +
              sizes.values.fold<int>(0, (a, b) => a + b);
          return ScanUpdate(
            entries: entries.take(_maxRows).toList(),
            count: loose.length + sizes.length,
            total: total,
            done: done,
            unreadable: unreadable,
          );
        }

        var last = DateTime.now();
        void tick({bool force = false}) {
          if (out.isClosed || cancelled) return;
          if (force || DateTime.now().difference(last) >= _interval) {
            last = DateTime.now();
            out.add(snapshot(false));
          }
        }

        /// Sizes of the non-folders directly inside [dir].
        Future<Map<String, int>> filesIn(String dir) async {
          final r = await Process.run(
            'find',
            [
              dir,
              '-mindepth',
              '1',
              '-maxdepth',
              '1',
              '-not',
              '-type',
              'd',
              '-printf',
              '%b\t%p\n',
            ],
            environment: {'LC_ALL': 'C'},
          );
          unreadable += '\n'.allMatches('${r.stderr}').length;
          final m = <String, int>{};
          for (final line in const LineSplitter().convert('${r.stdout}')) {
            final tab = line.indexOf('\t');
            final blocks = tab < 0
                ? null
                : int.tryParse(line.substring(0, tab));
            if (blocks != null) m[line.substring(tab + 1)] = blocks * 512;
          }
          return m;
        }

        // Only folders on the same filesystem as the scanned one, like
        // `du -x`; otherwise /proc, /sys or another disk would be walked.
        String? rootDev;
        Future<List<String>> foldersIn(String dir) async {
          final r = await Process.run(
            'find',
            [
              dir,
              '-mindepth',
              '1',
              '-maxdepth',
              '1',
              '-type',
              'd',
              '-printf',
              '%D\t%p\n',
            ],
            environment: {'LC_ALL': 'C'},
          );
          unreadable += '\n'.allMatches('${r.stderr}').length;
          final names = <String>[];
          for (final line in const LineSplitter().convert('${r.stdout}')) {
            final tab = line.indexOf('\t');
            if (tab < 0) continue;
            if (rootDev != null && line.substring(0, tab) != rootDev) continue;
            names.add(line.substring(tab + 1));
          }
          return names;
        }

        Future<void> measure(String dir, String top) async {
          Process? proc;
          try {
            proc = await Process.start(
              'du',
              ['-x', '-B1', '-s', '--', dir],
              environment: {'LC_ALL': 'C'},
            );
            procs.add(proc);
            proc.stderr
                .transform(utf8.decoder)
                .listen((s) => unreadable += '\n'.allMatches(s).length);
            final text = await proc.stdout
                .transform(const Utf8Decoder(allowMalformed: true))
                .join();
            await proc.exitCode;
            final bytes = int.tryParse(text.split('\t').first.trim());
            if (bytes != null) sizes[top] = (sizes[top] ?? 0) + bytes;
          } finally {
            if (proc != null) procs.remove(proc);
          }
        }

        Future<void> runTask((String, String, int) task) async {
          final (dir, top, depth) = task;
          try {
            if (depth >= 2) {
              await measure(dir, top);
            } else {
              // Split: files here now, each sub-folder as its own task.
              final files = await filesIn(dir);
              sizes[top] =
                  (sizes[top] ?? 0) + files.values.fold(0, (a, b) => a + b);
              final subs = await foldersIn(dir);
              open[top] = (open[top] ?? 0) + subs.length;
              for (final d in subs) {
                queue.add((d, top, depth + 1));
              }
            }
          } finally {
            open[top] = (open[top] ?? 1) - 1;
            tick(force: open[top] == 0);
          }
        }

        Future<void> worker() async {
          while (!cancelled) {
            if (queue.isEmpty) {
              if (active == 0) return;
              await Future<void>.delayed(const Duration(milliseconds: 15));
              continue;
            }
            final task = queue.removeAt(0);
            active++;
            try {
              await runTask(task);
            } finally {
              active--;
            }
            tick();
          }
        }

        try {
          final dev = await Process.run('find', [
            root,
            '-maxdepth',
            '0',
            '-printf',
            '%D',
          ]);
          rootDev = '${dev.stdout}'.trim();
          loose.addAll(await filesIn(root));
          for (final d in await foldersIn(root)) {
            sizes[d] = 0;
            open[d] = 1;
            queue.add((d, d, 1));
          }
          if (!cancelled) out.add(snapshot(false));
          final n = Platform.numberOfProcessors.clamp(2, 8);
          await Future.wait([for (var i = 0; i < n; i++) worker()]);
          if (!cancelled && !out.isClosed) out.add(snapshot(true));
        } on ProcessException {
          if (!out.isClosed) {
            out.addError(
              DockerException(
                DockerErrorKind.unsupported,
                'Could not run `du`.',
                hint: 'Install coreutils/findutils and try again.',
              ),
            );
          }
        } finally {
          if (!out.isClosed) await out.close();
        }
      },
      onCancel: () {
        cancelled = true;
        for (final p in procs) {
          p.kill();
        }
      },
    );
    return out.stream;
  }

  @override
  Stream<ScanUpdate> biggestFiles(
    String path, {
    int minBytes = 50 << 20,
    int limit = 100,
  }) {
    final String root;
    try {
      root = _checked(path);
    } on DockerException catch (e) {
      return Stream.error(e);
    }
    final found = <DiskEntry>[];
    var count = 0;
    var sum = 0;
    return _run(
      'find',
      [
        root,
        '-xdev',
        '-type',
        'f',
        '-size',
        '+${(minBytes >> 20).clamp(1, 1 << 30)}M',
        '-printf',
        '%s\t%p\n',
      ],
      (line) {
        final tab = line.indexOf('\t');
        if (tab < 0) return;
        final bytes = int.tryParse(line.substring(0, tab));
        if (bytes == null) return;
        count++;
        sum += bytes;
        found.add(
          DiskEntry(path: line.substring(tab + 1), bytes: bytes, isDir: false),
        );
        // Keep memory bounded on huge trees.
        if (found.length > limit * 4) {
          found.sort((a, b) => b.bytes.compareTo(a.bytes));
          found.removeRange(limit * 2, found.length);
        }
      },
      (done, unreadable) {
        final top = [...found]..sort((a, b) => b.bytes.compareTo(a.bytes));
        return ScanUpdate(
          entries: top.take(limit).toList(),
          count: count,
          total: sum,
          done: done,
          unreadable: unreadable,
        );
      },
    );
  }

  static final _device = RegExp(r'^/dev/[A-Za-z0-9._/+-]+$');

  @override
  Future<List<BlockDisk>> blockDevices() async {
    try {
      const cols =
          'NAME,PATH,TYPE,SIZE,FSTYPE,LABEL,PARTLABEL,MOUNTPOINTS,FSUSED,'
          'FSAVAIL,RM,RO,HOTPLUG,MODEL,VENDOR';
      var r = await _runner('lsblk', ['-J', '-b', '-o', '$cols,PARTTYPENAME']);
      // Older util-linux has no PARTTYPENAME and rejects the whole call.
      if (r.exitCode != 0) r = await _runner('lsblk', ['-J', '-b', '-o', cols]);
      if (r.exitCode != 0) {
        throw DockerException(
          DockerErrorKind.server,
          'lsblk failed: ${'${r.stderr}'.trim()}',
        );
      }
      return withOperatingSystems(parseLsblk('${r.stdout}'));
    } on ProcessException {
      throw const DockerException(
        DockerErrorKind.unsupported,
        'Could not run `lsblk`.',
        hint: 'Install util-linux (`sudo apt install util-linux`).',
      );
    } on FormatException {
      throw const DockerException(
        DockerErrorKind.server,
        'lsblk returned something unreadable.',
      );
    }
  }

  /// Runs `udisksctl <verb> -b <device>`; only real `/dev/` paths pass.
  Future<String> _udisks(String verb, String device) async {
    if (!_device.hasMatch(device) || device.contains('..')) {
      throw DockerException(
        DockerErrorKind.notFound,
        '$device is not a block device.',
      );
    }
    try {
      final r = await _runner('udisksctl', [verb, '-b', device]);
      if (r.exitCode != 0) {
        final err = '${r.stderr}'.trim();
        throw DockerException(
          DockerErrorKind.permissionDenied,
          err.isEmpty ? 'udisksctl $verb failed.' : err,
          hint: 'The system may have refused, or the device is busy.',
        );
      }
      return '${r.stdout}'.trim();
    } on ProcessException {
      throw const DockerException(
        DockerErrorKind.unsupported,
        'Could not run `udisksctl`.',
        hint: 'Install it with `sudo apt install udisks2`.',
      );
    }
  }

  @override
  Future<String> mount(String device) async {
    final out = await _udisks('mount', device);
    // "Mounted /dev/sdb1 at /media/me/USB."
    final at = RegExp(r' at (.+?)\.?$').firstMatch(out)?[1];
    if (at == null) {
      throw DockerException(
        DockerErrorKind.server,
        'Mounted, but the mount point was not reported: $out',
      );
    }
    return at;
  }

  @override
  Future<void> unmount(String device) async {
    await _udisks('unmount', device);
  }

  @override
  Future<bool> reveal(String path) async {
    if (!path.startsWith('/')) return false;
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    final isDir = FileSystemEntity.isDirectorySync(path);
    // Absolute paths never start with "-", so they cannot be read as options.
    try {
      await _launch0('nautilus', isDir ? [path] : ['--select', path]);
      return true;
    } on ProcessException {
      // No Nautilus: fall back to whatever the desktop uses for folders.
    }
    final dir = isDir
        ? path
        : path.substring(0, path.lastIndexOf('/').clamp(1, path.length));
    try {
      await _launch0('xdg-open', [dir]);
      return true;
    } on ProcessException {
      return false;
    }
  }
}
