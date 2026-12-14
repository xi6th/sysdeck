import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../models/docker_models.dart';
import '../models/metrics.dart';
import '../models/resources.dart';
import 'docker_exception.dart';
import 'docker_transport.dart';
import 'exec_session.dart';
import 'log_parser.dart';

/// The slice of the Docker Engine API this app uses.
abstract class DockerApi {
  Future<HostInfo> info();

  // ---- containers
  Future<List<ContainerSummary>> listContainers();

  /// Container events as they happen, starting at [since]. Ends or errors
  /// when the connection drops; the caller reconnects.
  Stream<DockerEvent> containerEvents({DateTime? since});

  /// Null when the container stopped between listing and this call.
  Future<RawStats?> stats(String id);
  Future<ContainerDetail> inspect(String id);

  /// Opens an interactive shell (or [command]) in a running container, on a
  /// pseudo-terminal of the given size.
  Future<ExecSession> startExec(
    String containerId, {
    List<String>? command,
    int cols = 80,
    int rows = 24,
  });
  Future<List<LogLine>> logs(String id, {int tail = 300, bool tty = false});

  /// Backlog of [tail] lines, then new lines as they are written. Ends when
  /// the container stops or the subscription is cancelled.
  Stream<List<LogLine>> followLogs(
    String id, {
    int tail = 300,
    bool tty = false,
  });

  /// Starts a stopped container. Already running counts as success.
  Future<void> startContainer(String id);

  /// Graceful: SIGTERM, then SIGKILL after [timeoutSeconds].
  Future<void> stopContainer(String id, {int timeoutSeconds = 10});
  Future<void> restartContainer(String id, {int timeoutSeconds = 10});
  Future<void> pauseContainer(String id);
  Future<void> unpauseContainer(String id);

  /// Sends SIGKILL. Fails if the container is not running.
  Future<void> killContainer(String id);
  Future<void> renameContainer(String id, String name);
  Future<void> removeContainer(
    String id, {
    bool force = false,
    bool volumes = false,
  });

  /// Creates (does not start) a container and returns its id. Throws
  /// [DockerErrorKind.notFound] if the image is not present locally.
  Future<String> createContainer(RunSpec spec);

  // ---- registry
  /// Credentials sent with pulls from the matching registry.
  RegistryAuth? get registryAuth;
  set registryAuth(RegistryAuth? value);

  /// Asks the registry (through the daemon) whether the credentials work.
  /// Throws [DockerException] when they are refused.
  Future<void> login(RegistryAuth auth);

  // ---- images
  Future<List<DockerImage>> listImages();
  Future<void> removeImage(String id, {bool force = false});
  Stream<PullUpdate> pullImage(String reference);
  Future<List<HubResult>> searchImages(String term);
  Future<PruneResult> pruneImages();

  // ---- volumes
  Future<List<DockerVolume>> listVolumes();
  Future<void> createVolume(String name);
  Future<void> removeVolume(String name);
  Future<PruneResult> pruneVolumes();

  // ---- networks
  Future<List<DockerNetwork>> listNetworks();
  Future<void> createNetwork(String name);
  Future<void> removeNetwork(String id);
  Future<PruneResult> pruneNetworks();

  void close();
}

class DockerClient implements DockerApi {
  DockerClient(this._transport);

  final DockerTransport _transport;

  @override
  RegistryAuth? registryAuth;

  @override
  Future<void> login(RegistryAuth auth) async {
    try {
      await _transport.post(
        '/auth',
        jsonBody: {
          'username': auth.username,
          'password': auth.password,
          'serveraddress': auth.serverAddress,
        },
        timeout: const Duration(seconds: 30),
      );
    } on DockerException catch (e) {
      if (e.kind == DockerErrorKind.server) {
        throw DockerException(
          DockerErrorKind.server,
          e.message,
          hint:
              'Check the username and password. Docker Hub accounts with '
              '2FA need a personal access token instead of the password.',
        );
      }
      rethrow;
    }
  }

  Future<dynamic> _json(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final bytes = await _transport.get(path, query: query, timeout: timeout);
    try {
      return jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const DockerException(
        DockerErrorKind.server,
        'The endpoint did not return Docker API JSON.',
        hint: 'Check that the host and port point at the Docker Engine API.',
      );
    }
  }

  Future<dynamic> _postJson(
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final bytes = await _transport.post(path, query: query, jsonBody: body);
    return bytes.isEmpty ? null : jsonDecode(utf8.decode(bytes));
  }

  @override
  Future<HostInfo> info() async =>
      HostInfo.fromJson(await _json('/info') as Map<String, dynamic>);

  // ---- containers ---------------------------------------------------------

  @override
  Future<List<ContainerSummary>> listContainers() async {
    final list = await _json('/containers/json', query: {'all': '1'});
    return (list as List)
        .map((e) => ContainerSummary.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  @override
  Stream<DockerEvent> containerEvents({DateTime? since}) {
    final seconds = (since ?? DateTime.now()).millisecondsSinceEpoch / 1000;
    return _transport
        .stream(
          'GET',
          '/events',
          query: {
            'since': seconds.toStringAsFixed(3),
            'filters': jsonEncode({
              'type': ['container'],
            }),
          },
          headers: {'Accept': 'application/x-ndjson'},
        )
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .map<DockerEvent?>((line) {
          try {
            final json = jsonDecode(line);
            return json is Map<String, dynamic>
                ? DockerEvent.fromJson(json)
                : null;
          } on FormatException {
            return null; // a partial or foreign line; skip it
          }
        })
        .where((e) => e != null)
        .cast<DockerEvent>();
  }

  @override
  Future<RawStats?> stats(String id) async {
    try {
      final json = await _json(
        '/containers/$id/stats',
        query: {'stream': 'false', 'one-shot': 'true'},
      );
      return RawStats.fromJson(json as Map<String, dynamic>);
    } on DockerException catch (e) {
      if (e.kind == DockerErrorKind.notFound) return null;
      // A container that just stopped answers 409; skip it this round.
      if (e.kind == DockerErrorKind.server) return null;
      rethrow;
    }
  }

  /// bash when the image has it, otherwise plain sh.
  static const defaultShell = [
    'sh',
    '-c',
    'if command -v bash >/dev/null 2>&1; then exec bash; else exec sh; fi',
  ];

  @override
  Future<ExecSession> startExec(
    String containerId, {
    List<String>? command,
    int cols = 80,
    int rows = 24,
  }) async {
    final created = await _postJson(
      '/containers/$containerId/exec',
      body: {
        'AttachStdin': true,
        'AttachStdout': true,
        'AttachStderr': true,
        'Tty': true,
        'Env': ['TERM=xterm-256color'],
        'Cmd': command ?? defaultShell,
      },
    );
    final execId = (created as Map<String, dynamic>)['Id'] as String;
    final duplex = await _transport.hijack(
      '/exec/$execId/start',
      jsonBody: const {'Detach': false, 'Tty': true},
    );
    final session = _ExecSessionImpl(this, execId, duplex);
    await session.resize(cols, rows);
    return session;
  }

  @override
  Future<ContainerDetail> inspect(String id) async => ContainerDetail.fromJson(
    await _json('/containers/$id/json') as Map<String, dynamic>,
  );

  static Map<String, String> _logQuery(int tail, {bool follow = false}) => {
    'stdout': '1',
    'stderr': '1',
    'timestamps': '1',
    'tail': '$tail',
    if (follow) 'follow': '1',
  };

  @override
  Future<List<LogLine>> logs(
    String id, {
    int tail = 300,
    bool tty = false,
  }) async {
    final bytes = await _transport.get(
      '/containers/$id/logs',
      query: _logQuery(tail),
    );
    return parseLogs(bytes, tty: tty);
  }

  @override
  Stream<List<LogLine>> followLogs(
    String id, {
    int tail = 300,
    bool tty = false,
  }) {
    final decoder = LogStreamDecoder(tty: tty);
    return _transport
        .stream(
          'GET',
          '/containers/$id/logs',
          query: _logQuery(tail, follow: true),
        )
        .map(decoder.add)
        .where((lines) => lines.isNotEmpty);
  }

  @override
  Future<void> startContainer(String id) async {
    await _transport.post('/containers/$id/start');
  }

  @override
  Future<void> stopContainer(String id, {int timeoutSeconds = 10}) async {
    await _transport.post(
      '/containers/$id/stop',
      query: {'t': '$timeoutSeconds'},
      timeout: Duration(seconds: timeoutSeconds + 20),
    );
  }

  @override
  Future<void> restartContainer(String id, {int timeoutSeconds = 10}) async {
    await _transport.post(
      '/containers/$id/restart',
      query: {'t': '$timeoutSeconds'},
      timeout: Duration(seconds: timeoutSeconds + 20),
    );
  }

  @override
  Future<void> pauseContainer(String id) async {
    await _transport.post('/containers/$id/pause');
  }

  @override
  Future<void> unpauseContainer(String id) async {
    await _transport.post('/containers/$id/unpause');
  }

  @override
  Future<void> killContainer(String id) async {
    await _transport.post('/containers/$id/kill');
  }

  @override
  Future<void> renameContainer(String id, String name) async {
    await _transport.post('/containers/$id/rename', query: {'name': name});
  }

  @override
  Future<void> removeContainer(
    String id, {
    bool force = false,
    bool volumes = false,
  }) async {
    await _transport.delete(
      '/containers/$id',
      query: {'force': force ? '1' : '0', 'v': volumes ? '1' : '0'},
    );
  }

  @override
  Future<String> createContainer(RunSpec spec) async {
    final json = await _postJson(
      '/containers/create',
      query: {
        if (spec.name != null && spec.name!.isNotEmpty) 'name': spec.name!,
      },
      body: spec.toCreateBody(),
    );
    return (json as Map<String, dynamic>)['Id'] as String;
  }

  // ---- images -------------------------------------------------------------

  @override
  Future<List<DockerImage>> listImages() async {
    final list = await _json('/images/json');
    return [
      for (final e in list as List)
        DockerImage.fromJson(e as Map<String, dynamic>),
    ];
  }

  @override
  Future<void> removeImage(String id, {bool force = false}) async {
    await _transport.delete('/images/$id', query: {'force': force ? '1' : '0'});
  }

  /// Splits `repo[:tag]` / `repo@digest`, leaving a registry port alone.
  static (String, String?) splitReference(String ref) {
    if (ref.contains('@')) return (ref, null);
    final slash = ref.lastIndexOf('/');
    final colon = ref.lastIndexOf(':');
    if (colon > slash) {
      return (ref.substring(0, colon), ref.substring(colon + 1));
    }
    return (ref, 'latest');
  }

  @override
  Stream<PullUpdate> pullImage(String reference) async* {
    final (image, tag) = splitReference(reference.trim());
    final layers = <String, (int, int)>{}; // id -> (current, total)
    var status = 'Starting…';

    final lines = utf8.decoder
        .bind(
          _transport.stream(
            'POST',
            '/images/create',
            query: {'fromImage': image, 'tag': ?tag},
            headers: {
              if (registryAuth != null &&
                  registryAuth!.appliesTo(reference.trim()))
                'X-Registry-Auth': registryAuth!.headerValue,
            },
          ),
        )
        .transform(const LineSplitter());

    await for (final line in lines) {
      if (line.trim().isEmpty) continue;
      final j = jsonDecode(line) as Map<String, dynamic>;
      if (j['error'] != null) {
        throw DockerException(DockerErrorKind.server, '${j['error']}');
      }
      status = (j['status'] as String?) ?? status;
      final id = j['id'] as String?;
      final detail = (j['progressDetail'] as Map?)?.cast<String, dynamic>();
      if (id != null && detail != null && detail['total'] is num) {
        layers[id] = (
          (detail['current'] as num?)?.toInt() ?? 0,
          (detail['total'] as num).toInt(),
        );
      } else if (id != null &&
          (status == 'Pull complete' || status == 'Already exists')) {
        final prev = layers[id];
        if (prev != null) layers[id] = (prev.$2, prev.$2);
      }
      var cur = 0, tot = 0;
      for (final l in layers.values) {
        cur += l.$1;
        tot += l.$2;
      }
      yield PullUpdate(status: status, fraction: tot > 0 ? cur / tot : null);
    }
    yield PullUpdate(status: status, fraction: 1, done: true);
  }

  @override
  Future<List<HubResult>> searchImages(String term) async {
    final list = await _json(
      '/images/search',
      query: {'term': term, 'limit': '25'},
      timeout: const Duration(seconds: 20),
    );
    return [
      for (final e in list as List)
        HubResult.fromJson(e as Map<String, dynamic>),
    ];
  }

  Future<PruneResult> _prune(
    String path,
    String deletedKey,
    Map<String, List<String>> filters,
  ) async {
    final json =
        await _postJson(path, query: {'filters': jsonEncode(filters)})
            as Map<String, dynamic>;
    return PruneResult(
      removed: ((json[deletedKey] as List?) ?? const []).length,
      bytesReclaimed: (json['SpaceReclaimed'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<PruneResult> pruneImages() =>
      _prune('/images/prune', 'ImagesDeleted', {
        'dangling': ['false'],
      });

  // ---- volumes ------------------------------------------------------------

  @override
  Future<List<DockerVolume>> listVolumes() async {
    // `df` is the only call that reports volume sizes. It can be slow on big
    // hosts, so fall back to the plain list if it fails.
    List<dynamic>? raw;
    try {
      final df =
          await _json(
                '/system/df',
                query: {'type': 'volume'},
                timeout: const Duration(seconds: 60),
              )
              as Map<String, dynamic>;
      raw =
          (df['Volumes'] as List?) ??
          ((df['VolumeUsage'] as Map?)?['Items'] as List?);
    } on DockerException {
      raw = null;
    }
    raw ??=
        ((await _json('/volumes') as Map<String, dynamic>)['Volumes']
            as List?) ??
        const [];
    return [
      for (final e in raw)
        DockerVolume.fromJson((e as Map).cast<String, dynamic>()),
    ];
  }

  @override
  Future<void> createVolume(String name) async {
    await _postJson('/volumes/create', body: {'Name': name});
  }

  @override
  Future<void> removeVolume(String name) async {
    await _transport.delete('/volumes/$name');
  }

  @override
  Future<PruneResult> pruneVolumes() =>
      _prune('/volumes/prune', 'VolumesDeleted', {
        'all': ['true'],
      });

  // ---- networks -----------------------------------------------------------

  @override
  Future<List<DockerNetwork>> listNetworks() async {
    final list = await _json('/networks');
    return [
      for (final e in list as List)
        DockerNetwork.fromJson(e as Map<String, dynamic>),
    ];
  }

  @override
  Future<void> createNetwork(String name) async {
    await _postJson(
      '/networks/create',
      body: {'Name': name, 'Driver': 'bridge'},
    );
  }

  @override
  Future<void> removeNetwork(String id) async {
    await _transport.delete('/networks/$id');
  }

  @override
  Future<PruneResult> pruneNetworks() =>
      _prune('/networks/prune', 'NetworksDeleted', {});

  @override
  void close() => _transport.close();
}

class _ExecSessionImpl implements ExecSession {
  _ExecSessionImpl(this._client, this._id, this._duplex);

  final DockerClient _client;
  final String _id;
  final DockerDuplex _duplex;

  @override
  Stream<Uint8List> get output => _duplex.output;

  @override
  void write(List<int> data) => _duplex.write(data);

  @override
  Future<void> resize(int cols, int rows) async {
    try {
      await _client._transport.post(
        '/exec/$_id/resize',
        query: {'h': '$rows', 'w': '$cols'},
      );
    } on DockerException {
      // Resizing is cosmetic; a finished session refuses it.
    }
  }

  @override
  Future<int?> exitCode() async {
    final j = await _client._json('/exec/$_id/json') as Map<String, dynamic>;
    return j['Running'] == true ? null : (j['ExitCode'] as num?)?.toInt();
  }

  @override
  Future<void> close() => _duplex.close();
}
