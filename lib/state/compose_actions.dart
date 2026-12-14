import '../data/cli_runner.dart';
import '../data/docker_exception.dart';
import '../models/docker_models.dart';
import '../models/resources.dart';
import 'monitor_cubit.dart';

/// Whole-project actions. Start/stop/restart go through the Engine API, so
/// they work on remote hosts too; up/down need the compose CLI and the
/// project's files, so they are local-only.
class ComposeActions {
  ComposeActions(this.monitor, {this.cli});

  final MonitorCubit monitor;
  bool? _composeInstalled;

  /// Overridable for tests; otherwise built for the current endpoint.
  CliRunner? cli;

  CliRunner get _runner => cli ?? createCliRunner(monitor.endpoint);

  /// Up/down are offered only for a local daemon with compose installed.
  Future<bool> get cliAvailable async {
    if (!composeCliSupported(monitor.endpoint)) return false;
    return _composeInstalled ??= await _runner.composeAvailable();
  }

  /// Applies [op] to every container in the project it makes sense for.
  /// Keeps going after a failure and reports them all at the end.
  Future<void> projectOp(ComposeProject p, ContainerOp op) async {
    final targets = p.containers.where((c) {
      switch (op) {
        case ContainerOp.start:
          return c.state == RunState.exited || c.state == RunState.created;
        case ContainerOp.stop:
        case ContainerOp.restart:
          return c.state == RunState.running ||
              c.state == RunState.paused ||
              c.state == RunState.restarting ||
              (op == ContainerOp.restart && c.state == RunState.exited);
        default:
          return false;
      }
    }).toList();

    final failures = <String>[];
    for (final c in targets) {
      try {
        await monitor.perform(c.id, op);
      } on DockerException catch (e) {
        failures.add('${c.composeService ?? c.name}: ${e.message}');
      }
    }
    if (failures.isNotEmpty) {
      throw DockerException(
        DockerErrorKind.server,
        '${failures.length} of ${targets.length} failed. ${failures.join('; ')}',
      );
    }
  }

  List<String> _base(ComposeProject p) => [
    'compose',
    '--ansi',
    'never',
    '-p',
    p.name,
    if (p.workingDir != null) ...['--project-directory', p.workingDir!],
    for (final f in p.configFiles) ...['-f', f],
  ];

  /// `docker compose up -d`: creates missing containers and starts them.
  Stream<String> up(ComposeProject p) => _runner.run([..._base(p), 'up', '-d']);

  /// `docker compose down`: stops and removes the project's containers and
  /// networks. Named volumes are kept.
  Stream<String> down(ComposeProject p) => _runner.run([..._base(p), 'down']);
}
