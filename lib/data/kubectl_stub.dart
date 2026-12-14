import 'cli_runner.dart' show CliResult;
import 'kubectl.dart';

Kubectl createKubectl() =>
    (args) async => const CliResult(kubectlNotFound, '', 'Not available here.');
