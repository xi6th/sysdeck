@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:systems/data/docker_api.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/data/docker_transport.dart';
import 'package:systems/models/docker_models.dart';
import 'package:systems/models/endpoint.dart';

/// Real start/kill against the local daemon. Opt-in: needs a pre-created
/// container named by DOCKER_TEST_CONTAINER (it is never created or removed
/// here), so it cannot touch anything else.
void main() {
  final name = Platform.environment['DOCKER_TEST_CONTAINER'];

  test(
    'start then kill a disposable container',
    () async {
      final api = DockerClient(createTransport(const DockerEndpoint.socket()));
      try {
        Future<ContainerSummary> current() async =>
            (await api.listContainers()).firstWhere((c) => c.name == name);

        final id = (await current()).id;
        expect((await current()).state, RunState.created);

        await api.startContainer(id);
        expect((await current()).state, RunState.running);
        // Starting a running container is not an error (Docker answers 304).
        await api.startContainer(id);

        await api.killContainer(id);
        final after = await current();
        expect(after.state, RunState.exited);
        expect(after.exitCode, 137);

        // Killing a stopped container is refused, with Docker's message.
        await expectLater(
          api.killContainer(id),
          throwsA(
            isA<DockerException>().having(
              (e) => e.message,
              'message',
              contains('not running'),
            ),
          ),
        );
        // A container that does not exist is "not found".
        await expectLater(
          api.startContainer('does-not-exist-zz'),
          throwsA(
            isA<DockerException>().having(
              (e) => e.kind,
              'kind',
              DockerErrorKind.notFound,
            ),
          ),
        );
      } finally {
        api.close();
      }
    },
    skip: name == null ? 'set DOCKER_TEST_CONTAINER' : false,
  );
}
