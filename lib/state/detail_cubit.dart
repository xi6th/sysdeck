import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/docker_api.dart';
import '../data/docker_exception.dart';
import '../models/docker_models.dart';
import 'state_util.dart';

class DetailState {
  const DetailState({
    this.detail,
    this.logs = const [],
    this.error,
    this.logError,
    this.gone = false,
    this.logsLoaded = false,
    this.follow = true,
    this.streaming = false,
  });

  final ContainerDetail? detail;
  final List<LogLine> logs;
  final DockerException? error;
  final DockerException? logError;

  /// The container was removed while the page was open.
  final bool gone;
  final bool logsLoaded;
  final bool follow;

  /// True while a live connection is delivering lines.
  final bool streaming;

  DetailState copyWith({
    Object? detail = keep,
    List<LogLine>? logs,
    Object? error = keep,
    Object? logError = keep,
    bool? gone,
    bool? logsLoaded,
    bool? follow,
    bool? streaming,
  }) => DetailState(
    detail: pick<ContainerDetail>(detail, this.detail),
    logs: logs ?? this.logs,
    error: pick<DockerException>(error, this.error),
    logError: pick<DockerException>(logError, this.logError),
    gone: gone ?? this.gone,
    logsLoaded: logsLoaded ?? this.logsLoaded,
    follow: follow ?? this.follow,
    streaming: streaming ?? this.streaming,
  );
}

/// Inspect data plus live logs for one container, refreshed while open.
class DetailCubit extends Cubit<DetailState> {
  DetailCubit({
    required this.api,
    required this.id,
    this.interval = const Duration(seconds: 3),
    this.logLines = 300,
    this.flushEvery = const Duration(milliseconds: 150),
  }) : super(const DetailState()) {
    _poll();
  }

  final DockerApi api;
  final String id;
  final Duration interval;

  /// How much backlog to load when following starts.
  final int logLines;

  /// Log lines are batched this long before the UI is told, so a chatty
  /// container cannot force a rebuild per line.
  final Duration flushEvery;

  /// Oldest lines are dropped beyond this, to bound memory.
  static const maxLines = 2000;

  Timer? _timer;
  Timer? _flush;
  Timer? _emptyHint;
  StreamSubscription<List<LogLine>>? _sub;
  bool _replaceOnNext = true;
  RunState? _lastState;

  /// The working buffer; states carry copies of it.
  final List<LogLine> _logs = [];
  bool _logsLoaded = false;
  DockerException? _logError;

  ContainerDetail? get detail => state.detail;
  List<LogLine> get logs => state.logs;
  DockerException? get error => state.error;
  DockerException? get logError => state.logError;
  bool get gone => state.gone;
  bool get logsLoaded => state.logsLoaded;
  bool get follow => state.follow;
  bool get streaming => state.streaming;

  void _emit(DetailState s) {
    if (!isClosed) emit(s);
  }

  /// Pushes the working buffer and flags into a new state.
  void _publish({DetailState? base}) => _emit(
    (base ?? state).copyWith(
      logs: List.unmodifiable(_logs),
      logsLoaded: _logsLoaded,
      logError: _logError,
      streaming: _sub != null,
    ),
  );

  set follow(bool value) {
    if (state.follow == value) return;
    _emit(state.copyWith(follow: value));
    if (value) {
      unawaited(_syncLogs().then((_) => _publish()));
    } else {
      _stopStream();
      _publish();
    }
  }

  Future<void> refresh() async {
    _timer?.cancel();
    await _poll();
  }

  Future<void> _poll() async {
    DetailState? next;
    try {
      final d = await api.inspect(id);
      if (isClosed) return;
      next = state.copyWith(detail: d, error: null, gone: false);
      _emit(next);
      await _syncLogs();
    } on DockerException catch (e) {
      if (isClosed) return;
      if (e.kind == DockerErrorKind.notFound) {
        _stopStream();
        _publish(base: state.copyWith(gone: true, error: null));
        return; // Nothing left to poll.
      }
      _emit(state.copyWith(error: e));
    }
    if (isClosed) return;
    _publish();
    _timer = Timer(interval, _poll);
  }

  Future<void> _syncLogs() async {
    final d = state.detail;
    if (d == null) return;
    final running = d.state == RunState.running;
    final changed = _lastState != d.state;
    _lastState = d.state;

    if (state.follow && running) {
      if (_sub == null) _startStream(d.tty);
      return;
    }
    _stopStream();
    // Not live: read once, and again when the state changes so the last
    // lines before a stop are captured.
    if (!_logsLoaded || changed) {
      try {
        final lines = await api.logs(id, tail: logLines, tty: d.tty);
        if (isClosed) return;
        _logs
          ..clear()
          ..addAll(lines);
        _logsLoaded = true;
        _logError = null;
      } on DockerException catch (e) {
        _logError = e;
        _logsLoaded = true;
      }
    }
  }

  void _startStream(bool tty) {
    _replaceOnNext = true;
    _logError = null;
    _sub = api
        .followLogs(id, tail: logLines, tty: tty)
        .listen(
          _onLines,
          onError: (Object e) {
            _sub = null;
            _logError = e is DockerException ? e : null;
            _logsLoaded = true;
            _scheduleFlush();
          },
          // The poll loop reopens it if the container is still running.
          onDone: () {
            _sub = null;
            _logsLoaded = true;
            _scheduleFlush();
          },
        );
    // A running container with no output yet should still show "no logs".
    _emptyHint?.cancel();
    _emptyHint = Timer(const Duration(seconds: 1), () {
      if (!isClosed && !_logsLoaded) {
        _logsLoaded = true;
        _publish();
      }
    });
  }

  void _onLines(List<LogLine> lines) {
    if (_replaceOnNext) {
      _logs.clear();
      _replaceOnNext = false;
    }
    _logs.addAll(lines);
    if (_logs.length > maxLines) _logs.removeRange(0, _logs.length - maxLines);
    _logsLoaded = true;
    _scheduleFlush();
  }

  void _scheduleFlush() {
    if (_flush != null || isClosed) return;
    _flush = Timer(flushEvery, () {
      _flush = null;
      _publish();
    });
  }

  void _stopStream() {
    _sub?.cancel();
    _sub = null;
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    _flush?.cancel();
    _emptyHint?.cancel();
    _sub?.cancel();
    return super.close();
  }
}
