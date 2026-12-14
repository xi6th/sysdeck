import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/docker_exception.dart';
import '../data/log_analyzer.dart';
import '../data/log_source.dart';
import '../models/log_entry.dart';
import 'state_util.dart';

enum LogRange {
  hour('1 hour', '1h', Duration(hours: 1)),
  sixHours('6 hours', '6h', Duration(hours: 6)),
  day('24 hours', '24h', Duration(hours: 24)),
  week('7 days', '7d', Duration(days: 7));

  const LogRange(this.label, this.short, this.span);
  final String label;

  /// Fits a phone-width selector.
  final String short;
  final Duration span;
}

enum LogSeverity {
  all('All'),
  warnings('Warnings & errors'),
  errors('Errors only');

  const LogSeverity(this.label);
  final String label;
}

class LogState {
  const LogState({
    this.range = LogRange.day,
    this.analysis,
    this.error,
    this.loading = false,
    this.loadedAt,
    this.severity = LogSeverity.all,
    this.sourceFilter,
    this.category,
    this.query = '',
    this.filtered = const [],
    this.live = true,
    this.updatedAt,
    this.arrived = 0,
  });

  final LogRange range;
  final LogAnalysis? analysis;
  final DockerException? error;
  final bool loading;
  final DateTime? loadedAt;
  final LogSeverity severity;
  final String? sourceFilter;
  final LogCategory? category;
  final String query;

  /// Entries that pass every filter, newest first.
  final List<LogEntry> filtered;

  /// Live mode: ask the journal for what is new every few seconds.
  final bool live;
  final DateTime? updatedAt;

  /// Entries that arrived since the last full read.
  final int arrived;

  bool get filtering =>
      severity != LogSeverity.all ||
      sourceFilter != null ||
      category != null ||
      query.isNotEmpty;

  LogState copyWith({
    LogRange? range,
    Object? analysis = keep,
    Object? error = keep,
    bool? loading,
    Object? loadedAt = keep,
    LogSeverity? severity,
    Object? sourceFilter = keep,
    Object? category = keep,
    String? query,
    List<LogEntry>? filtered,
    bool? live,
    Object? updatedAt = keep,
    int? arrived,
  }) => LogState(
    range: range ?? this.range,
    analysis: pick<LogAnalysis>(analysis, this.analysis),
    error: pick<DockerException>(error, this.error),
    loading: loading ?? this.loading,
    loadedAt: pick<DateTime>(loadedAt, this.loadedAt),
    severity: severity ?? this.severity,
    sourceFilter: pick<String>(sourceFilter, this.sourceFilter),
    category: pick<LogCategory>(category, this.category),
    query: query ?? this.query,
    filtered: filtered ?? this.filtered,
    live: live ?? this.live,
    updatedAt: pick<DateTime>(updatedAt, this.updatedAt),
    arrived: arrived ?? this.arrived,
  );

  /// The same state with [filtered] recomputed from the filters.
  LogState refiltered() {
    final a = analysis;
    if (a == null) return copyWith(filtered: const []);
    final q = query.toLowerCase();
    return copyWith(
      filtered: [
        for (final e in a.entries)
          if ((switch (severity) {
                LogSeverity.all => true,
                LogSeverity.warnings => e.priority <= 4,
                LogSeverity.errors => e.priority <= 3,
              }) &&
              (sourceFilter == null || e.source == sourceFilter) &&
              (q.isEmpty ||
                  e.message.toLowerCase().contains(q) ||
                  e.source.toLowerCase().contains(q)) &&
              (category == null || categorize(e).contains(category)))
            e,
      ],
    );
  }
}

/// The journal over a time window, summarised, plus the filters applied to
/// the entry list. Kept alive between visits so leaving the page does not
/// throw the read away.
class LogCubit extends Cubit<LogState> {
  LogCubit(this.source) : super(const LogState());
  final LogSource source;

  bool get supported => source.supported;

  LogRange get range => state.range;
  LogAnalysis? get analysis => state.analysis;
  DockerException? get error => state.error;
  bool get loading => state.loading;
  DateTime? get loadedAt => state.loadedAt;
  LogSeverity get severity => state.severity;
  String? get sourceFilter => state.sourceFilter;
  LogCategory? get category => state.category;
  String get query => state.query;
  bool get live => state.live;
  DateTime? get updatedAt => state.updatedAt;
  int get arrived => state.arrived;

  /// Entries that pass every filter, newest first.
  List<LogEntry> get filtered => state.filtered;
  bool get filtering => state.filtering;

  Timer? _timer;
  bool _polling = false;
  int _generation = 0;
  static const _every = Duration(seconds: 3);
  static const _refreshAfter = Duration(minutes: 5);

  void _emit(LogState s) {
    if (!isClosed) emit(s);
  }

  /// Starts following the journal (when [live] is on). The page calls this
  /// while it is on screen.
  void follow() {
    _timer?.cancel();
    if (!live || !supported) return;
    _timer = Timer.periodic(_every, (_) => _poll());
  }

  void unfollow() {
    _timer?.cancel();
    _timer = null;
  }

  void setLive(bool v) {
    _emit(state.copyWith(live: v));
    v ? follow() : unfollow();
    if (v) _poll();
  }

  Future<void> _poll() async {
    final a = analysis;
    if (_polling || loading || a == null) return;
    _polling = true;
    try {
      final at = loadedAt;
      final cursor = a.cursor;
      if (cursor == null ||
          (at != null && DateTime.now().difference(at) > _refreshAfter)) {
        // The pattern summaries drift without a full read now and then.
        await load(quiet: true);
        return;
      }
      final d = await source.readNew(cursor);
      if (d == null) {
        await load(quiet: true);
        return;
      }
      var next = state;
      if (d.entries.isNotEmpty) {
        next = next
            .copyWith(
              analysis: appendEntries(
                a,
                d.entries,
                to: DateTime.now(),
                range: range.span,
                cursor: d.cursor,
              ),
              arrived: arrived + d.entries.length,
            )
            .refiltered();
      }
      _emit(next.copyWith(updatedAt: DateTime.now()));
    } on Object {
      // A missed poll is retried on the next tick.
    } finally {
      _polling = false;
    }
  }

  /// [quiet] keeps the page as it is while reading (a background refresh).
  Future<void> load({bool quiet = false}) async {
    final gen = ++_generation;
    if (!quiet) _emit(state.copyWith(loading: true, error: null));
    try {
      final a = await source.read(range: range.span);
      if (gen != _generation) return;
      final now = DateTime.now();
      _emit(
        state
            .copyWith(analysis: a, loadedAt: now, updatedAt: now, arrived: 0)
            .refiltered(),
      );
    } on DockerException catch (e) {
      if (gen != _generation) return;
      _emit(state.copyWith(error: e));
    } on Object catch (e) {
      if (gen != _generation) return;
      _emit(
        state.copyWith(error: DockerException(DockerErrorKind.server, '$e')),
      );
    }
    if (gen == _generation) _emit(state.copyWith(loading: false));
  }

  Future<void> setRange(LogRange r) {
    _emit(state.copyWith(range: r));
    return load();
  }

  void setSeverity(LogSeverity s) =>
      _emit(state.copyWith(severity: s).refiltered());
  void setSource(String? s) =>
      _emit(state.copyWith(sourceFilter: s).refiltered());
  void setCategory(LogCategory? c) =>
      _emit(state.copyWith(category: c).refiltered());
  void setQuery(String q) =>
      _emit(state.copyWith(query: q.trim()).refiltered());

  void clearFilters() => _emit(
    state
        .copyWith(
          severity: LogSeverity.all,
          sourceFilter: null,
          category: null,
          query: '',
        )
        .refiltered(),
  );

  @override
  Future<void> close() {
    _timer?.cancel();
    return super.close();
  }
}
