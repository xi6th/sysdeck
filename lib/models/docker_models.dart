import 'package:flutter/foundation.dart';

enum RunState {
  running,
  paused,
  restarting,
  exited,
  created,
  dead,
  removing,
  unknown;

  static RunState parse(Object? raw) {
    for (final s in values) {
      if (s.name == raw) return s;
    }
    return unknown;
  }

  String get label => switch (this) {
    running => 'Running',
    paused => 'Paused',
    restarting => 'Restarting',
    exited => 'Exited',
    created => 'Created',
    dead => 'Dead',
    removing => 'Removing',
    unknown => 'Unknown',
  };
}

enum Health {
  none,
  starting,
  healthy,
  unhealthy;

  static Health parse(Object? raw) {
    for (final h in values) {
      if (h.name == raw) return h;
    }
    return none;
  }
}

@immutable
class PortMapping {
  const PortMapping({
    required this.privatePort,
    required this.type,
    this.publicPort,
    this.ip,
  });

  final int privatePort;
  final int? publicPort;
  final String type;
  final String? ip;

  String get label => publicPort != null
      ? '$publicPort→$privatePort/$type'
      : '$privatePort/$type';
}

/// One row of `GET /containers/json`.
@immutable
class ContainerSummary {
  const ContainerSummary({
    required this.id,
    required this.name,
    required this.image,
    required this.state,
    required this.status,
    required this.health,
    required this.created,
    required this.ports,
    this.exitCode,
    this.imageId = '',
    this.networks = const [],
    this.labels = const {},
  });

  final String id;
  final String name;
  final String image;
  final RunState state;

  /// Docker's human readable status, e.g. "Up 3 hours (healthy)".
  final String status;
  final Health health;
  final DateTime created;
  final List<PortMapping> ports;
  final int? exitCode;

  /// `sha256:…` of the image the container was created from.
  final String imageId;

  /// Names of the networks it is attached to.
  final List<String> networks;
  final Map<String, String> labels;

  String? get composeProject => labels['com.docker.compose.project'];
  String? get composeService => labels['com.docker.compose.service'];

  /// A Kubernetes control-plane or add-on pod (what Docker Desktop calls a
  /// "system container"), as opposed to the user's own workloads.
  bool get isKubeSystem =>
      labels['io.kubernetes.pod.namespace'] == 'kube-system' ||
      (name.startsWith('k8s_') && name.contains('_kube-system_'));

  String get shortId => id.length > 12 ? id.substring(0, 12) : id;

  bool get isRunning => state == RunState.running;

  /// Something an operator should look at first.
  ///
  /// A non-zero exit only counts while it is recent: hosts accumulate old
  /// stopped containers, and flagging all of them would bury live problems.
  bool get needsAttention =>
      health == Health.unhealthy ||
      state == RunState.restarting ||
      state == RunState.dead ||
      (state == RunState.exited && failedRecently);

  /// Exited with an error code in the last day. 130 (SIGINT) and 143 (SIGTERM)
  /// are what a normal `docker stop` produces, so they are not failures.
  bool get failedRecently {
    final code = exitCode;
    if (code == null || code == 0 || code == 130 || code == 143) return false;
    return _recentAgo.hasMatch(status);
  }

  // "Exited (1) 5 minutes ago", "... About an hour ago", "... 3 hours ago".
  static final _recentAgo = RegExp(
    r'\) (?:less than a second|\d+ seconds?|about a minute|\d+ minutes?|about an hour|\d+ hours?) ago',
    caseSensitive: false,
  );

  static final _exitCodePattern = RegExp(r'Exited \((-?\d+)\)');

  factory ContainerSummary.fromJson(Map<String, dynamic> json) {
    final names = (json['Names'] as List?)?.cast<String>() ?? const [];
    final rawName = names.isNotEmpty ? names.first : (json['Id'] as String);
    final status = (json['Status'] as String?) ?? '';
    final health = status.contains('(unhealthy)')
        ? Health.unhealthy
        : status.contains('(healthy)')
        ? Health.healthy
        : status.contains('(health: starting)')
        ? Health.starting
        : Health.none;

    // The API lists IPv4 and IPv6 bindings separately; collapse them.
    final seen = <String>{};
    final ports = <PortMapping>[];
    for (final p in (json['Ports'] as List? ?? const [])) {
      final m = PortMapping(
        privatePort: p['PrivatePort'] as int,
        publicPort: p['PublicPort'] as int?,
        type: (p['Type'] as String?) ?? 'tcp',
        ip: p['IP'] as String?,
      );
      if (seen.add('${m.publicPort}:${m.privatePort}/${m.type}')) ports.add(m);
    }
    ports.sort((a, b) => a.privatePort.compareTo(b.privatePort));

    final exit = _exitCodePattern.firstMatch(status)?.group(1);
    return ContainerSummary(
      id: json['Id'] as String,
      name: rawName.startsWith('/') ? rawName.substring(1) : rawName,
      image: (json['Image'] as String?) ?? '',
      state: RunState.parse(json['State']),
      status: status,
      health: health,
      created: DateTime.fromMillisecondsSinceEpoch(
        ((json['Created'] as num?) ?? 0).toInt() * 1000,
      ),
      ports: ports,
      exitCode: exit == null ? null : int.parse(exit),
      imageId: (json['ImageID'] as String?) ?? '',
      networks:
          (((json['NetworkSettings'] as Map?)?['Networks'] as Map?)?.keys
              .cast<String>()
              .toList()) ??
          const [],
      labels: ((json['Labels'] as Map?) ?? const {}).cast<String, String>(),
    );
  }
}

/// Selected fields of `GET /info`.
@immutable
class HostInfo {
  const HostInfo({
    required this.name,
    required this.serverVersion,
    required this.cpuCount,
    required this.memoryBytes,
    required this.os,
    this.kernelVersion = '',
    this.architecture = '',
    this.storageDriver = '',
    this.cgroupDriver = '',
    this.cgroupVersion = '',
    this.loggingDriver = '',
    this.defaultRuntime = '',
    this.runtimes = const [],
    this.rootDir = '',
    this.liveRestore = false,
    this.registryMirrors = const [],
    this.insecureRegistries = const [],
    this.securityOptions = const [],
    this.httpProxy = '',
    this.httpsProxy = '',
    this.noProxy = '',
    this.addressPools = const [],
    this.containers = 0,
    this.containersRunning = 0,
    this.containersPaused = 0,
    this.containersStopped = 0,
    this.images = 0,
  });

  final String name;
  final String serverVersion;
  final int cpuCount;
  final int memoryBytes;
  final String os;
  final String kernelVersion;
  final String architecture;
  final String storageDriver;
  final String cgroupDriver;
  final String cgroupVersion;
  final String loggingDriver;
  final String defaultRuntime;
  final List<String> runtimes;
  final String rootDir;
  final bool liveRestore;
  final List<String> registryMirrors;
  final List<String> insecureRegistries;
  final List<String> securityOptions;
  final String httpProxy;
  final String httpsProxy;
  final String noProxy;

  /// Where new networks get their subnets, as `base/size` (e.g. `10.0.0.0/8/24`).
  final List<String> addressPools;
  final int containers;
  final int containersRunning;
  final int containersPaused;
  final int containersStopped;
  final int images;

  factory HostInfo.fromJson(Map<String, dynamic> json) => HostInfo(
    name: (json['Name'] as String?) ?? 'docker',
    serverVersion: (json['ServerVersion'] as String?) ?? '',
    cpuCount: (json['NCPU'] as num?)?.toInt() ?? 0,
    memoryBytes: (json['MemTotal'] as num?)?.toInt() ?? 0,
    os: (json['OperatingSystem'] as String?) ?? '',
    kernelVersion: (json['KernelVersion'] as String?) ?? '',
    architecture: (json['Architecture'] as String?) ?? '',
    storageDriver: (json['Driver'] as String?) ?? '',
    cgroupDriver: (json['CgroupDriver'] as String?) ?? '',
    cgroupVersion: (json['CgroupVersion'] as String?) ?? '',
    loggingDriver: (json['LoggingDriver'] as String?) ?? '',
    defaultRuntime: (json['DefaultRuntime'] as String?) ?? '',
    runtimes: [
      if (json['Runtimes'] is Map)
        ...(json['Runtimes'] as Map).keys.cast<String>(),
    ]..sort(),
    rootDir: (json['DockerRootDir'] as String?) ?? '',
    liveRestore: json['LiveRestoreEnabled'] == true,
    registryMirrors: _strings((json['RegistryConfig'] as Map?)?['Mirrors']),
    insecureRegistries: _strings(
      (json['RegistryConfig'] as Map?)?['InsecureRegistryCIDRs'],
    ),
    securityOptions: _strings(json['SecurityOptions']),
    httpProxy: (json['HttpProxy'] as String?) ?? '',
    httpsProxy: (json['HttpsProxy'] as String?) ?? '',
    noProxy: (json['NoProxy'] as String?) ?? '',
    addressPools: [
      if (json['DefaultAddressPools'] is List)
        for (final p in json['DefaultAddressPools'] as List)
          if (p is Map && p['Base'] != null) '${p['Base']}/${p['Size']}',
    ],
    containers: (json['Containers'] as num?)?.toInt() ?? 0,
    containersRunning: (json['ContainersRunning'] as num?)?.toInt() ?? 0,
    containersPaused: (json['ContainersPaused'] as num?)?.toInt() ?? 0,
    containersStopped: (json['ContainersStopped'] as num?)?.toInt() ?? 0,
    images: (json['Images'] as num?)?.toInt() ?? 0,
  );

  static List<String> _strings(Object? v) => [
    if (v is List)
      for (final e in v) '$e',
  ];
}

/// Details from `GET /containers/{id}/json` that the list does not carry.
@immutable
class ContainerDetail {
  const ContainerDetail({
    required this.id,
    required this.name,
    required this.image,
    required this.command,
    required this.tty,
    required this.state,
    required this.health,
    required this.exitCode,
    required this.oomKilled,
    required this.restartCount,
    required this.restartPolicy,
    required this.startedAt,
    required this.finishedAt,
    required this.networks,
    required this.mountCount,
    required this.failingStreak,
    required this.lastHealthOutput,
    this.env = const [],
    this.mounts = const [],
    this.labels = const {},
  });

  final String id;
  final String name;
  final String image;
  final String command;
  final bool tty;
  final RunState state;
  final Health health;
  final int exitCode;
  final bool oomKilled;
  final int restartCount;
  final String restartPolicy;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final List<String> networks;
  final int mountCount;
  final int failingStreak;
  final String? lastHealthOutput;

  /// `KEY=value` lines. Often secrets; the UI masks values by default.
  final List<String> env;
  final List<MountInfo> mounts;
  final Map<String, String> labels;

  static DateTime? _time(Object? raw) {
    if (raw is! String) return null;
    final t = DateTime.tryParse(raw);
    // Docker uses 0001-01-01 for "never".
    return (t == null || t.year < 1971) ? null : t.toLocal();
  }

  factory ContainerDetail.fromJson(Map<String, dynamic> json) {
    final state = (json['State'] as Map?)?.cast<String, dynamic>() ?? const {};
    final config =
        (json['Config'] as Map?)?.cast<String, dynamic>() ?? const {};
    final host =
        (json['HostConfig'] as Map?)?.cast<String, dynamic>() ?? const {};
    final health = (state['Health'] as Map?)?.cast<String, dynamic>();
    final healthLog = (health?['Log'] as List?) ?? const [];
    final cmd = [
      ...((config['Entrypoint'] as List?) ?? const []),
      ...((config['Cmd'] as List?) ?? const []),
    ].join(' ');
    final name = (json['Name'] as String?) ?? '';
    return ContainerDetail(
      id: json['Id'] as String,
      name: name.startsWith('/') ? name.substring(1) : name,
      image: (config['Image'] as String?) ?? '',
      command: cmd,
      tty: config['Tty'] == true,
      state: RunState.parse(state['Status']),
      health: Health.parse(health?['Status']),
      exitCode: (state['ExitCode'] as num?)?.toInt() ?? 0,
      oomKilled: state['OOMKilled'] == true,
      restartCount: (json['RestartCount'] as num?)?.toInt() ?? 0,
      restartPolicy:
          ((host['RestartPolicy'] as Map?)?['Name'] as String?)?.isNotEmpty ==
              true
          ? (host['RestartPolicy'] as Map)['Name'] as String
          : 'no',
      startedAt: _time(state['StartedAt']),
      finishedAt: _time(state['FinishedAt']),
      networks:
          ((json['NetworkSettings'] as Map?)?['Networks'] as Map?)?.keys
              .cast<String>()
              .toList() ??
          const [],
      mountCount: (json['Mounts'] as List?)?.length ?? 0,
      failingStreak: (health?['FailingStreak'] as num?)?.toInt() ?? 0,
      lastHealthOutput: healthLog.isEmpty
          ? null
          : ((healthLog.last as Map)['Output'] as String?)?.trim(),
      env: ((config['Env'] as List?) ?? const []).cast<String>(),
      mounts: [
        for (final m in (json['Mounts'] as List?) ?? const [])
          MountInfo.fromJson((m as Map).cast<String, dynamic>()),
      ],
      labels: ((config['Labels'] as Map?) ?? const {}).cast<String, String>(),
    );
  }
}

@immutable
class MountInfo {
  const MountInfo({
    required this.type,
    required this.source,
    required this.target,
    required this.readWrite,
  });

  /// `bind`, `volume` or `tmpfs`.
  final String type;

  /// Host path, or the volume name.
  final String source;
  final String target;
  final bool readWrite;

  factory MountInfo.fromJson(Map<String, dynamic> j) {
    final type = (j['Type'] as String?) ?? 'bind';
    return MountInfo(
      type: type,
      source: type == 'volume'
          ? ((j['Name'] as String?) ?? (j['Source'] as String?) ?? '')
          : ((j['Source'] as String?) ?? ''),
      target: (j['Destination'] as String?) ?? '',
      readWrite: j['RW'] != false,
    );
  }
}

enum LogStream { stdout, stderr }

@immutable
class LogLine {
  const LogLine(this.stream, this.text, {this.timestamp});
  final LogStream stream;
  final String text;
  final DateTime? timestamp;
}

/// One entry from Docker's `/events` stream.
@immutable
class DockerEvent {
  const DockerEvent({
    required this.type,
    required this.action,
    required this.id,
    required this.time,
  });

  factory DockerEvent.fromJson(Map<String, dynamic> j) {
    final actor = j['Actor'];
    final seconds = j['time'];
    return DockerEvent(
      type: '${j['Type'] ?? ''}',
      // "exec_start: sh -c ..." and "health_status: healthy" carry a suffix.
      action: '${j['Action'] ?? j['status'] ?? ''}'.split(':').first,
      id: '${(actor is Map ? actor['ID'] : null) ?? j['id'] ?? ''}',
      time: seconds is num
          ? DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round())
          : DateTime.now(),
    );
  }

  final String type;
  final String action;
  final String id;
  final DateTime time;

  static const _stateActions = {
    'create',
    'start',
    'restart',
    'die',
    'stop',
    'kill',
    'pause',
    'unpause',
    'destroy',
    'rename',
    'oom',
    'update',
    'health_status',
  };

  /// True when the container list or a state/health badge may have changed.
  /// Exec, attach and resize events fire constantly and change nothing.
  bool get changesState =>
      type == 'container' && _stateActions.contains(action);
}
