import 'dart:convert';

/// One node of the cluster `kubectl` is pointed at.
class KubeNode {
  const KubeNode({
    required this.name,
    required this.ready,
    required this.version,
    required this.roles,
  });

  final String name;
  final bool ready;
  final String version;
  final List<String> roles;
}

enum KubeState {
  /// Not checked yet.
  unknown,

  /// `kubectl` is not installed.
  noKubectl,

  /// Installed, but no context is selected in the kubeconfig.
  noContext,

  /// A context is selected, but the cluster did not answer.
  unreachable,

  /// The cluster answered.
  ready,
}

/// What `kubectl` reports about the current context.
class KubeStatus {
  const KubeStatus({
    this.state = KubeState.unknown,
    this.clientVersion = '',
    this.context = '',
    this.nodes = const [],
    this.detail = '',
  });

  final KubeState state;
  final String clientVersion;
  final String context;
  final List<KubeNode> nodes;

  /// First line of kubectl's own error, when there is one.
  final String detail;

  /// `kubectl version --client -o json`; empty if it does not parse.
  static String parseClientVersion(String json) {
    try {
      final v = (jsonDecode(json) as Map)['clientVersion'];
      return v is Map ? (v['gitVersion'] as String? ?? '') : '';
    } on Object {
      return '';
    }
  }

  /// `kubectl get nodes -o json`; empty if it does not parse.
  static List<KubeNode> parseNodes(String json) {
    try {
      final items = (jsonDecode(json) as Map)['items'];
      if (items is! List) return const [];
      return [
        for (final n in items.whereType<Map>())
          () {
            final meta = (n['metadata'] as Map?) ?? const {};
            final status = (n['status'] as Map?) ?? const {};
            final labels = (meta['labels'] as Map?) ?? const {};
            final conditions = (status['conditions'] as List?) ?? const [];
            final ready = conditions.whereType<Map>().any(
              (c) => c['type'] == 'Ready' && c['status'] == 'True',
            );
            const prefix = 'node-role.kubernetes.io/';
            return KubeNode(
              name: (meta['name'] as String?) ?? '',
              ready: ready,
              version:
                  ((status['nodeInfo'] as Map?)?['kubeletVersion']
                      as String?) ??
                  '',
              roles: [
                for (final k in labels.keys.cast<String>())
                  if (k.startsWith(prefix)) k.substring(prefix.length),
              ]..sort(),
            );
          }(),
      ];
    } on Object {
      return const [];
    }
  }
}
