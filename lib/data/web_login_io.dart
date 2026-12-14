import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'web_login.dart';

WebLogin createWebLogin() => DockerWebLogin();

/// Runs `docker login` on a pseudo-terminal (via `script`, since the CLI
/// refuses to start a browser sign-in without one) and reads the code and
/// address it prints. The user opens the address; Docker polls and exits
/// when the sign-in is confirmed.
class DockerWebLogin implements WebLogin {
  DockerWebLogin({
    this.timeout = const Duration(minutes: 10),
    this.environment,
  });

  final Duration timeout;

  /// Extra environment for docker, e.g. a private `DOCKER_CONFIG`.
  final Map<String, String>? environment;

  // The code is only good for a few minutes; stop waiting a bit after that.
  static final _ansi = RegExp(r'\x1B\[[0-9;?]*[ -/]*[@-~]');
  static final _code = RegExp(
    r'confirmation code is:\s*([A-Z0-9]{3,}-[A-Z0-9]{3,})',
  );
  static final _url = RegExp(r'https://login\.docker\.com/\S+');

  @override
  bool get supported => Platform.isLinux;

  @override
  Stream<WebLoginEvent> start() {
    late StreamController<WebLoginEvent> out;
    Process? process;
    Timer? timer;
    var finished = false;

    void done(bool ok, [String? message]) {
      if (finished) return;
      finished = true;
      timer?.cancel();
      out.add(WebLoginDone(ok: ok, message: message));
      out.close();
    }

    Future<void> run() async {
      try {
        process = await Process.start('script', [
          '-qefc',
          'docker login',
          '/dev/null',
        ], environment: environment);
      } on ProcessException {
        done(
          false,
          'Could not start docker. Install the docker command-line tool.',
        );
        return;
      }
      final p = process!;
      var text = '';
      var announced = false;
      p.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen((
        chunk,
      ) {
        text += chunk.replaceAll(_ansi, '');
        if (!announced) {
          final c = _code.firstMatch(text)?.group(1);
          final u = _url.firstMatch(text)?.group(0);
          if (c != null && u != null) {
            announced = true;
            out.add(WebLoginCode(code: c, url: u));
          }
        }
      });
      p.stderr.drain<void>();
      timer = Timer(timeout, () {
        p.kill();
        done(false, 'The sign-in timed out. Try again.');
      });
      final code = await p.exitCode;
      if (finished) return;
      if (code == 0) {
        done(true);
      } else if (!announced) {
        done(
          false,
          'docker could not start a browser sign-in. Update Docker, or use '
          'an access token instead.',
        );
      } else {
        done(false, 'The sign-in was not completed.');
      }
    }

    out = StreamController<WebLoginEvent>(
      onListen: run,
      onCancel: () {
        finished = true;
        timer?.cancel();
        process?.kill();
      },
    );
    return out.stream;
  }
}
