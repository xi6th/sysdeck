import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import '../models/host_metrics.dart';
import 'docker_exception.dart';
import 'host_source.dart';

HostSource createHostSource() => LinuxHostSource();

String _read(String path) {
  try {
    return File(path).readAsStringSync().trim();
  } on FileSystemException {
    return '';
  }
}

int _kb(String meminfo, String key) =>
    (int.tryParse(
          RegExp('^$key:\\s+(\\d+)', multiLine: true).firstMatch(meminfo)?[1] ??
              '',
        ) ??
        0) *
    1024;

/// Raw counters; rates are worked out from two of these.
class _Raw {
  _Raw({
    required this.info,
    required this.cpu,
    required this.mem,
    required this.load,
    required this.uptime,
    required this.diskSectors,
    required this.net,
    required this.temps,
    required this.fans,
    required this.batteries,
    required this.processCount,
  });
  final HostInfo info;

  /// [total, idle] for the whole CPU, then one pair per core.
  final List<(int, int)> cpu;
  final Map<String, int> mem;
  final List<double> load;
  final double uptime;
  final Map<String, (int, int)> diskSectors;
  final Map<String, List<int>> net; // rx, tx, rxErr, txErr, up(0/1)
  final List<TempSensor> temps;
  final List<FanSensor> fans;
  final List<BatteryInfo> batteries;
  final int processCount;
}

(int, int) _cpuLine(String l) {
  final n = l
      .split(RegExp(r'\s+'))
      .skip(1)
      .map((s) => int.tryParse(s) ?? 0)
      .toList();
  final total = n.take(8).fold(0, (a, b) => a + b);
  final idle = (n.length > 3 ? n[3] : 0) + (n.length > 4 ? n[4] : 0);
  return (total, idle);
}

_Raw _sample(Object? _) {
  final cpu = <(int, int)>[];
  final stat = _read('/proc/stat');
  for (final l in stat.split('\n')) {
    if (l.startsWith('cpu ')) cpu.insert(0, _cpuLine(l));
    if (RegExp(r'^cpu\d').hasMatch(l)) cpu.add(_cpuLine(l));
  }

  final meminfo = _read('/proc/meminfo');
  final mem = {
    'total': _kb(meminfo, 'MemTotal'),
    'avail': _kb(meminfo, 'MemAvailable'),
    'cached': _kb(meminfo, 'Cached') + _kb(meminfo, 'Buffers'),
    'swapTotal': _kb(meminfo, 'SwapTotal'),
    'swapFree': _kb(meminfo, 'SwapFree'),
  };

  final load = _read(
    '/proc/loadavg',
  ).split(' ').take(3).map((s) => double.tryParse(s) ?? 0).toList();
  while (load.length < 3) {
    load.add(0);
  }
  final uptime = double.tryParse(_read('/proc/uptime').split(' ').first) ?? 0;

  final disks = <String, (int, int)>{};
  final whole = RegExp(
    r'^(sd[a-z]+|vd[a-z]+|xvd[a-z]+|nvme\d+n\d+|mmcblk\d+)$',
  );
  for (final l in _read('/proc/diskstats').split('\n')) {
    final p = l.trim().split(RegExp(r'\s+'));
    if (p.length > 9 && whole.hasMatch(p[2])) {
      disks[p[2]] = (int.tryParse(p[5]) ?? 0, int.tryParse(p[9]) ?? 0);
    }
  }

  final net = <String, List<int>>{};
  for (final l in _read('/proc/net/dev').split('\n').skip(2)) {
    final c = l.indexOf(':');
    if (c < 0) continue;
    final name = l.substring(0, c).trim();
    final f = l
        .substring(c + 1)
        .trim()
        .split(RegExp(r'\s+'))
        .map((s) => int.tryParse(s) ?? 0)
        .toList();
    if (f.length < 12) continue;
    final state = _read('/sys/class/net/$name/operstate');
    net[name] = [
      f[0],
      f[8],
      f[2],
      f[10],
      state == 'up' || name == 'lo' ? 1 : 0,
    ];
  }

  final temps = <TempSensor>[];
  final fans = <FanSensor>[];
  try {
    for (final h in Directory('/sys/class/hwmon').listSync()) {
      final chip = _read('${h.path}/name');
      for (final e in Directory(h.path).listSync()) {
        final f = e.path.split('/').last;
        final t = RegExp(r'^temp(\d+)_input$').firstMatch(f);
        if (t != null) {
          final v = int.tryParse(_read(e.path));
          if (v == null) continue;
          final n = t[1];
          final label = _read('${h.path}/temp${n}_label');
          double? lim(String s) {
            final x = int.tryParse(_read('${h.path}/temp$n$s'));
            return x == null || x <= 0 ? null : x / 1000;
          }

          temps.add(
            TempSensor(
              chip: chip,
              label: label.isEmpty ? 'temp$n' : label,
              celsius: v / 1000,
              high: lim('_max'),
              critical: lim('_crit'),
            ),
          );
        }
        final fan = RegExp(r'^fan(\d+)_input$').firstMatch(f);
        if (fan != null) {
          final v = int.tryParse(_read(e.path));
          if (v != null) {
            final label = _read('${h.path}/fan${fan[1]}_label');
            fans.add(
              FanSensor(chip, label.isEmpty ? 'fan${fan[1]}' : label, v),
            );
          }
        }
      }
    }
  } on FileSystemException {
    // No hwmon (VMs, containers): fall through to thermal zones.
  }
  if (temps.isEmpty) {
    try {
      for (final z in Directory('/sys/class/thermal').listSync()) {
        if (!z.path.split('/').last.startsWith('thermal_zone')) continue;
        final v = int.tryParse(_read('${z.path}/temp'));
        if (v != null) {
          temps.add(
            TempSensor(
              chip: 'thermal',
              label: _read('${z.path}/type'),
              celsius: v / 1000,
            ),
          );
        }
      }
    } on FileSystemException {
      // Nothing to show.
    }
  }

  final batteries = <BatteryInfo>[];
  bool? ac;
  try {
    for (final p in Directory('/sys/class/power_supply').listSync()) {
      final type = _read('${p.path}/type');
      if (type == 'Mains') ac = _read('${p.path}/online') == '1';
    }
    for (final p in Directory('/sys/class/power_supply').listSync()) {
      if (_read('${p.path}/type') != 'Battery') continue;
      final cap = int.tryParse(_read('${p.path}/capacity'));
      if (cap == null) continue;
      batteries.add(
        BatteryInfo(
          name: p.path.split('/').last,
          percent: cap,
          status: _read('${p.path}/status'),
          onAc: ac,
        ),
      );
    }
  } on FileSystemException {
    // Desktop: no power supplies.
  }

  var procs = 0;
  try {
    for (final e in Directory('/proc').listSync(followLinks: false)) {
      if (int.tryParse(e.path.substring(6)) != null) procs++;
    }
  } on FileSystemException {
    // Leave 0.
  }

  final os = RegExp(
    r'^PRETTY_NAME="?([^"\n]*)"?',
    multiLine: true,
  ).firstMatch(_read('/etc/os-release'))?[1];
  final model = RegExp(
    r'^model name\s*:\s*(.*)$',
    multiLine: true,
  ).firstMatch(_read('/proc/cpuinfo'))?[1];
  final host = _read('/proc/sys/kernel/hostname');
  return _Raw(
    info: HostInfo(
      hostname: host.isEmpty ? Platform.localHostname : host,
      os: os ?? 'Linux',
      kernel: _read('/proc/sys/kernel/osrelease'),
      cpuModel: (model ?? '').replaceAll(RegExp(r'\s+'), ' '),
    ),
    cpu: cpu,
    mem: mem,
    load: load,
    uptime: uptime,
    diskSectors: disks,
    net: net,
    temps: temps,
    fans: fans,
    batteries: batteries,
    processCount: procs,
  );
}

class LinuxHostSource implements HostSource {
  _Raw? _prev;
  DateTime? _prevAt;
  List<DiskUsage> _disks = const [];
  DateTime? _disksAt;

  @override
  bool get supported => Platform.isLinux;

  Future<String?> _run(String exe, List<String> args) async {
    try {
      final r = await Process.run(
        exe,
        args,
      ).timeout(const Duration(seconds: 6));
      return r.exitCode == 0 || (r.stdout as String).isNotEmpty
          ? r.stdout as String
          : null;
    } on ProcessException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  /// `df` is slow on dead network mounts, so it runs at most every 10 s.
  Future<List<DiskUsage>> _readDisks() async {
    final at = _disksAt;
    if (at != null &&
        DateTime.now().difference(at) < const Duration(seconds: 10)) {
      return _disks;
    }
    _disksAt = DateTime.now();
    final out = await _run('df', [
      '-P',
      '-T',
      '-B1',
      '-x',
      'tmpfs',
      '-x',
      'devtmpfs',
      '-x',
      'squashfs',
      '-x',
      'overlay',
      '-x',
      'efivarfs',
      '-x',
      'ramfs',
    ]);
    if (out == null) return _disks;
    final list = <DiskUsage>[];
    for (final l in out.split('\n').skip(1)) {
      final p = l.trim().split(RegExp(r'\s+'));
      if (p.length < 7) continue;
      final total = int.tryParse(p[2]) ?? 0;
      if (total == 0) continue;
      list.add(
        DiskUsage(
          device: p[0],
          mount: p.sublist(6).join(' '),
          fs: p[1],
          total: total,
          used: int.tryParse(p[3]) ?? 0,
        ),
      );
    }
    return _disks = list;
  }

  @override
  Future<HostSnapshot> read() async {
    if (!supported) {
      throw const DockerException(
        DockerErrorKind.unsupported,
        'System monitoring is only supported on Linux.',
      );
    }
    final raw = await Isolate.run(() => _sample(null));
    final disks = await _readDisks();
    final now = DateTime.now();
    final prev = _prev;
    final secs = _prevAt == null
        ? 0.0
        : now.difference(_prevAt!).inMicroseconds / 1e6;

    double busy((int, int) a, (int, int)? b) {
      if (b == null) return 0;
      final dt = a.$1 - b.$1;
      final di = a.$2 - b.$2;
      return dt <= 0 ? 0 : ((dt - di) / dt * 100).clamp(0, 100).toDouble();
    }

    final cpuAll = raw.cpu.isEmpty ? (0, 0) : raw.cpu.first;
    final perCore = <double>[
      for (var i = 1; i < raw.cpu.length; i++)
        busy(
          raw.cpu[i],
          prev != null && prev.cpu.length > i ? prev.cpu[i] : null,
        ),
    ];

    final io = <DiskIo>[];
    raw.diskSectors.forEach((name, s) {
      final p = prev?.diskSectors[name];
      if (p == null || secs <= 0) {
        io.add(DiskIo(name, 0, 0));
      } else {
        io.add(
          DiskIo(
            name,
            ((s.$1 - p.$1) * 512 / secs).clamp(0, double.infinity),
            ((s.$2 - p.$2) * 512 / secs).clamp(0, double.infinity),
          ),
        );
      }
    });
    io.sort((a, b) => a.name.compareTo(b.name));

    final nets = <NetIface>[];
    raw.net.forEach((name, v) {
      final p = prev?.net[name];
      final rx = (p == null || secs <= 0) ? 0.0 : (v[0] - p[0]) / secs;
      final tx = (p == null || secs <= 0) ? 0.0 : (v[1] - p[1]) / secs;
      nets.add(
        NetIface(
          name: name,
          up: v[4] == 1,
          rxBytes: v[0],
          txBytes: v[1],
          rxRate: rx < 0 ? 0 : rx,
          txRate: tx < 0 ? 0 : tx,
          rxErrors: v[2],
          txErrors: v[3],
        ),
      );
    });

    _prev = raw;
    _prevAt = now;
    final total = raw.mem['total']!;
    return HostSnapshot(
      info: raw.info,
      at: now,
      cpuPercent: busy(cpuAll, prev?.cpu.firstOrNull),
      cores: perCore.length,
      perCore: perCore,
      memTotal: total,
      memUsed: (total - raw.mem['avail']!).clamp(0, total),
      memCached: raw.mem['cached']!,
      swapTotal: raw.mem['swapTotal']!,
      swapUsed: raw.mem['swapTotal']! - raw.mem['swapFree']!,
      load1: raw.load[0],
      load5: raw.load[1],
      load15: raw.load[2],
      uptime: Duration(seconds: raw.uptime.round()),
      disks: disks,
      diskIo: io,
      nets: nets,
      temps: raw.temps,
      fans: raw.fans,
      batteries: raw.batteries,
      processCount: raw.processCount,
    );
  }

  @override
  Future<List<ListeningPort>> ports() async {
    final out = await _run('ss', ['-H', '-tulnp']);
    if (out == null) {
      throw const DockerException(
        DockerErrorKind.unsupported,
        'Could not run `ss` to list listening ports.',
        hint: 'Install iproute2 (`sudo apt install iproute2`).',
      );
    }
    final res = <ListeningPort>[];
    for (final l in out.split('\n')) {
      final p = l.trim().split(RegExp(r'\s+'));
      if (p.length < 5) continue;
      final local = p[4];
      final c = local.lastIndexOf(':');
      if (c < 0) continue;
      var addr = local.substring(0, c).replaceAll(RegExp(r'^\[|\]$'), '');
      final port = int.tryParse(local.substring(c + 1));
      if (port == null) continue;
      if (addr == '*' || addr.isEmpty) addr = '0.0.0.0';
      addr = addr.replaceAll(RegExp(r'%.*$'), '');
      final proc = RegExp(r'\(\("([^"]*)",pid=(\d+)').firstMatch(l);
      res.add(
        ListeningPort(
          proto: p[0],
          address: addr,
          port: port,
          process: proc?[1],
          pid: int.tryParse(proc?[2] ?? ''),
        ),
      );
    }
    res.sort((a, b) => a.port.compareTo(b.port));
    return res;
  }

  @override
  Future<List<ServiceUnit>> services() async {
    final out = await _run('systemctl', [
      'list-units',
      '--type=service',
      '--all',
      '--no-legend',
      '--no-pager',
      '--plain',
    ]);
    if (out == null) {
      throw const DockerException(
        DockerErrorKind.unsupported,
        'Could not list services: systemd is not available here.',
      );
    }
    final res = <ServiceUnit>[];
    for (final l in out.split('\n')) {
      final m = RegExp(
        r'^(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s*(.*)$',
      ).firstMatch(l.trim());
      if (m == null) continue;
      res.add(
        ServiceUnit(
          name: m[1]!.replaceAll(RegExp(r'\.service$'), ''),
          load: m[2]!,
          active: m[3]!,
          sub: m[4]!,
          description: m[5]!,
        ),
      );
    }
    return res;
  }
}
