import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/docker_exception.dart';
import '../data/security_source.dart';
import '../models/security.dart';
import 'state_util.dart';

class SecurityState {
  const SecurityState({this.report, this.error, this.loading = false});
  final SecurityReport? report;
  final DockerException? error;
  final bool loading;

  SecurityState copyWith({
    Object? report = keep,
    Object? error = keep,
    bool? loading,
  }) => SecurityState(
    report: pick<SecurityReport>(report, this.report),
    error: pick<DockerException>(error, this.error),
    loading: loading ?? this.loading,
  );
}

/// The latest security review of this computer.
class SecurityCubit extends Cubit<SecurityState> {
  SecurityCubit(this.source) : super(const SecurityState());
  final SecuritySource source;

  bool get supported => source.supported;
  SecurityReport? get report => state.report;
  DockerException? get error => state.error;
  bool get loading => state.loading;
  int _generation = 0;

  Future<void> refresh() async {
    final gen = ++_generation;
    emit(state.copyWith(loading: true, error: null));
    try {
      final r = await source.read();
      if (gen != _generation || isClosed) return;
      emit(state.copyWith(report: r, loading: false));
    } on DockerException catch (e) {
      if (gen != _generation || isClosed) return;
      emit(state.copyWith(error: e, loading: false));
    } on Object catch (e) {
      if (gen != _generation || isClosed) return;
      emit(
        state.copyWith(
          error: DockerException(DockerErrorKind.server, '$e'),
          loading: false,
        ),
      );
    }
  }
}
