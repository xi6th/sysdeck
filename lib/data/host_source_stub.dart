import '../models/host_metrics.dart';
import 'docker_exception.dart';
import 'host_source.dart';

HostSource createHostSource() => _Unsupported();

class _Unsupported implements HostSource {
  static const _e = DockerException(
    DockerErrorKind.unsupported,
    'System monitoring is not available here.',
  );
  @override
  bool get supported => false;
  @override
  Future<HostSnapshot> read() => Future.error(_e);
  @override
  Future<List<ListeningPort>> ports() => Future.error(_e);
  @override
  Future<List<ServiceUnit>> services() => Future.error(_e);
}
