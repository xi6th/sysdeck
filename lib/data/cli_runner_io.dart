import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/endpoint.dart';
import 'cli_runner.dart';
import 'docker_exception.dart';

CliRunner createCliRunner(DockerEndpoint? endpoint) => _IoCliRunner(endpoint);

class _IoCliRunner implements CliRunner {
  _IoCliRunner(this.endpoint);
  final DockerEndpoint? endpoint;

  /// Point the CLI at the same daemon the app is watching.
  Map<String, String> get _env {
    final e = endpoint;
    if (e == null) return const {};
    return {
      'DOCKER_HOST': e.kind == EndpointKind.socket
          ? 'unix://${e.socketPath}'
          : 'tcp://${e.host}:${e.port}',
    };
  }

  @override
  Future<bool> composeAvailable() async {
    try {
      final r = await Process.run('docker', [
        'compose',
        'version',
      ], environment: _env);
      return r.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  @override
  Future<CliResult> capture(
    List<String> args, {
    String? stdin,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final Process process;
    try {
      process = await Process.start('docker', args, environment: _env);
    } on ProcessException {
      throw const DockerException(
        DockerErrorKind.unsupported,
        'The docker command-line tool was not found.',
        hint: 'Install the docker CLI and make sure it is on your PATH.',
      );
    }
    final out = utf8.decodeStream(process.stdout);
    final err = utf8.decodeStream(process.stderr);
    try {
      if (stdin != null) process.stdin.write(stdin);
      await process.stdin.close();
    } on SocketException {
      // The command exited before reading its input; its exit code says why.
    }
    try {
      final code = await process.exitCode.timeout(timeout);
      return CliResult(code, await out, await err);
    } on TimeoutException {
      process.kill();
      throw DockerException(
        DockerErrorKind.timeout,
        'docker ${args.take(3).join(' ')} did not finish in '
        '${timeout.inSeconds} s.',
      );
    }
  }

  @override
  Stream<String> run(List<String> args, {String? workingDirectory}) {
    late StreamController<String> out;
    Process? process;
    out = StreamController<String>(
      onListen: () async {
        try {
          process = await Process.start(
            'docker',
            args,
            workingDirectory: workingDirectory,
            environment: _env,
          );
          Stream<String> lines(Stream<List<int>> s) =>
              utf8.decoder.bind(s).transform(const LineSplitter());
          final done = Future.wait([
            lines(process!.stdout).forEach(out.add),
            lines(process!.stderr).forEach(out.add),
          ]);
          final code = await process!.exitCode;
          await done;
          if (code != 0) {
            out.addError(
              DockerException(
                DockerErrorKind.server,
                'docker ${args.take(2).join(' ')} exited with code $code.',
              ),
            );
          }
        } on ProcessException {
          out.addError(
            const DockerException(
              DockerErrorKind.unsupported,
              'The docker command-line tool was not found.',
              hint:
                  'Install docker-ce-cli (and the compose plugin) and make '
                  'sure `docker` is on your PATH.',
            ),
          );
        } finally {
          await out.close();
        }
      },
      // Closing the dialog while a command runs stops it.
      onCancel: () => process?.kill(),
    );
    return out.stream;
  }
}
