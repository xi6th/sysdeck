@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:systems/data/docker_api.dart';
import 'package:systems/data/docker_transport.dart';
import 'package:systems/models/endpoint.dart';

/// Talks to the real local daemon. Skipped when there is no readable socket,
/// so it never fails on machines without Docker.
void main() {
  final socket = File(DockerEndpoint.defaultSocketPath);
  final available =
      socket.existsSync() &&
      FileSystemEntity.typeSync(socket.path) ==
          FileSystemEntityType.unixDomainSock;

  test(
    'lists containers, reads stats and logs from the local daemon',
    () async {
      final api = DockerClient(createTransport(const DockerEndpoint.socket()));
      try {
        final info = await api.info();
        expect(info.cpuCount, greaterThan(0));
        expect(info.memoryBytes, greaterThan(0));
        // ignore: avoid_print
        print(
          'host=${info.name} docker=${info.serverVersion} cpus=${info.cpuCount}',
        );

        final list = await api.listContainers();
        for (final c in list) {
          // ignore: avoid_print
          print(
            '  ${c.shortId} ${c.name.padRight(24)} ${c.state.name.padRight(9)} '
            'health=${c.health.name} ports=${c.ports.map((p) => p.label).join(",")} | ${c.status}',
          );
        }
        final running = list.where((c) => c.isRunning).toList();
        for (final c in running) {
          final a = await api.stats(c.id);
          await Future<void>.delayed(const Duration(seconds: 1));
          final b = await api.stats(c.id);
          expect(a, isNotNull);
          expect(b, isNotNull);
          expect(b!.memUsed, greaterThan(0));
          final detail = await api.inspect(c.id);
          final logs = await api.logs(c.id, tail: 5, tty: detail.tty);
          // ignore: avoid_print
          print(
            '  ${c.name}: mem=${b.memUsed} limit=${b.memLimit} net=${b.netRx}/${b.netTx} '
            'pids=${b.pids} tty=${detail.tty} restarts=${detail.restartCount} logLines=${logs.length}',
          );
        }
      } finally {
        api.close();
      }
    },
    skip: available ? false : 'no local Docker socket',
  );

  test(
    'reads images, volumes and networks from the local daemon',
    () async {
      final api = DockerClient(createTransport(const DockerEndpoint.socket()));
      try {
        final images = await api.listImages();
        final volumes = await api.listVolumes();
        final networks = await api.listNetworks();
        // ignore: avoid_print
        print(
          'images=${images.length} volumes=${volumes.length} networks=${networks.length}',
        );
        expect(networks.any((n) => n.name == 'bridge' && n.builtIn), isTrue);
        for (final i in images) {
          expect(i.id, startsWith('sha256:'));
          expect(i.size, greaterThanOrEqualTo(0));
        }
        for (final v in volumes) {
          expect(v.name, isNotEmpty);
        }
      } finally {
        api.close();
      }
    },
    skip: available ? false : 'no local Docker socket',
  );
}
