import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:systems/data/cli_runner.dart';
import 'package:systems/data/docker_api.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/data/log_parser.dart';
import 'package:systems/models/docker_models.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/models/resources.dart';
import 'package:systems/state/compose_actions.dart';
import 'package:systems/state/detail_cubit.dart';
import 'package:systems/state/hub_cubit.dart';
import 'package:systems/ui/format.dart';
import 'package:systems/state/monitor_cubit.dart';
import 'package:systems/state/resources_cubit.dart';
import 'package:systems/ui/dialogs/run_dialog.dart';

import 'fakes.dart';

class FakeCli implements CliRunner {
  final List<List<String>> calls = [];
  @override
  Future<bool> composeAvailable() async => true;
  @override
  Future<CliResult> capture(
    List<String> args, {
    String? stdin,
    Duration timeout = const Duration(seconds: 30),
  }) async => const CliResult(0, '', '');
  @override
  Stream<String> run(List<String> args, {String? workingDirectory}) async* {
    calls.add(args);
    yield 'line one';
  }
}

void main() {
  hubTests();
  group('parsing', () {
    test('port bindings', () {
      final p = PortBinding.parse('8080:80/udp')!;
      expect((p.hostPort, p.containerPort, p.protocol), (8080, 80, 'udp'));
      expect(PortBinding.parse('80')!.hostPort, isNull);
      expect(PortBinding.parse('0'), isNull);
      expect(PortBinding.parse('99999:80'), isNull);
      expect(PortBinding.parse('web:80'), isNull);
      expect(PortBinding.parse('127.0.0.1:80:80'), isNull);
    });

    test('volume binds', () {
      final v = VolumeBind.parse('data:/var/lib/x:ro')!;
      expect((v.source, v.target, v.readOnly), ('data', '/var/lib/x', true));
      expect(VolumeBind.parse('/srv:/app')!.readOnly, isFalse);
      expect(VolumeBind.parse('data'), isNull);
      expect(VolumeBind.parse('data:relative'), isNull);
      expect(VolumeBind.parse('a:/b:zz'), isNull);
    });

    test('command splitting honours quotes', () {
      expect(RunSpec.splitCommand('sh -c "echo hi there"'), [
        'sh',
        '-c',
        'echo hi there',
      ]);
      expect(RunSpec.splitCommand("  a   'b c' d "), ['a', 'b c', 'd']);
      expect(RunSpec.splitCommand(''), isEmpty);
    });

    test('create body', () {
      final body = const RunSpec(
        image: 'nginx',
        ports: [PortBinding(hostPort: 8080, containerPort: 80)],
        env: ['A=1'],
        binds: [VolumeBind(source: 'v', target: '/d')],
        restartPolicy: 'always',
        command: 'nginx -g "daemon off;"',
      ).toCreateBody();
      expect(body['Image'], 'nginx');
      expect(body['Env'], ['A=1']);
      expect(body['Cmd'], ['nginx', '-g', 'daemon off;']);
      expect(body['ExposedPorts'], {'80/tcp': {}});
      final host = body['HostConfig'] as Map;
      expect(host['PortBindings'], {
        '80/tcp': [
          {'HostPort': '8080'},
        ],
      });
      expect(host['Binds'], ['v:/d']);
      expect(host['RestartPolicy'], {'Name': 'always'});
    });

    test('image, volume, network and hub json', () {
      final i = DockerImage.fromJson({
        'Id': 'sha256:${'c' * 64}',
        'RepoTags': ['<none>:<none>'],
        'Size': 10,
        'Created': 1700000000,
        'Containers': -1,
      });
      expect(i.dangling, isTrue);
      expect(i.shortId, 'c' * 12);

      final v = DockerVolume.fromJson({
        'Name': 'pg',
        'Labels': {'com.docker.compose.project': 'shop'},
        'UsageData': {'Size': -1, 'RefCount': 2},
      });
      expect(v.composeProject, 'shop');
      expect(v.size, isNull);
      expect(v.refCount, 2);

      final n = DockerNetwork.fromJson({
        'Id': 'n',
        'Name': 'bridge',
        'IPAM': {
          'Config': [
            {'Subnet': '172.17.0.0/16'},
          ],
        },
      });
      expect((n.builtIn, n.subnet), (true, '172.17.0.0/16'));

      final h = HubResult.fromJson({
        'name': 'nginx',
        'description': 'web',
        'star_count': 5,
        'is_official': true,
      });
      expect((h.stars, h.official), (5, true));
    });

    test('image references', () {
      expect(DockerClient.splitReference('nginx'), ('nginx', 'latest'));
      expect(DockerClient.splitReference('nginx:1.27'), ('nginx', '1.27'));
      expect(DockerClient.splitReference('localhost:5000/app'), (
        'localhost:5000/app',
        'latest',
      ));
      expect(DockerClient.splitReference('localhost:5000/app:2'), (
        'localhost:5000/app',
        '2',
      ));
      expect(DockerClient.splitReference('a/b@sha256:abc'), (
        'a/b@sha256:abc',
        null,
      ));
    });

    test('compose grouping', () {
      final projects = ComposeProject.group([
        container('b1', project: 'zeta', service: 'web'),
        container('a2', project: 'alpha', service: 'db'),
        container('a1', project: 'alpha', service: 'api'),
        container('solo'),
      ]);
      expect(projects.map((p) => p.name), ['alpha', 'zeta']);
      expect(projects.first.containers.map((c) => c.composeService), [
        'api',
        'db',
      ]);
    });

    test('log stream decoder handles frames split across chunks', () {
      Uint8List frame(int stream, String text) {
        final body = utf8.encode(text);
        final h = ByteData(8)
          ..setUint8(0, stream)
          ..setUint32(4, body.length);
        return Uint8List.fromList([...h.buffer.asUint8List(), ...body]);
      }

      final bytes = Uint8List.fromList([
        ...frame(1, 'hello\n'),
        ...frame(2, 'oops\n'),
      ]);
      final d = LogStreamDecoder(tty: false);
      final cut = 11; // mid-way through the first payload
      final first = d.add(Uint8List.sublistView(bytes, 0, cut));
      expect(first, isEmpty);
      final rest = d.add(Uint8List.sublistView(bytes, cut));
      expect(rest.map((l) => l.text), ['hello', 'oops']);
      expect(rest.last.stream, LogStream.stderr);
    });

    test('tty logs carry a partial last line', () {
      final d = LogStreamDecoder(tty: true);
      expect(
        d.add(Uint8List.fromList(utf8.encode('one\ntw'))).map((l) => l.text),
        ['one'],
      );
      expect(d.add(Uint8List.fromList(utf8.encode('o\n'))).map((l) => l.text), [
        'two',
      ]);
    });
  });

  group('run form', () {
    test('valid input becomes a spec', () {
      final (spec, errors) = RunForm(
        image: ' redis:7 ',
        name: 'cache',
        ports: '6379:6379\n\n',
        env: 'A=1',
        volumes: 'data:/data',
        command: 'redis-server',
        restart: 'always',
      ).build();
      expect(errors, isEmpty);
      expect(spec!.image, 'redis:7');
      expect(spec.name, 'cache');
      expect(spec.ports.single.hostPort, 6379);
      expect(spec.restartPolicy, 'always');
    });

    test('problems are reported per field', () {
      final (spec, errors) = RunForm(
        image: '',
        name: '-bad',
        ports: 'x',
        env: 'novalue',
        volumes: 'a',
      ).build();
      expect(spec, isNull);
      expect(
        errors.keys,
        containsAll(['image', 'name', 'ports', 'env', 'volumes']),
      );
    });
  });

  group('controllers', () {
    late FakeDockerApi api;
    late MonitorCubit monitor;
    late ResourcesCubit res;

    setUp(() async {
      api = FakeDockerApi([
        container(
          'db',
          image: 'nginx:1.27',
          imageId: 'sha256:${'a' * 64}',
          networks: ['shop_default'],
          project: 'shop',
          service: 'db',
        ),
        container(
          'web',
          state: RunState.exited,
          status: 'Exited (0) 1h ago',
          exitCode: 0,
          project: 'shop',
          service: 'web',
        ),
        container('cache', project: 'shop', service: 'cache'),
      ]);
      monitor = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(seconds: 30),
      );
      res = ResourcesCubit(monitor, cli: FakeCli());
      await monitor.connect(const DockerEndpoint.socket());
      await Future<void>.delayed(Duration.zero);
    });

    tearDown(() {
      res.close();
      monitor.close();
    });

    test('lists load by themselves once the host answers', () {
      expect(
        res.imagesLoaded && res.volumesLoaded && res.networksLoaded,
        isTrue,
      );
      expect(res.images, hasLength(2));
      expect(res.usedImageIds, {'sha256:${'a' * 64}'});
      expect(res.containersUsingNetwork(res.networks.last), 1);
    });

    test('removing, pruning and creating refresh the list', () async {
      final dangling = res.images.firstWhere((i) => i.dangling);
      await res.removeImage(dangling, force: true);
      expect(api.actions, contains('rmi:${dangling.id}:force=true'));
      expect(res.images, hasLength(1));

      await res.createVolume('fresh');
      expect(res.volumes.map((v) => v.name), contains('fresh'));
      final pr = await res.pruneVolumes();
      expect(pr.removed, 2); // scratch (0 refs) and fresh (0 refs)
      expect(res.volumes.map((v) => v.name), ['pgdata']);

      await res.createNetwork('backend');
      expect(res.networks.map((n) => n.name), contains('backend'));
    });

    test('a refusal surfaces and the list still refreshes', () async {
      api.failRemove = const DockerException(DockerErrorKind.server, 'in use');
      await expectLater(
        res.removeVolume(res.volumes.first),
        throwsA(isA<DockerException>()),
      );
      expect(res.volumes, hasLength(2));
      expect(res.isBusy('volume:pgdata'), isFalse);
    });

    test('pull streams progress and refreshes', () async {
      final updates = await res.pullImage('alpine').toList();
      expect(updates.last.done, isTrue);
      expect(api.pulled, contains('alpine'));
    });

    test('build runs docker build through the cli', () async {
      final cli = FakeCli();
      final r = ResourcesCubit(monitor, cli: cli);
      final lines = await r.buildImage('/src/app', 'app:1').toList();
      expect(lines, ['line one']);
      expect(cli.calls.single, [
        'build',
        '--progress',
        'plain',
        '-t',
        'app:1',
        '/src/app',
      ]);
      r.close();
    });

    test('runContainer pulls when the image is missing, then starts', () async {
      final seen = <String>[];
      final id = await monitor.runContainer(
        const RunSpec(image: 'alpine', name: 'tmp'),
        onPull: (u) => seen.add(u.status),
      );
      expect(seen, isNotEmpty);
      expect(api.pulled, contains('alpine'));
      expect(api.actions, contains('start:$id'));
    });

    test(
      'compose start/stop only touch containers it makes sense for',
      () async {
        final project = ComposeProject.group(monitor.containers).single;
        final actions = ComposeActions(monitor, cli: FakeCli());
        await actions.projectOp(project, ContainerOp.start);
        expect(api.actions.where((a) => a.startsWith('start:')), hasLength(1));
        api.actions.clear();
        await actions.projectOp(
          ComposeProject.group(monitor.containers).single,
          ContainerOp.stop,
        );
        expect(api.actions.where((a) => a.startsWith('stop:')), hasLength(3));
      },
    );

    test('compose reports every failure but keeps going', () async {
      api.actionFails = const DockerException(DockerErrorKind.server, 'nope');
      final project = ComposeProject.group(monitor.containers).single;
      final actions = ComposeActions(monitor, cli: FakeCli());
      await expectLater(
        actions.projectOp(project, ContainerOp.stop),
        throwsA(
          isA<DockerException>().having(
            (e) => e.message,
            'message',
            contains('2 of 2 failed'),
          ),
        ),
      );
    });

    test('compose up/down pass project, directory and files', () async {
      final cli = FakeCli();
      final actions = ComposeActions(monitor, cli: cli);
      const p = ComposeProject(
        name: 'shop',
        workingDir: '/srv/shop',
        configFiles: ['/srv/shop/compose.yml'],
        containers: [],
      );
      await actions.up(p).drain<void>();
      await actions.down(p).drain<void>();
      expect(cli.calls.first, [
        'compose',
        '--ansi',
        'never',
        '-p',
        'shop',
        '--project-directory',
        '/srv/shop',
        '-f',
        '/srv/shop/compose.yml',
        'up',
        '-d',
      ]);
      expect(cli.calls.last.last, 'down');
    });
  });

  group('detail logs', () {
    test('streams lines, keeps them capped, and stops on dispose', () async {
      final api = FakeDockerApi([container('db')]);
      final d = DetailCubit(
        api: api,
        id: api.containers.first.id,
        interval: const Duration(seconds: 30),
        flushEvery: const Duration(milliseconds: 1),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(d.logs.map((l) => l.text), [
        'listening on :80',
        'upstream timed out',
      ]);
      expect(d.logsLoaded, isTrue);
      d.close();
    });

    test('a stopped container is read once instead of followed', () async {
      final api = FakeDockerApi([
        container(
          'db',
          state: RunState.exited,
          status: 'Exited (0) 1h ago',
          exitCode: 0,
        ),
      ]);
      final d = DetailCubit(
        api: api,
        id: api.containers.first.id,
        interval: const Duration(seconds: 30),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(d.streaming, isFalse);
      expect(d.logs, hasLength(2));
      d.close();
    });
  });

  group('registry login', () {
    test('credentials only apply to their own registry', () {
      const hub = RegistryAuth(username: 'u', password: 'p');
      expect(hub.isHub, isTrue);
      expect(hub.appliesTo('nginx'), isTrue);
      expect(hub.appliesTo('library/nginx:1'), isTrue);
      expect(hub.appliesTo('ghcr.io/org/app'), isFalse);
      expect(hub.appliesTo('localhost:5000/app'), isFalse);
      const ghcr = RegistryAuth(
        username: 'u',
        password: 'p',
        serverAddress: 'ghcr.io',
      );
      expect(ghcr.appliesTo('ghcr.io/org/app:2'), isTrue);
      expect(ghcr.appliesTo('nginx'), isFalse);
    });

    test('header is base64url JSON the daemon can decode', () {
      const a = RegistryAuth(username: 'me', password: 'pw?>');
      final j = jsonDecode(utf8.decode(base64Url.decode(a.headerValue)));
      expect(j, {
        'username': 'me',
        'password': 'pw?>',
        'serveraddress': RegistryAuth.hubAddress,
      });
      expect(a.withoutSecret().password, isEmpty);
    });

    test('monitor verifies, keeps the login, and survives reconnect', () async {
      final api = FakeDockerApi([container('db')]);
      final m = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(seconds: 30),
      );
      await m.connect(const DockerEndpoint.socket());
      const auth = RegistryAuth(username: 'me', password: 'pw');
      await m.loginRegistry(auth);
      expect(api.loggedIn?.username, 'me');
      expect(m.registryUser?.username, 'me');
      expect(m.registryUser?.password, isEmpty);
      expect(api.registryAuth, isNotNull);

      await m.connect(const DockerEndpoint.socket());
      expect(api.registryAuth?.username, 'me');

      m.logoutRegistry();
      expect(m.registryUser, isNull);
      expect(api.registryAuth, isNull);
      m.close();
    });

    test('a refusal is thrown and nothing is kept', () async {
      final api = FakeDockerApi([container('db')])
        ..loginFails = const DockerException(
          DockerErrorKind.server,
          'unauthorized',
        );
      final m = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(seconds: 30),
      );
      await m.connect(const DockerEndpoint.socket());
      await expectLater(
        m.loginRegistry(const RegistryAuth(username: 'a', password: 'b')),
        throwsA(isA<DockerException>()),
      );
      expect(m.registryUser, isNull);
      m.close();
    });
  });
}

void hubTests() {
  group('hub repos', () {
    test('parses a Hub repository and builds the pull reference', () {
      final official = HubRepo.fromJson({
        'namespace': 'library',
        'name': 'redis',
        'description': null,
        'star_count': 13000,
        'pull_count': 9999,
        'last_updated': '2026-02-03T04:05:06.000000Z',
        'is_private': false,
      });
      expect(official.official, isTrue);
      expect(official.reference, 'redis');
      expect(official.description, '');
      expect(official.updated?.year, 2026);
      final own = HubRepo.fromJson({
        'namespace': 'me',
        'name': 'api',
        'is_private': true,
        'last_updated': 'garbage',
      });
      expect(own.reference, 'me/api');
      expect(own.isPrivate, isTrue);
      expect(own.updated, isNull);
    });

    test(
      'controller follows the signed-in account and a picked namespace',
      () async {
        final api = FakeDockerApi([container('web')]);
        final hub = FakeHubApi();
        final monitor = MonitorCubit(
          apiFactory: (_) => api,
          interval: const Duration(seconds: 30),
        );
        final c = HubCubit(monitor, api: hub);
        addTearDown(() {
          c.close();
          monitor.close();
        });
        await monitor.connect(const DockerEndpoint.socket());

        await c.refresh();
        expect(c.namespace, 'library');
        expect(c.repos.single.name, 'nginx');

        await monitor.loginRegistry(
          const RegistryAuth(username: 'Me', password: 'pw'),
        );
        await Future<void>.delayed(Duration.zero);
        expect(c.namespace, 'me');
        expect(c.isOwn, isTrue);
        expect(c.repos.map((r) => r.reference), ['me/api', 'me/secret']);
        expect(c.repos.last.isPrivate, isTrue);
        // The login went along for the account's own namespace only.
        expect(hub.authsSeen, [null, 'Me']);

        await c.setNamespace('nobody');
        expect(c.error?.kind, DockerErrorKind.notFound);
        // The previous list is not shown under the wrong name.
        expect(c.repos, isEmpty);

        await c.resetNamespace();
        expect(c.error, isNull);
        expect(c.namespace, 'me');
      },
    );

    test('counts are compact', () {
      expect(formatCount(950), '950');
      expect(formatCount(7780), '7.8K');
      expect(formatCount(1187829416), '1.2B');
      expect(formatCount(250000), '250K');
    });
  });
}
