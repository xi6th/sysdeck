import '../models/system_process.dart';
import 'process_source_stub.dart'
    if (dart.library.io) 'process_source_io.dart'
    as impl;

/// Reads the processes of the machine the app runs on. Unlike the Docker
/// pages this is always the local computer, even when the Docker host is
/// remote.
abstract class ProcessSource {
  factory ProcessSource() => impl.createProcessSource();

  /// False where there is no way to list processes (web, non-Linux).
  bool get supported;

  /// Samples every process. CPU is the change since the previous call, so
  /// the first call reports 0 for everything.
  Future<ProcessSnapshot> read();

  /// Sends SIGTERM, or SIGKILL when [force]. Throws a `DockerException`
  /// when the system refuses.
  Future<void> signal(int pid, {bool force = false});
}
