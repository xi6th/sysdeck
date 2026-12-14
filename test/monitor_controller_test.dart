import 'package:flutter_test/flutter_test.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/models/docker_models.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/state/monitor_cubit.dart';

import 'fakes.dart';

void main() {
  const endpoint = DockerEndpoint.socket();
  late FakeDockerApi api;

  MonitorCubit make() => MonitorCubit(
    apiFactory: (_) => api,
    interval: const Duration(milliseconds: 10),
    maxBackoff: const Duration(milliseconds: 40),
  );

  setUp(() {
    api = FakeDockerApi([
      container('db', status: 'Up 2 days'),
      container(
        'api',
        health: Health.unhealthy,
        status: 'Up 1 hour (unhealthy)',
      ),
      container(
        'worker',
        state: RunState.exited,
        status: 'Exited (0) 1 hour ago',
        exitCode: 0,
      ),
      container(
        'cron',
        state: RunState.exited,
        status: 'Exited (137) 5 minutes ago',
        exitCode: 137,
      ),
    ]);
  });

  test('connects, then lists problems first and counts fleet state', () async {
    final m = make();
    await m.connect(endpoint);
    expect(m.link, LinkState.live);
    expect(m.host?.name, 'build-box');
    expect(m.containers.map((c) => c.name), ['api', 'cron', 'db', 'worker']);
    expect(m.runningCount, 2);
    expect(m.attentionCount, 2);
    expect(m.stoppedCount, 2);
    m.close();
  });

  test(
    'builds metric history across polls and drops removed containers',
    () async {
      final m = make();
      await m.connect(endpoint);
      // First sample has no previous counters, so no point yet.
      expect(m.seriesFor(api.containers.first.id)?.latest, isNull);

      await m.refresh();
      final db = api.containers.firstWhere((c) => c.name == 'db');
      final point = m.seriesFor(db.id)!.latest!;
      expect(point.cpuPercent, greaterThan(0));
      expect(point.memUsed, 256 * 1024 * 1024);
      expect(m.totalMemBytes, greaterThan(0));

      api.containers = api.containers.where((c) => c.name != 'db').toList();
      await m.refresh();
      expect(m.seriesFor(db.id), isNull);
      m.close();
    },
  );

  test(
    'keeps stale data on failure and recovers when Docker returns',
    () async {
      final m = make();
      await m.connect(endpoint);
      api.failWith = const DockerException(DockerErrorKind.timeout, 'slow');
      await m.refresh();
      expect(m.link, LinkState.error);
      expect(m.hasData, isTrue);
      expect(m.containers, isNotEmpty);
      expect(m.error?.kind, DockerErrorKind.timeout);

      api.failWith = null;
      await m.refresh();
      expect(m.link, LinkState.live);
      expect(m.error, isNull);
      m.close();
    },
  );

  test('reports an error with no data when the first connect fails', () async {
    api.failWith = const DockerException(
      DockerErrorKind.permissionDenied,
      'Permission denied',
      hint: 'join the docker group',
    );
    final m = make();
    await m.connect(endpoint);
    expect(m.link, LinkState.error);
    expect(m.hasData, isFalse);
    m.close();
  });

  group('container events', () {
    DockerEvent ev(String action, {String type = 'container'}) => DockerEvent(
      type: type,
      action: action,
      id: 'x',
      time: DateTime(2026, 1, 1),
    );

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 60));

    test('a state-changing event refreshes the list right away', () async {
      final m = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(seconds: 30), // so only events can refresh
        eventDebounce: const Duration(milliseconds: 5),
      );
      await m.connect(endpoint);
      expect(api.eventSubscriptions, 1);
      final before = api.polls;

      api.containers = [...api.containers, container('fresh')];
      api.events.add(ev('start'));
      await settle();
      expect(api.polls, greaterThan(before));
      expect(m.containers.map((c) => c.name), contains('fresh'));
      m.close();
    });

    test('exec and resize noise does not trigger a refresh', () async {
      final m = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(seconds: 30),
        eventDebounce: const Duration(milliseconds: 5),
      );
      await m.connect(endpoint);
      final before = api.polls;
      api.events
        ..add(ev('exec_start'))
        ..add(ev('resize'))
        ..add(ev('create', type: 'network'));
      await settle();
      expect(api.polls, before);
      m.close();
    });

    test('a burst of events becomes one refresh', () async {
      final m = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(seconds: 30),
        eventDebounce: const Duration(milliseconds: 20),
      );
      await m.connect(endpoint);
      final before = api.polls;
      for (var i = 0; i < 10; i++) {
        api.events.add(ev('die'));
      }
      await settle();
      await settle();
      expect(api.polls - before, 1);
      m.close();
    });

    test('reconnects after the stream drops', () async {
      final m = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(seconds: 30),
        backoffBase: const Duration(milliseconds: 5),
        maxBackoff: const Duration(milliseconds: 20),
      );
      await m.connect(endpoint);
      expect(api.eventSubscriptions, 1);
      api.events.addError(
        const DockerException(DockerErrorKind.unreachable, 'dropped'),
      );
      await settle();
      expect(api.eventSubscriptions, 2);
      m.close();
    });

    test('stops following events when disposed', () async {
      final m = MonitorCubit(
        apiFactory: (_) => api,
        interval: const Duration(seconds: 30),
      );
      await m.connect(endpoint);
      expect(api.events.hasListener, isTrue);
      m.close();
      expect(api.events.hasListener, isFalse);
    });
  });

  test('retry delay doubles from 2 s and caps at 30 s by default', () {
    final m = MonitorCubit(apiFactory: (_) => api);
    expect(m.backoffBase, const Duration(seconds: 2));
    expect(m.maxBackoff, const Duration(seconds: 30));
    m.close();
  });

  test('filters by state and searches name, image and ports', () async {
    api.containers.add(
      container(
        'proxy',
        image: 'traefik:v3',
        ports: const [
          PortMapping(privatePort: 80, publicPort: 8080, type: 'tcp'),
        ],
      ),
    );
    final m = make();
    await m.connect(endpoint);
    expect(m.filtered(ContainerFilter.attention, '').map((c) => c.name), [
      'api',
      'cron',
    ]);
    expect(m.filtered(ContainerFilter.stopped, '').length, 2);
    expect(m.filtered(ContainerFilter.all, 'TRAEFIK').single.name, 'proxy');
    expect(m.filtered(ContainerFilter.all, '8080').single.name, 'proxy');
    expect(m.filtered(ContainerFilter.running, 'zzz'), isEmpty);
    m.close();
  });

  test(
    'switching endpoints closes the old connection and clears data',
    () async {
      final m = make();
      await m.connect(endpoint);
      final old = api;
      api = FakeDockerApi([container('other')]);
      await m.connect(const DockerEndpoint.tcp(host: 'box.lan'));
      expect(old.closed, isTrue);
      expect(m.containers.map((c) => c.name), ['other']);
      m.close();
    },
  );

  test('polls on its own timer until disposed', () async {
    final m = make();
    await m.connect(endpoint);
    final before = api.polls;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(api.polls, greaterThan(before));
    m.close();
    final after = api.polls;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(api.polls, after);
  });

  group('actions', () {
    test(
      'kill stops the container and the list reflects it right away',
      () async {
        final m = make();
        await m.connect(endpoint);
        final db = m.containers.firstWhere((c) => c.name == 'db');
        await m.kill(db.id);
        expect(api.actions, ['kill:${db.id}']);
        final after = m.containerById(db.id)!;
        expect(after.state, RunState.exited);
        expect(after.exitCode, 137);
        m.close();
      },
    );

    test('start brings a stopped container back', () async {
      final m = make();
      await m.connect(endpoint);
      final worker = m.containers.firstWhere((c) => c.name == 'worker');
      await m.start(worker.id);
      expect(api.actions, ['start:${worker.id}']);
      expect(m.containerById(worker.id)!.isRunning, isTrue);
      m.close();
    });

    test(
      'is busy while in flight and clears after a failure, which is rethrown',
      () async {
        final m = make();
        await m.connect(endpoint);
        final db = m.containers.firstWhere((c) => c.name == 'db');
        api.actionFails = const DockerException(
          DockerErrorKind.server,
          'container is not running',
        );
        final future = m.kill(db.id);
        expect(m.isBusy(db.id), isTrue);
        await expectLater(future, throwsA(isA<DockerException>()));
        expect(m.isBusy(db.id), isFalse);
        m.close();
      },
    );
  });
}
