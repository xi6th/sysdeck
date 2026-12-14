import 'dart:typed_data';

/// An interactive command running inside a container, on a pseudo-terminal.
/// [output] is the terminal's raw byte stream (stdout and stderr merged).
abstract class ExecSession {
  Stream<Uint8List> get output;

  /// Keystrokes and pasted text, as bytes.
  void write(List<int> data);

  /// Tells the program the window size changed.
  Future<void> resize(int cols, int rows);

  /// The command's exit code once it has finished; null while it runs.
  Future<int?> exitCode();

  /// Ends the session and closes the connection.
  Future<void> close();
}
