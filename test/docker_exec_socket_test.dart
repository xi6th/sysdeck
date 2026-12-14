@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:systems/data/docker_api.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/data/docker_transport.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/models/resources.dart';

/// Opt-in (DOCKER_TEST_MANAGE=1). Opens a real exec session on a throwaway
/// container named zz-docker-monitor-exec-*, which it creates from the
/// already-present alpine image and removes itself. Nothing else is touched.
void main() {
  final enabled = Platform.environment['DOCKER_TEST_MANAGE'] == '1';
  const image = 'alpine:latest';
  final name =
      'zz-docker-monitor-exec-${DateTime.now().millisecondsSinceEpoch}';

  test(
    'interactive shell: typed commands run, resize applies, exit code comes back',
    () async {
      final api = DockerClient(createTransport(const DockerEndpoint.socket()));
      String? id;
      try {
        id = await api.createContainer(
          RunSpec(image: image, name: name, command: 'sleep 120'),
        );
        await api.startContainer(id);

        final session = await api.startExec(id, cols: 100, rows: 30);
        final out = StringBuffer();
        final done = Completer<void>();
        session.output.listen(
          (c) => out.write(utf8.decode(c, allowMalformed: true)),
          onDone: done.complete,
        );

        // A pseudo-terminal: stty reports the size we asked for, and the
        // shell echoes what is typed.
        session.write(utf8.encode('stty size\n'));
        await _until(() => out.toString().contains('30 100'));
        await session.resize(80, 24);
        session.write(utf8.encode('stty size; echo marker-\$((6*7))\n'));
        await _until(() => out.toString().contains('marker-42'));
        expect(out.toString(), contains('24 80'));

        // The shell is alpine's plain sh (no bash there); leave with a code.
        session.write(utf8.encode('exit 5\n'));
        await done.future.timeout(const Duration(seconds: 10));
        expect(await session.exitCode(), 5);
        await session.close();

        // A command that does not exist is a clear failure, not a hang.
        final bad = api.startExec(id, command: const ['/no/such/binary']);
        // Docker may refuse at start, or start and end at once; either way
        // it must resolve quickly.
        try {
          final s = await bad.timeout(const Duration(seconds: 10));
          await s.output.drain<void>().timeout(const Duration(seconds: 10));
          expect(await s.exitCode(), isNot(0));
        } on DockerException catch (e) {
          expect(e.message, isNotEmpty);
        }
      } finally {
        if (id != null) {
          try {
            await api.removeContainer(id, force: true);
          } on DockerException {
            // Already gone.
          }
        }
        api.close();
      }
    },
    skip: enabled ? false : 'set DOCKER_TEST_MANAGE=1',
    timeout: const Timeout(Duration(seconds: 90)),
  );

  test(
    'a stopped container refuses exec with the daemon\'s message',
    () async {
      final api = DockerClient(createTransport(const DockerEndpoint.socket()));
      String? id;
      try {
        id = await api.createContainer(
          RunSpec(image: image, name: '$name-stopped', command: 'true'),
        );
        await expectLater(
          api.startExec(id),
          throwsA(
            isA<DockerException>().having(
              (e) => e.message.toLowerCase(),
              'message',
              contains('not running'),
            ),
          ),
        );
      } finally {
        if (id != null) await api.removeContainer(id, force: true);
        api.close();
      }
    },
    skip: enabled ? false : 'set DOCKER_TEST_MANAGE=1',
  );
}

Future<void> _until(bool Function() ok) async {
  final end = DateTime.now().add(const Duration(seconds: 10));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting for output');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}
