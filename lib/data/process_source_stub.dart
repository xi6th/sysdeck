import '../models/system_process.dart';
import 'docker_exception.dart';
import 'process_source.dart';

ProcessSource createProcessSource() => _Unsupported();

class _Unsupported implements ProcessSource {
  @override
  bool get supported => false;

  @override
  Future<ProcessSnapshot> read() => Future.error(_error);

  @override
  Future<void> signal(int pid, {bool force = false}) => Future.error(_error);

  static const _error = DockerException(
    DockerErrorKind.unsupported,
    'Listing processes is not available here.',
  );
}
