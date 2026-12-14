import '../models/security.dart';
import 'docker_exception.dart';
import 'security_source.dart';

SecuritySource createSecuritySource() => _Unsupported();

class _Unsupported implements SecuritySource {
  @override
  bool get supported => false;
  @override
  Future<SecurityReport> read() => Future.error(
    const DockerException(
      DockerErrorKind.unsupported,
      'Security checks are not available here.',
    ),
  );
}
