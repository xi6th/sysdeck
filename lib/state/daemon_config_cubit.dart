import 'dart:convert';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/daemon_config_file.dart';
import 'state_util.dart';

class DaemonConfigState {
  const DaemonConfigState({
    this.saved,
    this.loaded = false,
    this.busy = false,
    this.error,
    this.justSaved = false,
  });

  /// What is on disk; null when the file does not exist.
  final String? saved;
  final bool loaded;
  final bool busy;

  /// A problem reading or writing the file (not a problem with the text).
  final String? error;

  /// True from a successful save until the next load or edit.
  final bool justSaved;

  DaemonConfigState copyWith({
    Object? saved = keep,
    bool? loaded,
    bool? busy,
    Object? error = keep,
    bool? justSaved,
  }) => DaemonConfigState(
    saved: pick<String>(saved, this.saved),
    loaded: loaded ?? this.loaded,
    busy: busy ?? this.busy,
    error: pick<String>(error, this.error),
    justSaved: justSaved ?? this.justSaved,
  );
}

/// Reads, checks and saves the daemon's `daemon.json`. Saving does not apply
/// anything: the daemon only reads the file when it starts.
class DaemonConfigCubit extends Cubit<DaemonConfigState> {
  DaemonConfigCubit({DaemonConfigFile? file})
    : _file = file ?? createDaemonConfigFile(),
      super(const DaemonConfigState());

  final DaemonConfigFile _file;

  String get path => _file.path;
  bool get loaded => state.loaded;
  bool get busy => state.busy;
  bool get exists => state.saved != null;

  /// What is on disk now ('' when there is no file).
  String get savedText => state.saved ?? '';
  String? get error => state.error;
  bool get justSaved => state.justSaved;

  /// Null if [text] is acceptable: empty, or one JSON object.
  static String? validate(String text) {
    if (text.trim().isEmpty) return null;
    try {
      final v = jsonDecode(text);
      return v is Map ? null : 'daemon.json must be a JSON object, like { }.';
    } on FormatException catch (e) {
      return 'Not valid JSON: ${e.message}';
    }
  }

  /// Indented, with keys in the order they were written.
  static String pretty(String text) {
    if (text.trim().isEmpty) return '';
    return '${const JsonEncoder.withIndent('  ').convert(jsonDecode(text))}\n';
  }

  void _emit(DaemonConfigState s) {
    if (!isClosed) emit(s);
  }

  Future<void> load() async {
    if (state.busy) return;
    _emit(state.copyWith(busy: true, justSaved: false));
    try {
      final text = await _file.read();
      _emit(state.copyWith(saved: text, error: null));
    } on DaemonConfigException catch (e) {
      _emit(state.copyWith(error: e.message));
    } finally {
      _emit(state.copyWith(loaded: true, busy: false));
    }
  }

  /// Returns true once the text is on disk.
  Future<bool> save(String text) async {
    final bad = validate(text);
    if (bad != null || state.busy) return false;
    _emit(state.copyWith(busy: true));
    try {
      final out = text.trim().isEmpty ? '{}\n' : pretty(text);
      await _file.write(out);
      _emit(state.copyWith(saved: out, error: null, justSaved: true));
      return true;
    } on DaemonConfigException catch (e) {
      _emit(state.copyWith(error: e.message));
      return false;
    } finally {
      _emit(state.copyWith(busy: false));
    }
  }
}
