import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/docker_exception.dart';
import '../data/process_source.dart';
import '../models/system_process.dart';
import 'state_util.dart';

enum ProcessSort {
  cpu('CPU'),
  memory('Memory'),
  pid('PID'),
  name('Name');

  const ProcessSort(this.label);
  final String label;
}

class ProcessState {
  const ProcessState({
    this.all = const [],
    this.stats,
    this.loaded = false,
    this.error,
    this.selfPid = -1,
    this.selfUid = -1,
    this.sort = ProcessSort.cpu,
    this.mineOnly = false,
    this.containersOnly = false,
    this.grouped = true,
  });

  final List<SystemProcess> all;
  final HostStats? stats;
  final bool loaded;
  final DockerException? error;
  final int selfPid;
  final int selfUid;
  final ProcessSort sort;
  final bool mineOnly;
  final bool containersOnly;

  /// One row per program, with its processes added up.
  final bool grouped;

  ProcessState copyWith({
    List<SystemProcess>? all,
    Object? stats = keep,
    bool? loaded,
    Object? error = keep,
    int? selfPid,
    int? selfUid,
    ProcessSort? sort,
    bool? mineOnly,
    bool? containersOnly,
    bool? grouped,
  }) => ProcessState(
    all: all ?? this.all,
    stats: pick<HostStats>(stats, this.stats),
    loaded: loaded ?? this.loaded,
    error: pick<DockerException>(error, this.error),
    selfPid: selfPid ?? this.selfPid,
    selfUid: selfUid ?? this.selfUid,
    sort: sort ?? this.sort,
    mineOnly: mineOnly ?? this.mineOnly,
    containersOnly: containersOnly ?? this.containersOnly,
    grouped: grouped ?? this.grouped,
  );
}

/// Polled list of host processes with sorting, filters and stop actions.
class ProcessCubit extends Cubit<ProcessState> {
  ProcessCubit(this.source) : super(const ProcessState());
  final ProcessSource source;

  bool _busy = false;

  ProcessSort get sort => state.sort;
  bool get mineOnly => state.mineOnly;
  bool get containersOnly => state.containersOnly;
  bool get grouped => state.grouped;
  int get _selfPid => state.selfPid;
  int get _selfUid => state.selfUid;

  List<SystemProcess> get all => state.all;
  HostStats? get stats => state.stats;
  bool get loaded => state.loaded;
  DockerException? get error => state.error;
  bool get supported => source.supported;

  void setSort(ProcessSort s) => emit(state.copyWith(sort: s));
  void setMineOnly(bool v) => emit(state.copyWith(mineOnly: v));
  void setGrouped(bool v) => emit(state.copyWith(grouped: v));
  void setContainersOnly(bool v) => emit(state.copyWith(containersOnly: v));

  /// Processes after the filters and search, in the chosen order.
  List<SystemProcess> view(String query) {
    final q = query.trim().toLowerCase();
    final out = state.all.where((p) {
      if (mineOnly && p.uid != _selfUid) return false;
      if (containersOnly && !p.inContainer) return false;
      if (q.isEmpty) return true;
      return p.name.toLowerCase().contains(q) ||
          p.command.toLowerCase().contains(q) ||
          p.user.toLowerCase().contains(q) ||
          '${p.pid}' == q;
    }).toList();
    int by(SystemProcess a, SystemProcess b) => switch (sort) {
      ProcessSort.cpu =>
        b.cpu.compareTo(a.cpu) != 0
            ? b.cpu.compareTo(a.cpu)
            : b.rssBytes.compareTo(a.rssBytes),
      ProcessSort.memory => b.rssBytes.compareTo(a.rssBytes),
      ProcessSort.pid => a.pid.compareTo(b.pid),
      ProcessSort.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    };
    out.sort(by);
    return out;
  }

  /// [view] gathered by program name, biggest first by the chosen sort.
  List<ProcessGroup> groups(String query) {
    final by = <String, List<SystemProcess>>{};
    for (final p in view(query)) {
      by.putIfAbsent(p.name, () => []).add(p);
    }
    final out = [for (final e in by.entries) ProcessGroup(e.key, e.value)];
    int cmp(ProcessGroup a, ProcessGroup b) => switch (sort) {
      ProcessSort.cpu =>
        b.cpu.compareTo(a.cpu) != 0
            ? b.cpu.compareTo(a.cpu)
            : b.rssBytes.compareTo(a.rssBytes),
      ProcessSort.memory => b.rssBytes.compareTo(a.rssBytes),
      ProcessSort.pid => a.firstPid.compareTo(b.firstPid),
      ProcessSort.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    };
    out.sort(cmp);
    return out;
  }

  /// Whether this app may stop [p]: only the user's own, never the app
  /// itself or init.
  bool canStop(SystemProcess p) =>
      p.uid == _selfUid && p.pid != _selfPid && p.pid > 1;

  Future<void> refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      var snap = await source.read();
      if (!state.loaded) {
        // CPU needs two samples; take the second right away.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        snap = await source.read();
      }
      if (isClosed) return;
      emit(
        state.copyWith(
          all: snap.processes,
          stats: snap.stats,
          selfPid: snap.selfPid,
          selfUid: snap.selfUid,
          error: null,
          loaded: true,
        ),
      );
    } on DockerException catch (e) {
      if (!isClosed) emit(state.copyWith(error: e, loaded: true));
    } finally {
      _busy = false;
    }
  }

  Future<void> stop(SystemProcess p, {bool force = false}) async {
    if (!canStop(p)) {
      throw const DockerException(
        DockerErrorKind.permissionDenied,
        'This process does not belong to you.',
      );
    }
    await source.signal(p.pid, force: force);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await refresh();
  }

  /// Signals every process of [ps] that is the user's own. Ones that already
  /// ended are skipped. Returns how many were signalled.
  Future<int> stopAll(List<SystemProcess> ps, {bool force = false}) async {
    var sent = 0;
    Object? last;
    for (final p in ps.where(canStop)) {
      try {
        await source.signal(p.pid, force: force);
        sent++;
      } on DockerException catch (e) {
        last = e;
      }
    }
    if (sent == 0 && last != null) throw last;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await refresh();
    return sent;
  }
}
