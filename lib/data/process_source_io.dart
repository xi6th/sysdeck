import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../models/system_process.dart';
import 'docker_exception.dart';
import 'process_source.dart';

ProcessSource createProcessSource() => LinuxProcessSource();

const _clockTicks = 100; // USER_HZ; 100 on every mainstream Linux.
const _pageSize = 4096;

/// Raw cumulative numbers for one process, before CPU deltas.
class _Raw {
  _Raw(
    this.pid,
    this.ppid,
    this.name,
    this.command,
    this.uid,
    this.state,
    this.threads,
    this.rss,
    this.ticks,
    this.container,
  );
  final int pid, ppid, uid, threads, rss, ticks;
  final String name, command, state;
  final String? container;
}

class _Sample {
  _Sample(
    this.raw,
    this.cpuTotal,
    this.cpuIdle,
    this.cores,
    this.memTotal,
    this.memAvailable,
    this.load,
    this.uptime,
    this.users,
    this.selfUid,
  );
  final List<_Raw> raw;
  final int cpuTotal, cpuIdle, cores, memTotal, memAvailable, selfUid;
  final List<double> load;
  final double uptime;
  final Map<int, String> users;
}

final _containerId = RegExp(r'(?:docker-|/docker/)([0-9a-f]{64})');

String? _read(String path) {
  try {
    return File(path).readAsStringSync();
  } on FileSystemException {
    return null;
  }
}

/// Runs in a background isolate: a few hundred small file reads.
_Sample _sample(Object? _) {
  final raw = <_Raw>[];
  for (final e in Directory('/proc').listSync(followLinks: false)) {
    final pid = int.tryParse(e.path.substring(6));
    if (pid == null) continue;
    final stat = _read('${e.path}/stat');
    if (stat == null) continue;
    final close = stat.lastIndexOf(')');
    final open = stat.indexOf('(');
    if (close < 0 || open < 0) continue;
    final f = stat.substring(close + 2).split(' ');
    if (f.length < 22) continue;
    final comm = stat.substring(open + 1, close);
    final status = _read('${e.path}/status') ?? '';
    final uid =
        int.tryParse(
          RegExp(r'^Uid:\s+(\d+)', multiLine: true).firstMatch(status)?[1] ??
              '',
        ) ??
        -1;
    String cmd = '';
    try {
      cmd = utf8
          .decode(
            File('${e.path}/cmdline').readAsBytesSync(),
            allowMalformed: true,
          )
          .split('\x00')
          .where((s) => s.isNotEmpty)
          .join(' ');
    } on FileSystemException {
      // Hidden by hidepid or already gone.
    }
    final cg = _read('${e.path}/cgroup') ?? '';
    raw.add(
      _Raw(
        pid,
        int.tryParse(f[1]) ?? 0,
        comm,
        cmd.isEmpty ? '[$comm]' : cmd,
        uid,
        f[0],
        int.tryParse(f[17]) ?? 1,
        (int.tryParse(f[21]) ?? 0) * _pageSize,
        (int.tryParse(f[11]) ?? 0) + (int.tryParse(f[12]) ?? 0),
        _containerId.firstMatch(cg)?[1],
      ),
    );
  }

  var total = 0, idle = 0, cores = 0;
  for (final l in (_read('/proc/stat') ?? '').split('\n')) {
    if (l.startsWith('cpu ')) {
      final n = l.split(RegExp(r'\s+')).skip(1).map(int.tryParse).toList();
      total = n.whereType<int>().take(8).fold(0, (a, b) => a + b);
      idle = (n.elementAtOrNull(3) ?? 0) + (n.elementAtOrNull(4) ?? 0);
    } else if (RegExp(r'^cpu\d').hasMatch(l)) {
      cores++;
    }
  }
  int kb(String key) =>
      int.tryParse(
        RegExp(
              '^$key:\\s+(\\d+)',
              multiLine: true,
            ).firstMatch(_read('/proc/meminfo') ?? '')?[1] ??
            '',
      ) ??
      0;
  final load = (_read('/proc/loadavg') ?? '0 0 0')
      .split(' ')
      .take(3)
      .map((s) => double.tryParse(s) ?? 0)
      .toList();
  final up = double.tryParse((_read('/proc/uptime') ?? '0').split(' ').first);
  final users = <int, String>{};
  for (final l in (_read('/etc/passwd') ?? '').split('\n')) {
    final p = l.split(':');
    final id = p.length > 2 ? int.tryParse(p[2]) : null;
    if (id != null) users[id] = p[0];
  }
  final self = _read('/proc/self/status') ?? '';
  final selfUid =
      int.tryParse(
        RegExp(r'^Uid:\s+(\d+)', multiLine: true).firstMatch(self)?[1] ?? '',
      ) ??
      -1;
  return _Sample(
    raw,
    total,
    idle,
    cores == 0 ? 1 : cores,
    kb('MemTotal') * 1024,
    kb('MemAvailable') * 1024,
    load,
    up ?? 0,
    users,
    selfUid,
  );
}

class LinuxProcessSource implements ProcessSource {
  Map<int, int> _ticks = {};
  int _lastTotal = 0, _lastIdle = 0;
  DateTime? _lastAt;

  @override
  bool get supported => Platform.isLinux;

  @override
  Future<ProcessSnapshot> read() async {
    if (!supported) {
      throw const DockerException(
        DockerErrorKind.unsupported,
        'Listing processes is only supported on Linux.',
      );
    }
    final s = await Isolate.run(() => _sample(null));
    final now = DateTime.now();
    final secs = _lastAt == null
        ? 0.0
        : now.difference(_lastAt!).inMicroseconds / 1e6;
    final procs = <SystemProcess>[];
    final ticks = <int, int>{};
    for (final r in s.raw) {
      ticks[r.pid] = r.ticks;
      final before = _ticks[r.pid];
      final cpu = (before == null || secs <= 0)
          ? 0.0
          : ((r.ticks - before) / _clockTicks / secs * 100).clamp(0, 100000);
      procs.add(
        SystemProcess(
          pid: r.pid,
          ppid: r.ppid,
          name: r.name,
          command: r.command,
          user: s.users[r.uid] ?? '${r.uid}',
          uid: r.uid,
          state: r.state,
          threads: r.threads,
          rssBytes: r.rss,
          cpu: cpu.toDouble(),
          containerId: r.container,
        ),
      );
    }
    final dTotal = s.cpuTotal - _lastTotal;
    final dIdle = s.cpuIdle - _lastIdle;
    final busy = (_lastAt == null || dTotal <= 0)
        ? 0.0
        : ((dTotal - dIdle) / dTotal * 100).clamp(0, 100).toDouble();
    _ticks = ticks;
    _lastTotal = s.cpuTotal;
    _lastIdle = s.cpuIdle;
    _lastAt = now;
    return ProcessSnapshot(
      procs,
      HostStats(
        cpuPercent: busy,
        cores: s.cores,
        memTotal: s.memTotal,
        memUsed: (s.memTotal - s.memAvailable).clamp(0, s.memTotal),
        load1: s.load[0],
        load5: s.load[1],
        load15: s.load[2],
        uptime: Duration(seconds: s.uptime.round()),
      ),
      pid,
      s.selfUid,
    );
  }

  @override
  Future<void> signal(int pid, {bool force = false}) async {
    final ok = Process.killPid(
      pid,
      force ? ProcessSignal.sigkill : ProcessSignal.sigterm,
    );
    if (!ok) {
      throw const DockerException(
        DockerErrorKind.permissionDenied,
        'The system did not allow that, or the process is already gone.',
        hint: 'You can only stop processes that belong to you.',
      );
    }
  }
}
