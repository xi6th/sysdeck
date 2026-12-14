import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:systems/data/docker_api.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/data/exec_session.dart';
import 'package:systems/data/hub_api.dart';
import 'package:systems/models/docker_models.dart';
import 'package:systems/models/metrics.dart';
import 'package:systems/models/hub_detail.dart';
import 'package:systems/models/resources.dart';

ContainerSummary container(
  String name, {
  RunState state = RunState.running,
  Health health = Health.none,
  String status = 'Up 3 hours',
  int? exitCode,
  List<PortMapping> ports = const [],
  String image = 'nginx:1.27',
  String imageId = '',
  List<String> networks = const [],
  String? project,
  String? service,
}) => ContainerSummary(
  id: name.padRight(64, '0'),
  name: name,
  image: image,
  state: state,
  status: status,
  health: health,
  created: DateTime(2026, 1, 1),
  ports: ports,
  exitCode: exitCode,
  imageId: imageId,
  networks: networks,
  labels: {
    'com.docker.compose.project': ?project,
    'com.docker.compose.service': ?service,
  },
);

class FakeDockerApi implements DockerApi {
  FakeDockerApi(this.containers);

  List<ContainerSummary> containers;
  HostInfo? hostInfo;
  DockerException? failWith;
  int polls = 0;
  bool closed = false;
  List<LogLine> logLines = [
    LogLine(
      LogStream.stdout,
      'listening on :80',
      timestamp: DateTime(2026, 1, 1, 10, 0, 1),
    ),
    LogLine(
      LogStream.stderr,
      'upstream timed out',
      timestamp: DateTime(2026, 1, 1, 10, 0, 2),
    ),
  ];
  bool removed = false;
  final List<String> actions = [];
  DockerException? actionFails;

  int _tick = 0;

  List<DockerImage> images = [
    DockerImage(
      id: 'sha256:${'a' * 64}',
      tags: const ['nginx:1.27'],
      size: 190 * 1024 * 1024,
      created: DateTime(2026, 1, 1),
      containerCount: 1,
    ),
    DockerImage(
      id: 'sha256:${'b' * 64}',
      tags: const [],
      size: 40 * 1024 * 1024,
      created: DateTime(2025, 12, 1),
      containerCount: 0,
    ),
  ];
  List<DockerVolume> volumes = [
    const DockerVolume(
      name: 'pgdata',
      driver: 'local',
      mountpoint: '/var/lib/docker/volumes/pgdata/_data',
      created: null,
      labels: {'com.docker.compose.project': 'shop'},
      size: 5 * 1024 * 1024,
      refCount: 1,
    ),
    const DockerVolume(
      name: 'scratch',
      driver: 'local',
      mountpoint: '/var/lib/docker/volumes/scratch/_data',
      created: null,
      labels: {},
      size: 0,
      refCount: 0,
    ),
  ];
  List<DockerNetwork> networks = [
    const DockerNetwork(
      id: 'n1',
      name: 'bridge',
      driver: 'bridge',
      scope: 'local',
      internal: false,
      subnet: '172.17.0.0/16',
      created: null,
    ),
    const DockerNetwork(
      id: 'n2',
      name: 'shop_default',
      driver: 'bridge',
      scope: 'local',
      internal: false,
      subnet: '172.20.0.0/16',
      created: null,
    ),
  ];
  Object? failRemove;
  final List<RunSpec> created = [];
  final Set<String> pulled = {'nginx:1.27'};
  List<PullUpdate> pullScript = const [
    PullUpdate(status: 'Pulling layers', fraction: 0.5),
    PullUpdate(status: 'Done', fraction: 1, done: true),
  ];
  List<HubResult> hub = const [
    HubResult(
      name: 'nginx',
      description: 'Official build of Nginx.',
      stars: 20000,
      official: true,
    ),
  ];

  @override
  Future<HostInfo> info() async {
    if (failWith != null) throw failWith!;
    return hostInfo ??
        const HostInfo(
          name: 'build-box',
          serverVersion: '27.3.1',
          cpuCount: 4,
          memoryBytes: 8 * 1024 * 1024 * 1024,
          os: 'Debian',
        );
  }

  @override
  Future<List<ContainerSummary>> listContainers() async {
    if (failWith != null) throw failWith!;
    polls++;
    return containers;
  }

  /// Push container events to whoever is following [containerEvents].
  final events = StreamController<DockerEvent>.broadcast();
  int eventSubscriptions = 0;

  @override
  Stream<DockerEvent> containerEvents({DateTime? since}) {
    eventSubscriptions++;
    return events.stream;
  }

  @override
  Future<RawStats?> stats(String id) async {
    _tick++;
    return RawStats(
      at: DateTime(2026, 1, 1).add(Duration(seconds: _tick * 3)),
      cpuTotal: _tick * 300000000,
      systemCpu: _tick * 12000000000,
      onlineCpus: 4,
      memUsed: 256 * 1024 * 1024,
      memLimit: 1024 * 1024 * 1024,
      netRx: _tick * 1000,
      netTx: _tick * 500,
      blockRead: 0,
      blockWrite: _tick * 4096,
      pids: 7,
    );
  }

  /// Sessions opened so far, newest last.
  final List<FakeExecSession> execs = [];

  /// Set to make [startExec] fail like Docker does for a stopped container.
  DockerException? execFails;

  @override
  Future<ExecSession> startExec(
    String containerId, {
    List<String>? command,
    int cols = 80,
    int rows = 24,
  }) async {
    if (execFails != null) throw execFails!;
    final s = FakeExecSession(containerId, cols, rows);
    execs.add(s);
    return s;
  }

  @override
  Future<ContainerDetail> inspect(String id) async {
    if (removed) {
      throw const DockerException(
        DockerErrorKind.notFound,
        'No such container',
      );
    }
    final c = containers.firstWhere((c) => c.id == id);
    return ContainerDetail(
      id: c.id,
      name: c.name,
      image: c.image,
      command: 'nginx -g daemon off;',
      tty: false,
      state: c.state,
      health: c.health,
      exitCode: c.exitCode ?? 0,
      oomKilled: false,
      restartCount: 2,
      restartPolicy: 'always',
      startedAt: DateTime(2026, 1, 1, 9),
      finishedAt: null,
      networks: const ['bridge'],
      mountCount: 1,
      failingStreak: c.health == Health.unhealthy ? 5 : 0,
      lastHealthOutput: c.health == Health.unhealthy
          ? 'curl: (7) connection refused'
          : null,
      env: const ['API_KEY=s3cret-value', 'MODE=prod'],
      mounts: const [
        MountInfo(
          type: 'volume',
          source: 'pgdata',
          target: '/var/lib/data',
          readWrite: true,
        ),
      ],
      labels: c.labels,
    );
  }

  @override
  Future<List<LogLine>> logs(
    String id, {
    int tail = 300,
    bool tty = false,
  }) async => logLines;

  void _replace(String id, ContainerSummary Function(ContainerSummary) f) {
    containers = [for (final c in containers) c.id == id ? f(c) : c];
  }

  @override
  Future<void> startContainer(String id) async {
    if (actionFails != null) throw actionFails!;
    actions.add('start:$id');
    _replace(
      id,
      (c) => container(
        c.name,
        image: c.image,
        project: c.composeProject,
        service: c.composeService,
        status: 'Up Less than a second',
      ),
    );
  }

  @override
  Future<void> killContainer(String id) async {
    if (actionFails != null) throw actionFails!;
    actions.add('kill:$id');
    _replace(
      id,
      (c) => container(
        c.name,
        image: c.image,
        project: c.composeProject,
        service: c.composeService,
        state: RunState.exited,
        status: 'Exited (137) Less than a second ago',
        exitCode: 137,
      ),
    );
  }

  @override
  Stream<List<LogLine>> followLogs(
    String id, {
    int tail = 300,
    bool tty = false,
  }) async* {
    yield logLines;
  }

  @override
  Future<void> stopContainer(String id, {int timeoutSeconds = 10}) async {
    if (actionFails != null) throw actionFails!;
    actions.add('stop:$id');
    _replace(
      id,
      (c) => container(
        c.name,
        image: c.image,
        project: c.composeProject,
        service: c.composeService,
        state: RunState.exited,
        status: 'Exited (0) Less than a second ago',
        exitCode: 0,
      ),
    );
  }

  @override
  Future<void> restartContainer(String id, {int timeoutSeconds = 10}) async {
    if (actionFails != null) throw actionFails!;
    actions.add('restart:$id');
    _replace(
      id,
      (c) => container(
        c.name,
        image: c.image,
        project: c.composeProject,
        service: c.composeService,
        status: 'Up Less than a second',
      ),
    );
  }

  @override
  Future<void> pauseContainer(String id) async {
    actions.add('pause:$id');
    _replace(
      id,
      (c) => container(
        c.name,
        image: c.image,
        project: c.composeProject,
        service: c.composeService,
        state: RunState.paused,
        status: 'Up 3 hours (Paused)',
      ),
    );
  }

  @override
  Future<void> unpauseContainer(String id) async {
    actions.add('unpause:$id');
    _replace(
      id,
      (c) => container(
        c.name,
        image: c.image,
        project: c.composeProject,
        service: c.composeService,
      ),
    );
  }

  @override
  Future<void> renameContainer(String id, String name) async {
    actions.add('rename:$id:$name');
    _replace(
      id,
      (c) => container(
        name,
        image: c.image,
        state: c.state,
        project: c.composeProject,
        service: c.composeService,
      ),
    );
  }

  @override
  Future<void> removeContainer(
    String id, {
    bool force = false,
    bool volumes = false,
  }) async {
    if (actionFails != null) throw actionFails!;
    actions.add('remove:$id:force=$force:volumes=$volumes');
    containers = [
      for (final c in containers)
        if (c.id != id) c,
    ];
  }

  @override
  Future<String> createContainer(RunSpec spec) async {
    if (!pulled.contains(spec.image)) {
      throw const DockerException(DockerErrorKind.notFound, 'No such image');
    }
    created.add(spec);
    final name = spec.name ?? 'generated_name';
    containers = [
      ...containers,
      container(name, state: RunState.created, status: 'Created'),
    ];
    return name.padRight(64, '0');
  }

  @override
  RegistryAuth? registryAuth;
  RegistryAuth? loggedIn;
  DockerException? loginFails;

  @override
  Future<void> login(RegistryAuth auth) async {
    if (loginFails != null) throw loginFails!;
    loggedIn = auth;
  }

  @override
  Future<List<DockerImage>> listImages() async => images;

  @override
  Future<void> removeImage(String id, {bool force = false}) async {
    if (failRemove != null) throw failRemove!;
    actions.add('rmi:$id:force=$force');
    images = [
      for (final i in images)
        if (i.id != id) i,
    ];
  }

  @override
  Stream<PullUpdate> pullImage(String reference) async* {
    actions.add('pull:$reference');
    for (final u in pullScript) {
      yield u;
    }
    pulled.add(reference);
  }

  @override
  Future<List<HubResult>> searchImages(String term) async => hub;

  @override
  Future<PruneResult> pruneImages() async {
    final gone = images.where((i) => i.dangling).toList();
    images = [
      for (final i in images)
        if (!i.dangling) i,
    ];
    actions.add('prune:images');
    return PruneResult(
      removed: gone.length,
      bytesReclaimed: gone.fold(0, (a, i) => a + i.size),
    );
  }

  @override
  Future<List<DockerVolume>> listVolumes() async => volumes;

  @override
  Future<void> createVolume(String name) async {
    actions.add('mkvol:$name');
    volumes = [
      ...volumes,
      DockerVolume(
        name: name,
        driver: 'local',
        mountpoint: '/x/$name',
        created: null,
        labels: const {},
        size: 0,
        refCount: 0,
      ),
    ];
  }

  @override
  Future<void> removeVolume(String name) async {
    if (failRemove != null) throw failRemove!;
    actions.add('rmvol:$name');
    volumes = [
      for (final v in volumes)
        if (v.name != name) v,
    ];
  }

  @override
  Future<PruneResult> pruneVolumes() async {
    final gone = volumes.where((v) => v.refCount == 0).toList();
    volumes = [
      for (final v in volumes)
        if (v.refCount != 0) v,
    ];
    actions.add('prune:volumes');
    return PruneResult(removed: gone.length, bytesReclaimed: 0);
  }

  @override
  Future<List<DockerNetwork>> listNetworks() async => networks;

  @override
  Future<void> createNetwork(String name) async {
    actions.add('mknet:$name');
    networks = [
      ...networks,
      DockerNetwork(
        id: 'n-$name',
        name: name,
        driver: 'bridge',
        scope: 'local',
        internal: false,
        subnet: null,
        created: null,
      ),
    ];
  }

  @override
  Future<void> removeNetwork(String id) async {
    if (failRemove != null) throw failRemove!;
    actions.add('rmnet:$id');
    networks = [
      for (final n in networks)
        if (n.id != id) n,
    ];
  }

  @override
  Future<PruneResult> pruneNetworks() async {
    actions.add('prune:networks');
    return const PruneResult(removed: 0, bytesReclaimed: 0);
  }

  @override
  void close() => closed = true;
}

/// Docker Hub with a fixed catalogue per namespace.
class FakeHubApi implements HubApi {
  final Map<String, List<HubRepo>> byNamespace = {
    'library': [
      HubRepo(
        namespace: 'library',
        name: 'nginx',
        description: 'Official build of Nginx.',
        stars: 21000,
        pulls: 1500000000,
        updated: DateTime(2026, 1, 1),
        isPrivate: false,
      ),
    ],
    'me': [
      HubRepo(
        namespace: 'me',
        name: 'api',
        description: 'My API',
        stars: 2,
        pulls: 340,
        updated: DateTime(2026, 1, 1),
        isPrivate: false,
      ),
      HubRepo(
        namespace: 'me',
        name: 'secret',
        description: 'Not public',
        stars: 0,
        pulls: 1,
        updated: DateTime(2026, 1, 1),
        isPrivate: true,
      ),
    ],
  };
  final List<String> asked = [];
  final List<String?> authsSeen = [];
  final List<int> pagesAsked = [];
  bool closed = false;

  @override
  Future<HubRepoPage> repositories(
    String namespace, {
    RegistryAuth? auth,
    int page = 1,
    int pageSize = 25,
  }) async {
    pagesAsked.add(page);
    asked.add(namespace);
    authsSeen.add(auth?.username);
    final all = byNamespace[namespace];
    // Private repositories need the owner's login, like the real Hub.
    final owner = auth != null && auth.username.toLowerCase() == namespace;
    final repos = all?.where((r) => !r.isPrivate || owner).toList();
    if (repos == null) {
      throw DockerException(
        DockerErrorKind.notFound,
        'No Docker Hub user or organisation is named "$namespace".',
      );
    }
    final from = (page - 1) * pageSize;
    return HubRepoPage(
      repos: repos.skip(from).take(pageSize).toList(),
      total: repos.length,
    );
  }

  /// Everything searchable on Hub, across namespaces.
  List<HubRepo> get everything => [for (final l in byNamespace.values) ...l];
  final List<String> searched = [];
  final List<String> sortedByPulls = [];

  @override
  Future<HubRepoPage> search(
    String query, {
    int page = 1,
    int pageSize = 25,
    bool byPulls = false,
  }) async {
    searched.add(query);
    if (byPulls) sortedByPulls.add(query);
    final hits = [
      for (final r in everything)
        if (r.name.contains(query) || r.namespace.contains(query)) r,
    ];
    final from = (page - 1) * pageSize;
    return HubRepoPage(
      repos: hits.skip(from).take(pageSize).toList(),
      total: hits.length,
    );
  }

  final List<String> detailsAsked = [];
  final List<String> tagsAsked = [];

  /// Tag names served for every repository.
  List<String> tagNames = ['latest', '1.27', '1.26'];
  String overview =
      '# Quick reference\n\n- **Maintained by**: the team\n\n```\ndocker run nginx\n```\n';
  DockerException? detailFails;

  @override
  Future<HubRepoDetail> detail(String namespace, String name) async {
    detailsAsked.add('$namespace/$name');
    if (detailFails != null) throw detailFails!;
    final repo = everything.firstWhere(
      (r) => r.namespace == namespace && r.name == name,
    );
    return HubRepoDetail(
      repo: repo,
      overview: overview,
      categories: const ['Web servers'],
      registered: DateTime(2014, 6, 5),
    );
  }

  @override
  Future<HubTagPage> tags(
    String namespace,
    String name, {
    int page = 1,
    int pageSize = 20,
  }) async {
    tagsAsked.add('$namespace/$name#$page');
    final from = (page - 1) * pageSize;
    return HubTagPage(
      total: tagNames.length,
      tags: [
        for (final t in tagNames.skip(from).take(pageSize))
          HubTag(
            name: t,
            updated: DateTime.now().subtract(const Duration(days: 2)),
            sizeBytes: 50 * 1024 * 1024,
            platforms: const ['linux/amd64', 'linux/arm64'],
            digest: 'sha256:abc',
          ),
      ],
    );
  }

  @override
  void close() => closed = true;
}

/// A terminal session you can drive from a test: [emit] is what the program
/// prints, [written] is what the user typed.
class FakeExecSession implements ExecSession {
  FakeExecSession(this.containerId, this.cols, this.rows);

  final String containerId;
  int cols, rows;
  final _out = StreamController<Uint8List>();
  final List<int> written = [];
  int? code;
  bool closed = false;

  String get typed => utf8.decode(written, allowMalformed: true);

  void emit(String text) => _out.add(Uint8List.fromList(utf8.encode(text)));

  /// Raw bytes, to split a character across chunks.
  void emitBytes(List<int> bytes) => _out.add(Uint8List.fromList(bytes));

  /// The program exits: output ends and [exitCode] reports [exit].
  Future<void> finish(int exit) async {
    code = exit;
    await _out.close();
  }

  @override
  Stream<Uint8List> get output => _out.stream;

  @override
  void write(List<int> data) => written.addAll(data);

  @override
  Future<void> resize(int c, int r) async {
    cols = c;
    rows = r;
  }

  @override
  Future<int?> exitCode() async => code;

  @override
  Future<void> close() async {
    closed = true;
    if (!_out.isClosed) await _out.close();
  }
}
