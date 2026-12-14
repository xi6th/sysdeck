import 'daemon_config_file.dart';

DaemonConfigFile createDaemonConfigFile() => _None();

class _None implements DaemonConfigFile {
  @override
  String get path => 'daemon.json';
  @override
  Future<String?> read() => Future.error(
    const DaemonConfigException(
      'Files on this machine are not reachable here.',
    ),
  );
  @override
  Future<void> write(String text) => read();
}
