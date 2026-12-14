import 'dart:collection';

import 'package:flutter/foundation.dart';

/// Cumulative counters from one `GET /containers/{id}/stats` response.
@immutable
class RawStats {
  const RawStats({
    required this.at,
    required this.cpuTotal,
    required this.systemCpu,
    required this.onlineCpus,
    required this.memUsed,
    required this.memLimit,
    required this.netRx,
    required this.netTx,
    required this.blockRead,
    required this.blockWrite,
    required this.pids,
  });

  final DateTime at;
  final int cpuTotal;
  final int systemCpu;
  final int onlineCpus;
  final int memUsed;
  final int memLimit;
  final int netRx;
  final int netTx;
  final int blockRead;
  final int blockWrite;
  final int pids;

  factory RawStats.fromJson(Map<String, dynamic> json, {DateTime? now}) {
    Map<String, dynamic> map(Object? v) =>
        (v as Map?)?.cast<String, dynamic>() ?? const {};
    int i(Object? v) => (v as num?)?.toInt() ?? 0;

    final cpu = map(json['cpu_stats']);
    final cpuUsage = map(cpu['cpu_usage']);
    final perCpu = (cpuUsage['percpu_usage'] as List?)?.length ?? 0;
    final mem = map(json['memory_stats']);
    final memStats = map(mem['stats']);

    // Match `docker stats`: exclude reclaimable page cache.
    final cache = memStats.containsKey('total_inactive_file')
        ? i(memStats['total_inactive_file']) // cgroup v1
        : i(memStats['inactive_file']); // cgroup v2
    final used = (i(mem['usage']) - cache).clamp(0, 1 << 62);

    var rx = 0, tx = 0;
    for (final n in map(json['networks']).values) {
      rx += i(map(n)['rx_bytes']);
      tx += i(map(n)['tx_bytes']);
    }

    var read = 0, write = 0;
    final blkio = map(json['blkio_stats']);
    for (final e
        in (blkio['io_service_bytes_recursive'] as List? ?? const [])) {
      final op = '${(e as Map)['op']}'.toLowerCase();
      if (op == 'read') read += i(e['value']);
      if (op == 'write') write += i(e['value']);
    }

    return RawStats(
      at: now ?? DateTime.now(),
      cpuTotal: i(cpuUsage['total_usage']),
      systemCpu: i(cpu['system_cpu_usage']),
      onlineCpus: i(cpu['online_cpus']) > 0 ? i(cpu['online_cpus']) : perCpu,
      memUsed: used,
      memLimit: i(mem['limit']),
      netRx: rx,
      netTx: tx,
      blockRead: read,
      blockWrite: write,
      pids: i((map(json['pids_stats']))['current']),
    );
  }
}

/// A derived, display-ready sample (rates rather than counters).
@immutable
class MetricPoint {
  const MetricPoint({
    required this.at,
    required this.cpuPercent,
    required this.memUsed,
    required this.memLimit,
    required this.netRxRate,
    required this.netTxRate,
    required this.blockReadRate,
    required this.blockWriteRate,
    required this.netRx,
    required this.netTx,
    required this.blockRead,
    required this.blockWrite,
    required this.pids,
  });

  final DateTime at;

  /// Percent of one core, like `docker stats` (can exceed 100 on multi-core).
  final double cpuPercent;
  final int memUsed;
  final int memLimit;
  final double netRxRate;
  final double netTxRate;
  final double blockReadRate;
  final double blockWriteRate;
  final int netRx;
  final int netTx;
  final int blockRead;
  final int blockWrite;
  final int pids;

  double get memPercent => memLimit > 0 ? memUsed / memLimit * 100 : 0;

  /// Returns null when there is no previous sample or counters went backwards
  /// (container restarted between polls).
  static MetricPoint? derive(RawStats? prev, RawStats cur) {
    if (prev == null) return null;
    final cpuDelta = cur.cpuTotal - prev.cpuTotal;
    final sysDelta = cur.systemCpu - prev.systemCpu;
    final seconds = cur.at.difference(prev.at).inMilliseconds / 1000;
    if (cpuDelta < 0 || sysDelta <= 0 || seconds <= 0) return null;

    double rate(int now, int before) =>
        now >= before ? (now - before) / seconds : 0;

    return MetricPoint(
      at: cur.at,
      cpuPercent:
          cpuDelta / sysDelta * (cur.onlineCpus > 0 ? cur.onlineCpus : 1) * 100,
      memUsed: cur.memUsed,
      memLimit: cur.memLimit,
      netRxRate: rate(cur.netRx, prev.netRx),
      netTxRate: rate(cur.netTx, prev.netTx),
      blockReadRate: rate(cur.blockRead, prev.blockRead),
      blockWriteRate: rate(cur.blockWrite, prev.blockWrite),
      netRx: cur.netRx,
      netTx: cur.netTx,
      blockRead: cur.blockRead,
      blockWrite: cur.blockWrite,
      pids: cur.pids,
    );
  }
}

/// Fleet-wide totals at one poll, for the overview chart.
@immutable
class FleetPoint {
  const FleetPoint({
    required this.at,
    required this.cpuPercent,
    required this.memBytes,
    required this.netRate,
  });

  final DateTime at;
  final double cpuPercent;
  final int memBytes;

  /// Received + transmitted bytes per second across all containers.
  final double netRate;
}

/// Rolling history for one container: everything from the last [window]
/// (one hour, like Docker Desktop), optionally also capped at [capacity].
class MetricSeries {
  MetricSeries({this.capacity, this._window = defaultWindow});

  static const defaultWindow = Duration(hours: 1);

  final int? capacity;
  Duration _window;
  Duration get window => _window;
  set window(Duration value) {
    _window = value;
    if (_points.isNotEmpty) _trim(_points.last.at);
  }

  final List<MetricPoint> _points = [];
  RawStats? _last;

  UnmodifiableListView<MetricPoint> get points => UnmodifiableListView(_points);
  MetricPoint? get latest => _points.isEmpty ? null : _points.last;

  /// The newest [count] points, oldest first (for compact sparklines).
  List<MetricPoint> recent(int count) => _points.length <= count
      ? List.unmodifiable(_points)
      : List.unmodifiable(_points.sublist(_points.length - count));

  void add(RawStats raw) {
    final point = MetricPoint.derive(_last, raw);
    _last = raw;
    if (point == null) return;
    _points.add(point);
    _trim(point.at);
  }

  void _trim(DateTime now) {
    var drop = 0;
    while (drop < _points.length &&
        now.difference(_points[drop].at) >= _window) {
      drop++;
    }
    final cap = capacity;
    if (cap != null && _points.length - drop > cap) drop = _points.length - cap;
    if (drop > 0) _points.removeRange(0, drop);
  }
}
