import '../models/endpoint.dart';
import 'cli_runner.dart';
import 'docker_exception.dart';

CliRunner createCliRunner(DockerEndpoint? endpoint) => _Unsupported();

class _Unsupported implements CliRunner {
  @override
  Future<bool> composeAvailable() async => false;

  @override
  Future<CliResult> capture(
    List<String> args, {
    String? stdin,
    Duration timeout = const Duration(seconds: 30),
  }) => Future.error(
    const DockerException(
      DockerErrorKind.unsupported,
      'Running docker commands is not possible in a browser.',
    ),
  );

  @override
  Stream<String> run(List<String> args, {String? workingDirectory}) =>
      Stream.error(
        const DockerException(
          DockerErrorKind.unsupported,
          'Running docker commands is not possible in a browser.',
        ),
      );
}
