import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'docker_models.dart';

DateTime? _epoch(Object? v) => v is num && v > 0
    ? DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000)
    : null;

DateTime? _iso(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

String shortHash(String id) {
  final h = id.startsWith('sha256:') ? id.substring(7) : id;
  return h.length > 12 ? h.substring(0, 12) : h;
}

/// One row of `GET /images/json`. Named to avoid Flutter's `ImageInfo`.
@immutable
class DockerImage {
  const DockerImage({
    required this.id,
    required this.tags,
    required this.size,
    required this.created,
    required this.containerCount,
  });

  final String id;
  final List<String> tags;
  final int size;
  final DateTime? created;

  /// -1 when the daemon did not compute it.
  final int containerCount;

  String get shortId => shortHash(id);
  bool get dangling => tags.isEmpty;
  String get name => tags.isEmpty ? '<none>' : tags.first;

  factory DockerImage.fromJson(Map<String, dynamic> j) {
    final tags = ((j['RepoTags'] as List?) ?? const [])
        .cast<String>()
        .where((t) => t != '<none>:<none>')
        .toList();
    return DockerImage(
      id: j['Id'] as String,
      tags: tags,
      size: (j['Size'] as num?)?.toInt() ?? 0,
      created: _epoch(j['Created']),
      containerCount: (j['Containers'] as num?)?.toInt() ?? -1,
    );
  }
}

@immutable
class DockerVolume {
  const DockerVolume({
    required this.name,
    required this.driver,
    required this.mountpoint,
    required this.created,
    required this.labels,
    this.size,
    this.refCount,
  });

  final String name;
  final String driver;
  final String mountpoint;
  final DateTime? created;
  final Map<String, String> labels;

  /// Null when the daemon has not measured it.
  final int? size;
  final int? refCount;

  String? get composeProject => labels['com.docker.compose.project'];

  factory DockerVolume.fromJson(Map<String, dynamic> j) {
    final usage = (j['UsageData'] as Map?)?.cast<String, dynamic>();
    int? nonNeg(Object? v) => v is num && v >= 0 ? v.toInt() : null;
    return DockerVolume(
      name: j['Name'] as String,
      driver: (j['Driver'] as String?) ?? 'local',
      mountpoint: (j['Mountpoint'] as String?) ?? '',
      created: _iso(j['CreatedAt']),
      labels: ((j['Labels'] as Map?) ?? const {}).cast<String, String>(),
      size: nonNeg(usage?['Size']),
      refCount: nonNeg(usage?['RefCount']),
    );
  }
}

@immutable
class DockerNetwork {
  const DockerNetwork({
    required this.id,
    required this.name,
    required this.driver,
    required this.scope,
    required this.internal,
    required this.subnet,
    required this.created,
  });

  final String id;
  final String name;
  final String driver;
  final String scope;
  final bool internal;
  final String? subnet;
  final DateTime? created;

  /// Docker refuses to delete these.
  bool get builtIn => const {'bridge', 'host', 'none'}.contains(name);

  factory DockerNetwork.fromJson(Map<String, dynamic> j) {
    final cfg = ((j['IPAM'] as Map?)?['Config'] as List?) ?? const [];
    return DockerNetwork(
      id: j['Id'] as String,
      name: j['Name'] as String,
      driver: (j['Driver'] as String?) ?? '',
      scope: (j['Scope'] as String?) ?? '',
      internal: j['Internal'] == true,
      subnet: cfg.isEmpty ? null : (cfg.first as Map)['Subnet'] as String?,
      created: _iso(j['Created']),
    );
  }
}

/// A Docker Hub search hit from `GET /images/search`.
@immutable
class HubResult {
  const HubResult({
    required this.name,
    required this.description,
    required this.stars,
    required this.official,
  });

  final String name;
  final String description;
  final int stars;
  final bool official;

  factory HubResult.fromJson(Map<String, dynamic> j) => HubResult(
    name: j['name'] as String,
    description: (j['description'] as String?) ?? '',
    stars: (j['star_count'] as num?)?.toInt() ?? 0,
    official: j['is_official'] == true,
  );
}

/// A repository published on Docker Hub.
@immutable
class HubRepo {
  const HubRepo({
    required this.namespace,
    required this.name,
    required this.description,
    required this.stars,
    required this.pulls,
    required this.updated,
    required this.isPrivate,
  });

  final String namespace;
  final String name;
  final String description;
  final int stars;
  final int pulls;
  final DateTime? updated;
  final bool isPrivate;

  /// Docker Hub's own official images live in `library` and are pulled
  /// without the namespace.
  bool get official => namespace == 'library';

  /// What to pass to `docker pull`.
  String get reference => official ? name : '$namespace/$name';

  /// A hit from Hub's global search, where `repo_name` is `owner/name`, or
  /// just `name` for official images.
  factory HubRepo.fromSearchJson(Map<String, dynamic> j) {
    final full = j['repo_name'] as String;
    final slash = full.indexOf('/');
    return HubRepo(
      namespace: slash < 0 ? 'library' : full.substring(0, slash),
      name: slash < 0 ? full : full.substring(slash + 1),
      description: (j['short_description'] as String?) ?? '',
      stars: (j['star_count'] as num?)?.toInt() ?? 0,
      pulls: (j['pull_count'] as num?)?.toInt() ?? 0,
      updated: null,
      isPrivate: false,
    );
  }

  factory HubRepo.fromJson(Map<String, dynamic> j) => HubRepo(
    namespace: j['namespace'] as String,
    name: j['name'] as String,
    description: (j['description'] as String?) ?? '',
    stars: (j['star_count'] as num?)?.toInt() ?? 0,
    pulls: (j['pull_count'] as num?)?.toInt() ?? 0,
    updated: DateTime.tryParse((j['last_updated'] as String?) ?? ''),
    isPrivate: j['is_private'] == true,
  );
}

/// One page of a namespace's repositories, with the full count on Hub.
@immutable
class HubRepoPage {
  const HubRepoPage({required this.repos, required this.total, this.authNote});
  final List<HubRepo> repos;
  final int total;

  /// Set when a sign-in was offered but Hub refused it, so only public
  /// repositories are shown.
  final String? authNote;
}

@immutable
class PruneResult {
  const PruneResult({required this.removed, required this.bytesReclaimed});
  final int removed;
  final int bytesReclaimed;
}

/// A Compose project, rebuilt from the labels Compose puts on containers.
@immutable
class ComposeProject {
  const ComposeProject({
    required this.name,
    required this.workingDir,
    required this.configFiles,
    required this.containers,
  });

  final String name;
  final String? workingDir;
  final List<String> configFiles;
  final List<ContainerSummary> containers;

  int get running => containers.where((c) => c.isRunning).length;
  bool get anyAttention => containers.any((c) => c.needsAttention);

  /// Groups containers by project, projects sorted by name. One-off
  /// containers (`docker compose run`) still belong to their project.
  static List<ComposeProject> group(List<ContainerSummary> all) {
    final byName = <String, List<ContainerSummary>>{};
    for (final c in all) {
      final p = c.composeProject;
      if (p != null) byName.putIfAbsent(p, () => []).add(c);
    }
    final out = [
      for (final e in byName.entries)
        ComposeProject(
          name: e.key,
          workingDir: e.value
              .map((c) => c.labels['com.docker.compose.project.working_dir'])
              .whereType<String>()
              .firstOrNull,
          configFiles:
              (e.value
                          .map(
                            (c) => c
                                .labels['com.docker.compose.project.config_files'],
                          )
                          .whereType<String>()
                          .firstOrNull ??
                      '')
                  .split(',')
                  .where((f) => f.isNotEmpty)
                  .toList(),
          containers: e.value
            ..sort(
              (a, b) => (a.composeService ?? a.name).compareTo(
                b.composeService ?? b.name,
              ),
            ),
        ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }
}

/// A host:container port to publish.
@immutable
class PortBinding {
  const PortBinding({
    this.hostPort,
    required this.containerPort,
    this.protocol = 'tcp',
  });
  final int? hostPort;
  final int containerPort;
  final String protocol;

  /// `8080:80`, `80`, or `8080:80/udp`. Null when it is not one of those.
  static PortBinding? parse(String input) {
    final m = RegExp(
      r'^(?:(\d{1,5}):)?(\d{1,5})(?:/(tcp|udp|sctp))?$',
    ).firstMatch(input.trim());
    if (m == null) return null;
    final host = m.group(1) == null ? null : int.parse(m.group(1)!);
    final cont = int.parse(m.group(2)!);
    if (cont == 0 || cont > 65535 || (host != null && host > 65535)) {
      return null;
    }
    return PortBinding(
      hostPort: host,
      containerPort: cont,
      protocol: m.group(3) ?? 'tcp',
    );
  }
}

@immutable
class VolumeBind {
  const VolumeBind({
    required this.source,
    required this.target,
    this.readOnly = false,
  });

  /// A host path or a named volume.
  final String source;
  final String target;
  final bool readOnly;

  String get spec => '$source:$target${readOnly ? ':ro' : ''}';

  /// `source:/target` or `source:/target:ro`; null otherwise.
  static VolumeBind? parse(String input) {
    final parts = input.trim().split(':');
    if (parts.length < 2 || parts.length > 3) return null;
    final ro = parts.length == 3;
    if (ro && parts[2] != 'ro' && parts[2] != 'rw') return null;
    if (parts[0].isEmpty || !parts[1].startsWith('/')) return null;
    return VolumeBind(
      source: parts[0],
      target: parts[1],
      readOnly: ro && parts[2] == 'ro',
    );
  }
}

/// What the "Run container" form produces.
@immutable
class RunSpec {
  const RunSpec({
    required this.image,
    this.name,
    this.ports = const [],
    this.env = const [],
    this.binds = const [],
    this.restartPolicy = 'no',
    this.command,
  });

  final String image;
  final String? name;
  final List<PortBinding> ports;
  final List<String> env;
  final List<VolumeBind> binds;
  final String restartPolicy;
  final String? command;

  /// Body for `POST /containers/create`.
  Map<String, Object?> toCreateBody() {
    final exposed = <String, Object?>{};
    final bindings = <String, Object?>{};
    for (final p in ports) {
      final key = '${p.containerPort}/${p.protocol}';
      exposed[key] = <String, Object?>{};
      (bindings[key] ??= <Map<String, String>>[]) as List;
      (bindings[key] as List).add({'HostPort': p.hostPort?.toString() ?? ''});
    }
    final cmd = command == null ? null : splitCommand(command!);
    return {
      'Image': image,
      if (env.isNotEmpty) 'Env': env,
      if (cmd != null && cmd.isNotEmpty) 'Cmd': cmd,
      if (exposed.isNotEmpty) 'ExposedPorts': exposed,
      'HostConfig': {
        if (bindings.isNotEmpty) 'PortBindings': bindings,
        if (binds.isNotEmpty) 'Binds': binds.map((b) => b.spec).toList(),
        'RestartPolicy': {'Name': restartPolicy},
      },
    };
  }

  /// Splits on whitespace, honouring single and double quotes.
  static List<String> splitCommand(String input) {
    final out = <String>[];
    final buf = StringBuffer();
    String? quote;
    var has = false;
    for (final r in input.runes) {
      final ch = String.fromCharCode(r);
      if (quote != null) {
        if (ch == quote) {
          quote = null;
        } else {
          buf.write(ch);
        }
      } else if (ch == '"' || ch == "'") {
        quote = ch;
        has = true;
      } else if (ch.trim().isEmpty) {
        if (has || buf.isNotEmpty) {
          out.add(buf.toString());
          buf.clear();
          has = false;
        }
      } else {
        buf.write(ch);
      }
    }
    if (has || buf.isNotEmpty) out.add(buf.toString());
    return out;
  }
}

/// Progress of an image pull, folded from Docker's per-layer messages.
@immutable
class PullUpdate {
  const PullUpdate({required this.status, this.fraction, this.done = false});
  final String status;

  /// 0..1 across all layers seen so far; null before any size is known.
  final double? fraction;
  final bool done;
}

/// Registry credentials for the current session. Held in memory only; they
/// are never written to disk.
@immutable
class RegistryAuth {
  const RegistryAuth({
    required this.username,
    required this.password,
    this.serverAddress = hubAddress,
  });

  /// What the Docker CLI uses for Docker Hub.
  static const hubAddress = 'https://index.docker.io/v1/';

  final String username;
  final String password;
  final String serverAddress;

  bool get isHub => registryHost(serverAddress) == 'docker.io';

  /// Value for the `X-Registry-Auth` header.
  String get headerValue => base64Url.encode(
    utf8.encode(
      jsonEncode({
        'username': username,
        'password': password,
        'serveraddress': serverAddress,
      }),
    ),
  );

  /// Whether this login should accompany a pull of [reference]. Credentials
  /// go only to the registry they belong to.
  bool appliesTo(String reference) =>
      registryHost(serverAddress) == registryOfReference(reference);

  /// A login is the same account when these match.
  RegistryAuth withoutSecret() => RegistryAuth(
    username: username,
    password: '',
    serverAddress: serverAddress,
  );
}

/// `https://index.docker.io/v1/` and `docker.io` are one registry.
String registryHost(String address) {
  var h = address.trim().toLowerCase();
  h = h.replaceFirst(RegExp(r'^https?://'), '');
  h = h.split('/').first;
  if (h == 'index.docker.io' || h == 'registry-1.docker.io' || h.isEmpty) {
    return 'docker.io';
  }
  return h;
}

/// Registry an image reference pulls from: a first path part that looks like
/// a host (dot, port, or `localhost`), otherwise Docker Hub.
String registryOfReference(String reference) {
  final i = reference.indexOf('/');
  if (i < 0) return 'docker.io';
  final first = reference.substring(0, i).toLowerCase();
  if (first.contains('.') || first.contains(':') || first == 'localhost') {
    return registryHost(first);
  }
  return 'docker.io';
}
