@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:systems/data/docker_api.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/data/docker_transport.dart';
import 'package:systems/models/docker_models.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/models/resources.dart';

/// Opt-in (DOCKER_TEST_MANAGE=1). Exercises create/stop/rename/remove,
/// volumes, networks and pull against the real daemon, using only resources
/// named zz-docker-monitor-*, which it creates and removes itself. The image
/// is removed afterwards only if this test is what pulled it.
void main() {
  final enabled = Platform.environment['DOCKER_TEST_MANAGE'] == '1';
  const image = 'alpine:latest';
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final cname = 'zz-docker-monitor-$stamp';
  final vname = 'zz-docker-monitor-vol-$stamp';
  final nname = 'zz-docker-monitor-net-$stamp';

  test(
    'full lifecycle on disposable resources',
    () async {
      final api = DockerClient(createTransport(const DockerEndpoint.socket()));
      String? containerId;
      var pulledHere = false;
      try {
        final before = await api.listImages();
        final had = before.any((i) => i.tags.contains(image));

        // Pull with progress.
        final updates = await api.pullImage(image).toList();
        expect(updates, isNotEmpty);
        expect(updates.last.done, isTrue);
        pulledHere = !had;

        await api.createVolume(vname);
        await api.createNetwork(nname);
        expect((await api.listVolumes()).any((v) => v.name == vname), isTrue);
        expect((await api.listNetworks()).any((n) => n.name == nname), isTrue);

        containerId = await api.createContainer(
          RunSpec(
            image: image,
            name: cname,
            env: const ['HELLO=world'],
            binds: [VolumeBind(source: vname, target: '/data')],
            command: 'sh -c "echo started; sleep 300"',
            restartPolicy: 'no',
          ),
        );
        await api.startContainer(containerId);

        // Follow the log stream and see the line the container printed.
        final lines = <String>[];
        final sub = api
            .followLogs(containerId, tail: 10)
            .listen((l) => lines.addAll(l.map((e) => e.text)));
        await Future<void>.delayed(const Duration(seconds: 2));
        await sub.cancel();
        expect(lines, contains('started'));

        final detail = await api.inspect(containerId);
        expect(detail.env, contains('HELLO=world'));
        expect(detail.mounts.any((m) => m.source == vname), isTrue);

        await api.pauseContainer(containerId);
        expect((await api.inspect(containerId)).state, RunState.paused);
        await api.unpauseContainer(containerId);
        await api.renameContainer(containerId, '$cname-renamed');
        expect((await api.inspect(containerId)).name, '$cname-renamed');
        await api.restartContainer(containerId, timeoutSeconds: 1);
        await api.stopContainer(containerId, timeoutSeconds: 1);
        expect((await api.inspect(containerId)).state, RunState.exited);

        // The volume is in use until the container goes.
        await expectLater(
          api.removeVolume(vname),
          throwsA(isA<DockerException>()),
        );
        await api.removeContainer(containerId, force: true);
        containerId = null;
        await api.removeVolume(vname);
        await api.removeNetwork(
          (await api.listNetworks()).firstWhere((n) => n.name == nname).id,
        );
        expect((await api.listVolumes()).any((v) => v.name == vname), isFalse);

        final hits = await api.searchImages('alpine');
        expect(hits, isNotEmpty);
      } finally {
        if (containerId != null) {
          await api
              .removeContainer(containerId, force: true)
              .catchError((_) {});
        }
        await api.removeVolume(vname).catchError((_) {});
        for (final n in await api.listNetworks()) {
          if (n.name == nname) await api.removeNetwork(n.id).catchError((_) {});
        }
        if (pulledHere) {
          await api.removeImage(image).catchError((_) {});
        }
        api.close();
      }
    },
    skip: enabled ? false : 'set DOCKER_TEST_MANAGE=1 to run',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
