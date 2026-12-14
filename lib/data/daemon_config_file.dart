import 'daemon_config_file_stub.dart'
    if (dart.library.io) 'daemon_config_file_io.dart'
    as impl;

/// The Docker daemon's `daemon.json` on this machine.
abstract class DaemonConfigFile {
  String get path;

  /// The file's text, or null if it does not exist yet.
  Future<String?> read();

  /// Replaces the file, keeping the old one as `daemon.json.bak`. Throws a
  /// [DaemonConfigException] with a plain explanation when it cannot.
  Future<void> write(String text);
}

class DaemonConfigException implements Exception {
  const DaemonConfigException(this.message);
  final String message;
  @override
  String toString() => message;
}

DaemonConfigFile createDaemonConfigFile() => impl.createDaemonConfigFile();
