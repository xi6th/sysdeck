import 'dart:async';
import 'dart:io';

import 'cli_runner.dart' show CliResult;
import 'kubectl.dart';

Kubectl createKubectl() => (args) async {
  try {
    return await Process.run('kubectl', args)
        .then((r) => CliResult(r.exitCode, '${r.stdout}', '${r.stderr}'))
        .timeout(const Duration(seconds: 12));
  } on ProcessException {
    return const CliResult(kubectlNotFound, '', 'kubectl was not found.');
  } on TimeoutException {
    return const CliResult(kubectlTimedOut, '', 'kubectl did not answer.');
  }
};
