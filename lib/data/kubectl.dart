import 'cli_runner.dart' show CliResult;
import 'kubectl_stub.dart' if (dart.library.io) 'kubectl_io.dart' as impl;

/// Runs `kubectl [args]` to completion. A missing binary or a timeout comes
/// back as a non-zero [CliResult] (127 and 124) rather than an exception.
typedef Kubectl = Future<CliResult> Function(List<String> args);

const kubectlNotFound = 127;
const kubectlTimedOut = 124;

Kubectl createKubectl() => impl.createKubectl();
