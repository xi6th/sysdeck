import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/disk_scanner.dart';
import '../data/docker_exception.dart';
import '../models/disk_scan.dart';
import 'state_util.dart';

enum ScanMode { folders, files }

class DiskUsageState {
  const DiskUsageState({
    this.path = '',
    this.mode = ScanMode.folders,
    this.result,
    this.error,
    this.scanning = false,
    this.startedAt,
    this.expanded = const {},
    this.children = const {},
    this.childErrors = const {},
    this.loadingDirs = const {},
    this.drives = const [],
    this.drivesLoaded = false,
    this.drivesError,
    this.showLoops = false,
    this.busy = const {},
  });

  final String path;
  final ScanMode mode;
  final ScanUpdate? result;
  final DockerException? error;
  final bool scanning;
  final DateTime? startedAt;

  // The folder tree: which folders are open, and what was found inside.
  final Set<String> expanded;
  final Map<String, ScanUpdate> children;
  final Map<String, DockerException> childErrors;
  final Set<String> loadingDirs;

  // Drives and partitions, mounted or not.
  final List<BlockDisk> drives;
  final bool drivesLoaded;
  final DockerException? drivesError;
  final bool showLoops;

  /// Device paths with a mount or unmount in flight.
  final Set<String> busy;

  DiskUsageState copyWith({
    String? path,
    ScanMode? mode,
    Object? result = keep,
    Object? error = keep,
    bool? scanning,
    Object? startedAt = keep,
    Set<String>? expanded,
    Map<String, ScanUpdate>? children,
    Map<String, DockerException>? childErrors,
    Set<String>? loadingDirs,
    List<BlockDisk>? drives,
    bool? drivesLoaded,
    Object? drivesError = keep,
    bool? showLoops,
    Set<String>? busy,
  }) => DiskUsageState(
    path: path ?? this.path,
    mode: mode ?? this.mode,
    result: pick<ScanUpdate>(result, this.result),
    error: pick<DockerException>(error, this.error),
    scanning: scanning ?? this.scanning,
    startedAt: pick<DateTime>(startedAt, this.startedAt),
    expanded: expanded ?? this.expanded,
    children: children ?? this.children,
    childErrors: childErrors ?? this.childErrors,
    loadingDirs: loadingDirs ?? this.loadingDirs,
    drives: drives ?? this.drives,
    drivesLoaded: drivesLoaded ?? this.drivesLoaded,
    drivesError: pick<DockerException>(drivesError, this.drivesError),
    showLoops: showLoops ?? this.showLoops,
    busy: busy ?? this.busy,
  );
}

/// What is using space under one folder, kept alive between visits so
/// leaving the page does not throw a long scan away.
class DiskUsageCubit extends Cubit<DiskUsageState> {
  DiskUsageCubit(this.scanner) : super(const DiskUsageState());
  final DiskScanner scanner;

  StreamSubscription<ScanUpdate>? _sub;
  final Map<String, StreamSubscription<ScanUpdate>> _kids = {};

  String get path => state.path;
  ScanMode get mode => state.mode;
  ScanUpdate? get result => state.result;
  DockerException? get error => state.error;
  bool get scanning => state.scanning;
  DateTime? get startedAt => state.startedAt;
  Set<String> get expanded => state.expanded;
  Map<String, ScanUpdate> get children => state.children;
  Map<String, DockerException> get childErrors => state.childErrors;
  Set<String> get loadingDirs => state.loadingDirs;
  List<BlockDisk> get drives => state.drives;
  bool get drivesLoaded => state.drivesLoaded;
  DockerException? get drivesError => state.drivesError;
  bool get showLoops => state.showLoops;
  Set<String> get busy => state.busy;

  bool get supported => scanner.supported;
  String get home => scanner.home;
  bool get canGoUp => path.isNotEmpty && path != '/';

  void _emit(DiskUsageState s) {
    if (!isClosed) emit(s);
  }

  DockerException _wrap(Object e) =>
      e is DockerException ? e : DockerException(DockerErrorKind.server, '$e');

  void _cancelKids() {
    for (final k in _kids.values) {
      unawaited(k.cancel());
    }
    _kids.clear();
  }

  /// Opens or closes a folder in the tree. Opening reads one level of it.
  void toggle(String dir) {
    if (state.expanded.contains(dir)) {
      _emit(state.copyWith(expanded: {...state.expanded}..remove(dir)));
      return;
    }
    _emit(state.copyWith(expanded: {...state.expanded, dir}));
    if (state.children[dir]?.done != true) _load(dir);
  }

  void _load(String dir) {
    unawaited(_kids[dir]?.cancel());
    final errors = {...state.childErrors}..remove(dir);
    _emit(
      state.copyWith(
        loadingDirs: {...state.loadingDirs, dir},
        childErrors: errors,
      ),
    );
    Set<String> without() => {...state.loadingDirs}..remove(dir);
    _kids[dir] = scanner
        .scan(dir)
        .listen(
          (u) => _emit(
            state.copyWith(
              children: {...state.children, dir: u},
              loadingDirs: u.done ? without() : null,
            ),
          ),
          onError: (Object e) => _emit(
            state.copyWith(
              childErrors: {...state.childErrors, dir: _wrap(e)},
              loadingDirs: without(),
            ),
          ),
          onDone: () => _emit(state.copyWith(loadingDirs: without())),
        );
  }

  Future<void> scan(String newPath, {ScanMode? mode}) async {
    // Cancelling kills the running `du`; there is nothing to wait for.
    final m = mode ?? state.mode;
    if (newPath.trim().isEmpty) {
      _emit(state.copyWith(mode: m));
      return;
    }
    unawaited(_sub?.cancel());
    _cancelKids();
    final p = newPath.trim();
    _emit(
      state.copyWith(
        mode: m,
        path: p,
        expanded: const {},
        children: const {},
        childErrors: const {},
        loadingDirs: const {},
        result: null,
        error: null,
        scanning: true,
        startedAt: DateTime.now(),
      ),
    );
    final stream = m == ScanMode.folders
        ? scanner.scan(p)
        : scanner.biggestFiles(p);
    _sub = stream.listen(
      (u) => _emit(state.copyWith(result: u, scanning: !u.done)),
      onError: (Object e) =>
          _emit(state.copyWith(error: _wrap(e), scanning: false)),
      onDone: () => _emit(state.copyWith(scanning: false)),
    );
  }

  Future<void> cancel() async {
    unawaited(_sub?.cancel());
    _sub = null;
    _emit(state.copyWith(scanning: false));
  }

  Future<void> up() => scan(
    path.lastIndexOf('/') <= 0 ? '/' : path.substring(0, path.lastIndexOf('/')),
  );

  Future<void> setMode(ScanMode m) => scan(path, mode: m);

  Future<void> refreshDrives() async {
    try {
      final d = await scanner.blockDevices();
      _emit(state.copyWith(drives: d, drivesError: null, drivesLoaded: true));
    } on DockerException catch (e) {
      _emit(state.copyWith(drivesError: e, drivesLoaded: true));
    }
  }

  void setShowLoops(bool v) => _emit(state.copyWith(showLoops: v));

  void _busy(String path, bool on) => _emit(
    state.copyWith(
      busy: on ? {...state.busy, path} : ({...state.busy}..remove(path)),
    ),
  );

  /// Mounts [p] and returns the folder it appeared in.
  Future<String> mount(Partition p) async {
    _busy(p.path, true);
    try {
      return await scanner.mount(p.path);
    } finally {
      _busy(p.path, false);
      await refreshDrives();
    }
  }

  Future<void> unmount(Partition p) async {
    _busy(p.path, true);
    try {
      await scanner.unmount(p.path);
    } finally {
      _busy(p.path, false);
      await refreshDrives();
    }
  }

  @override
  Future<void> close() {
    _sub?.cancel();
    _cancelKids();
    return super.close();
  }
}
