import '../models/log_entry.dart';
import 'docker_exception.dart';
import 'log_source.dart';

LogSource createLogSource() => _Unsupported();

class _Unsupported implements LogSource {
  @override
  bool get supported => false;
  @override
  Future<LogDelta?> readNew(String cursor) async => null;
  @override
  Future<LogAnalysis> read({required Duration range, int limit = 30000}) =>
      Future.error(
        const DockerException(
          DockerErrorKind.unsupported,
          'Log analysis is not available here.',
        ),
      );
}
