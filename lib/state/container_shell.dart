import 'dart:async';
import 'dart:convert';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:xterm/xterm.dart';

import '../data/docker_api.dart';
import '../data/docker_exception.dart';
import '../data/exec_session.dart';
import 'state_util.dart';

enum ShellPhase { connecting, connected, ended, failed }

class ShellStatus {
  const ShellStatus({
    this.phase = ShellPhase.connecting,
    this.error,
    this.exitCode,
  });
  final ShellPhase phase;
  final DockerException? error;

  /// Set when the shell has ended on its own.
  final int? exitCode;

  ShellStatus copyWith({
    ShellPhase? phase,
    Object? error = keep,
    Object? exitCode = keep,
  }) => ShellStatus(
    phase: phase ?? this.phase,
    error: pick<DockerException>(error, this.error),
    exitCode: pick<int>(exitCode, this.exitCode),
  );
}

/// One interactive shell in a container: owns the terminal emulator and the
/// exec session behind it, and wires keystrokes, output and resizes together.
class ContainerShell extends Cubit<ShellStatus> {
  ContainerShell(this._api, this.containerId, {this.command})
    : super(const ShellStatus());

  final DockerApi _api;
  final String containerId;

  /// Runs this instead of the default shell.
  final List<String>? command;

  final Terminal terminal = Terminal(maxLines: 10000);

  ShellPhase get phase => state.phase;
  DockerException? get error => state.error;
  int? get exitCode => state.exitCode;

  ExecSession? _session;
  StreamSubscription<String>? _sub;
  int _generation = 0;

  bool get live => phase == ShellPhase.connected;

  void _emit(ShellStatus s) {
    if (!isClosed) emit(s);
  }

  /// Opens a session; a previous one is closed first, so this is also
  /// "reconnect".
  Future<void> connect() async {
    final gen = ++_generation;
    _teardown();
    if (isClosed) return;
    _emit(const ShellStatus(phase: ShellPhase.connecting));
    // Wipe screen and scrollback: a new session starts clean.
    terminal.write('\x1b[2J\x1b[3J\x1b[H');
    try {
      final session = await _api.startExec(
        containerId,
        command: command,
        cols: terminal.viewWidth,
        rows: terminal.viewHeight,
      );
      if (isClosed || gen != _generation) {
        await session.close();
        return;
      }
      _session = session;
      terminal.onOutput = (data) => session.write(utf8.encode(data));
      terminal.onResize = (w, h, _, _) => unawaited(session.resize(w, h));
      // A stream decoder keeps multi-byte characters whole across chunks.
      _sub = utf8.decoder
          .bind(session.output)
          .listen(
            terminal.write,
            onError: (Object e) => _finish(gen, e),
            onDone: () => _finish(gen, null),
          );
      _emit(state.copyWith(phase: ShellPhase.connected));
    } on DockerException catch (e) {
      if (gen != _generation || isClosed) return;
      _emit(state.copyWith(phase: ShellPhase.failed, error: e));
    }
  }

  Future<void> _finish(int gen, Object? err) async {
    if (isClosed || gen != _generation) return;
    final session = _session;
    DockerException? failure = err is DockerException ? err : null;
    int? code;
    try {
      code = await session?.exitCode();
    } on DockerException {
      code = null;
    }
    if (isClosed || gen != _generation) return;
    _emit(
      state.copyWith(
        phase: err == null ? ShellPhase.ended : ShellPhase.failed,
        error: failure ?? state.error,
        exitCode: code,
      ),
    );
  }

  /// Sends [text] as if typed (the paste button, and the touch keys).
  void send(String text) => terminal.textInput(text);

  /// Drops the old session without waiting for it: cancelling a stream can
  /// take a turn of the event loop, and reconnecting must never stall on that.
  void _teardown() {
    terminal.onOutput = null;
    terminal.onResize = null;
    final sub = _sub;
    final session = _session;
    _sub = null;
    _session = null;
    if (sub != null) unawaited(sub.cancel());
    if (session != null) unawaited(session.close());
  }

  @override
  Future<void> close() {
    _teardown();
    return super.close();
  }
}
