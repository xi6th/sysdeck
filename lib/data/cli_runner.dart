import '../models/endpoint.dart';
import 'cli_runner_stub.dart' if (dart.library.io) 'cli_runner_io.dart' as impl;

/// Runs the `docker` command line for the few things the Engine API cannot
/// do on its own: Compose up/down and building from a local folder.
/// What a finished command printed, kept apart (unlike [CliRunner.run]) so
/// JSON on stdout is not mixed with warnings on stderr.
class CliResult {
  const CliResult(this.exitCode, this.stdout, this.stderr);
  final int exitCode;
  final String stdout;
  final String stderr;
  bool get ok => exitCode == 0;
}

abstract class CliRunner {
  /// Runs `docker [args]` to completion. [stdin] is written to the process
  /// and closed, so secrets never appear in the argument list. Throws a
  /// `DockerException` if docker is missing or [timeout] passes.
  Future<CliResult> capture(
    List<String> args, {
    String? stdin,
    Duration timeout = const Duration(seconds: 30),
  });

  /// Whether `docker compose` can be run here at all.
  Future<bool> composeAvailable();

  /// Output lines (stdout and stderr merged) as they are produced. Completes
  /// normally on exit code 0 and throws a `DockerException` otherwise.
  Stream<String> run(List<String> args, {String? workingDirectory});
}

CliRunner createCliRunner(DockerEndpoint? endpoint) =>
    impl.createCliRunner(endpoint);

/// Compose file paths come from the daemon's host, so they only mean
/// something locally. Remote hosts can still be started and stopped.
bool composeCliSupported(DockerEndpoint? e) =>
    e != null && e.kind == EndpointKind.socket;

/// Builds can target a remote daemon, but TLS needs certificates the CLI
/// would have to be given separately.
bool buildCliSupported(DockerEndpoint? e) => e != null && !e.tls;
