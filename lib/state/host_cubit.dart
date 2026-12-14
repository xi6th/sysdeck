import 'dart:collection';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/docker_exception.dart';
import '../data/host_source.dart';
import '../models/host_metrics.dart';
import 'state_util.dart';

/// Everything the machine pages show. Histories are copies, so a state is a
/// fixed picture of one moment.
class HostState {
  const HostState({
    this.snapshot,
    this.error,
    this.samples = 0,
    this.cpu = const [],
    this.mem = const [],
    this.rx = const [],
    this.tx = const [],
    this.diskRead = const [],
    this.diskWrite = const [],
    this.cores = const [],
    this.series = const {},
    this.ports = const [],
    this.portsError,
    this.portsLoaded = false,
    this.services = const [],
    this.servicesError,
    this.servicesLoaded = false,
  });

  final HostSnapshot? snapshot;
  final DockerException? error;

  /// Counts samples taken, so charts can tell a new one arrived.
  final int samples;
  final List<double> cpu;
  final List<double> mem;
  final List<double> rx;
  final List<double> tx;
  final List<double> diskRead;
  final List<double> diskWrite;
  final List<List<double>> cores;
  final Map<String, List<double>> series;
  final List<ListeningPort> ports;
  final DockerException? portsError;
  final bool portsLoaded;
  final List<ServiceUnit> services;
  final DockerException? servicesError;
  final bool servicesLoaded;

  HostState copyWith({
    Object? snapshot = keep,
    Object? error = keep,
    int? samples,
    List<double>? cpu,
    List<double>? mem,
    List<double>? rx,
    List<double>? tx,
    List<double>? diskRead,
    List<double>? diskWrite,
    List<List<double>>? cores,
    Map<String, List<double>>? series,
    List<ListeningPort>? ports,
    Object? portsError = keep,
    bool? portsLoaded,
    List<ServiceUnit>? services,
    Object? servicesError = keep,
    bool? servicesLoaded,
  }) => HostState(
    snapshot: pick<HostSnapshot>(snapshot, this.snapshot),
    error: pick<DockerException>(error, this.error),
    samples: samples ?? this.samples,
    cpu: cpu ?? this.cpu,
    mem: mem ?? this.mem,
    rx: rx ?? this.rx,
    tx: tx ?? this.tx,
    diskRead: diskRead ?? this.diskRead,
    diskWrite: diskWrite ?? this.diskWrite,
    cores: cores ?? this.cores,
    series: series ?? this.series,
    ports: ports ?? this.ports,
    portsError: pick<DockerException>(portsError, this.portsError),
    portsLoaded: portsLoaded ?? this.portsLoaded,
    services: services ?? this.services,
    servicesError: pick<DockerException>(servicesError, this.servicesError),
    servicesLoaded: servicesLoaded ?? this.servicesLoaded,
  );
}

/// Polled machine metrics plus a short history for the trend lines.
class HostCubit extends Cubit<HostState> {
  HostCubit(this.source) : super(const HostState());
  final HostSource source;

  static const historyLength = 90;

  /// Samples kept for the live charts (one every ~2 s, so about 5 minutes).
  static const seriesLength = 150;

  bool _busy = false;

  final _cpu = ListQueue<double>();
  final _mem = ListQueue<double>();
  final _rx = ListQueue<double>();
  final _tx = ListQueue<double>();
  final _diskR = ListQueue<double>();
  final _diskW = ListQueue<double>();
  final _cores = <ListQueue<double>>[];
  final _series = <String, ListQueue<double>>{};

  int get samples => state.samples;
  HostSnapshot? get snapshot => state.snapshot;
  DockerException? get error => state.error;
  bool get loaded => state.snapshot != null || state.error != null;
  bool get supported => source.supported;

  /// Load of each CPU core over time, oldest first; index = core number.
  List<List<double>> get coreHistory => state.cores;

  /// Temperature, fan and battery history keyed `temp:chip/label`,
  /// `fan:chip/label` and `battery:name`.
  List<double> series(String key) => state.series[key] ?? const [];

  List<double> get cpuHistory => state.cpu;
  List<double> get memHistory => state.mem;
  List<double> get rxHistory => state.rx;
  List<double> get txHistory => state.tx;
  List<double> get diskReadHistory => state.diskRead;
  List<double> get diskWriteHistory => state.diskWrite;

  List<ListeningPort> get ports => state.ports;
  DockerException? get portsError => state.portsError;
  bool get portsLoaded => state.portsLoaded;
  List<ServiceUnit> get services => state.services;
  DockerException? get servicesError => state.servicesError;
  bool get servicesLoaded => state.servicesLoaded;

  void _push(ListQueue<double> q, double v, [int max = historyLength]) {
    q.add(v);
    while (q.length > max) {
      q.removeFirst();
    }
  }

  void _pushSeries(String key, double v) =>
      _push(_series.putIfAbsent(key, ListQueue.new), v, seriesLength);

  void _emit(HostState s) {
    if (!isClosed) emit(s);
  }

  Future<void> refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      var s = await source.read();
      if (state.snapshot == null) {
        // Rates need two samples; take the second straight away.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        s = await source.read();
      }
      _push(_cpu, s.cpuPercent);
      _push(_mem, s.memFraction * 100);
      _push(_rx, s.rxRate);
      _push(_tx, s.txRate);
      _push(_diskR, s.diskRead);
      _push(_diskW, s.diskWrite);
      while (_cores.length < s.perCore.length) {
        _cores.add(ListQueue<double>());
      }
      for (var i = 0; i < s.perCore.length; i++) {
        _push(_cores[i], s.perCore[i], seriesLength);
      }
      for (final t in s.temps) {
        _pushSeries('temp:${t.chip}/${t.label}', t.celsius);
      }
      for (final f in s.fans) {
        _pushSeries('fan:${f.chip}/${f.label}', f.rpm.toDouble());
      }
      for (final b in s.batteries) {
        _pushSeries('battery:${b.name}', b.percent.toDouble());
      }
      _emit(
        state.copyWith(
          snapshot: s,
          error: null,
          samples: state.samples + 1,
          cpu: _cpu.toList(),
          mem: _mem.toList(),
          rx: _rx.toList(),
          tx: _tx.toList(),
          diskRead: _diskR.toList(),
          diskWrite: _diskW.toList(),
          cores: [for (final q in _cores) q.toList()],
          series: {for (final e in _series.entries) e.key: e.value.toList()},
        ),
      );
    } on DockerException catch (e) {
      _emit(state.copyWith(error: e));
    } finally {
      _busy = false;
    }
  }

  // Ports and services are slower to read, so pages ask for them on demand.
  Future<void> refreshPorts() async {
    try {
      final p = await source.ports();
      _emit(state.copyWith(ports: p, portsError: null, portsLoaded: true));
    } on DockerException catch (e) {
      _emit(state.copyWith(portsError: e, portsLoaded: true));
    }
  }

  Future<void> refreshServices() async {
    try {
      final s = await source.services();
      _emit(
        state.copyWith(services: s, servicesError: null, servicesLoaded: true),
      );
    } on DockerException catch (e) {
      _emit(state.copyWith(servicesError: e, servicesLoaded: true));
    }
  }
}
