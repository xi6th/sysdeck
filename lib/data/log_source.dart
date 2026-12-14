import '../models/log_entry.dart';
import 'log_source_stub.dart' if (dart.library.io) 'log_source_io.dart' as impl;

/// Reads the system journal and summarises it. Read-only.
abstract class LogSource {
  factory LogSource() => impl.createLogSource();

  bool get supported;

  /// What happened in the last [range], newest [limit] entries at most.
  Future<LogAnalysis> read({required Duration range, int limit = 30000});

  /// Only what was logged after [cursor] (see [LogAnalysis.cursor]), newest
  /// first. Null when that cannot be done (the position is gone after log
  /// rotation, or too much arrived) and a full [read] is needed.
  Future<LogDelta?> readNew(String cursor);
}
