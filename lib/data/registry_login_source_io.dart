import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/resources.dart';
import 'registry_login_source.dart';

RegistryLoginSource createRegistryLoginSource() => DockerConfigLogin();

/// Reads `~/.docker/config.json` the way the Docker CLI does: an inline
/// `auth` entry, or a credential helper (`credsStore` / `credHelpers`) that
/// is asked for the Hub login. Nothing is written back and nothing is kept
/// beyond the returned value.
class DockerConfigLogin implements RegistryLoginSource {
  DockerConfigLogin({this.configFile, this.helperTimeout = _timeout});

  final File? configFile;
  final Duration helperTimeout;

  static const _timeout = Duration(seconds: 5);

  File get _file {
    final given = configFile;
    if (given != null) return given;
    final env = Platform.environment;
    final dir =
        env['DOCKER_CONFIG'] ??
        '${env['HOME'] ?? env['USERPROFILE'] ?? ''}${Platform.pathSeparator}.docker';
    return File('$dir${Platform.pathSeparator}config.json');
  }

  @override
  Future<RegistryAuth?> read() async {
    try {
      final file = _file;
      if (!await file.exists()) return null;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return null;

      final helpers = json['credHelpers'];
      final store = json['credsStore'];
      String? helper;
      if (helpers is Map) {
        for (final e in helpers.entries) {
          if (registryHost('${e.key}') == 'docker.io') helper = '${e.value}';
        }
      }
      helper ??= store is String && store.isNotEmpty ? store : null;

      // An inline entry wins: it is what the CLI itself would use.
      final auths = json['auths'];
      if (auths is Map) {
        for (final e in auths.entries) {
          final key = '${e.key}';
          // The CLI also keeps OAuth bookkeeping as '…/access-token' keys.
          if (key.endsWith('-token')) continue;
          if (registryHost(key) != 'docker.io') continue;
          final entry = e.value;
          if (entry is Map && entry['auth'] is String) {
            final decoded = utf8.decode(base64.decode(entry['auth'] as String));
            final i = decoded.indexOf(':');
            if (i > 0) {
              return RegistryAuth(
                username: decoded.substring(0, i),
                password: decoded.substring(i + 1),
              );
            }
          }
        }
      }
      return helper == null ? null : await _fromHelper(helper);
    } on Object {
      return null;
    }
  }

  Future<RegistryAuth?> _fromHelper(String helper) async {
    // Only a plain helper name: it becomes part of a program name.
    if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(helper)) return null;
    final Process p;
    try {
      p = await Process.start('docker-credential-$helper', ['get']);
    } on ProcessException {
      return null;
    }
    try {
      p.stdin.write(RegistryAuth.hubAddress);
      await p.stdin.close();
      final out = await utf8.decodeStream(p.stdout).timeout(helperTimeout);
      p.stderr.drain<void>();
      if (await p.exitCode.timeout(helperTimeout) != 0) return null;
      final json = jsonDecode(out);
      if (json is! Map) return null;
      final user = json['Username'];
      final secret = json['Secret'];
      // '<token>' marks an identity token, which cannot be used as a password.
      if (user is! String || user.isEmpty || user == '<token>') return null;
      if (secret is! String || secret.isEmpty) return null;
      return RegistryAuth(username: user, password: secret);
    } on Object {
      p.kill();
      return null;
    }
  }
}
