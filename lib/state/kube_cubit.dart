import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/kubectl.dart';
import '../models/kube.dart';

class KubeCubitState {
  const KubeCubitState({this.status = const KubeStatus(), this.busy = false});
  final KubeStatus status;
  final bool busy;

  KubeCubitState copyWith({KubeStatus? status, bool? busy}) =>
      KubeCubitState(status: status ?? this.status, busy: busy ?? this.busy);
}

/// Looks at the cluster `kubectl` is pointed at. It only reads: starting or
/// stopping a cluster belongs to Docker Desktop, kind, minikube and the like.
class KubeCubit extends Cubit<KubeCubitState> {
  KubeCubit({Kubectl? kubectl})
    : _kubectl = kubectl ?? createKubectl(),
      super(const KubeCubitState());

  final Kubectl _kubectl;

  KubeStatus get status => state.status;
  bool get busy => state.busy;

  static String _firstLine(String s) => s
      .trim()
      .split('\n')
      .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');

  void _set(KubeStatus s) {
    if (!isClosed) emit(state.copyWith(status: s));
  }

  Future<void> refresh() async {
    if (state.busy) return;
    emit(state.copyWith(busy: true));
    try {
      final v = await _kubectl(['version', '--client', '-o', 'json']);
      if (v.exitCode == kubectlNotFound) {
        _set(
          KubeStatus(state: KubeState.noKubectl, detail: _firstLine(v.stderr)),
        );
        return;
      }
      final client = KubeStatus.parseClientVersion(v.stdout);
      final ctx = await _kubectl(['config', 'current-context']);
      final name = ctx.stdout.trim();
      if (!ctx.ok || name.isEmpty) {
        _set(
          KubeStatus(
            state: KubeState.noContext,
            clientVersion: client,
            detail: _firstLine(ctx.stderr),
          ),
        );
        return;
      }
      final nodes = await _kubectl([
        'get',
        'nodes',
        '-o',
        'json',
        '--request-timeout=8s',
      ]);
      _set(
        nodes.ok
            ? KubeStatus(
                state: KubeState.ready,
                clientVersion: client,
                context: name,
                nodes: KubeStatus.parseNodes(nodes.stdout),
              )
            : KubeStatus(
                state: KubeState.unreachable,
                clientVersion: client,
                context: name,
                detail: _firstLine(nodes.stderr),
              ),
      );
    } finally {
      if (!isClosed) emit(state.copyWith(busy: false));
    }
  }
}
