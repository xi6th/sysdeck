import 'dart:io';

import 'daemon_config_file.dart';

DaemonConfigFile createDaemonConfigFile() => _IoFile(_defaultPath());

/// Where the daemon looks: the system file, or the user's when running
/// rootless and only that one exists.
String _defaultPath() {
  final env = Platform.environment;
  if (Platform.isWindows) {
    return '${env['ProgramData'] ?? r'C:\ProgramData'}\\docker\\config\\daemon.json';
  }
  final home = env['HOME'] ?? '';
  if (Platform.isMacOS) return '$home/.docker/daemon.json';
  const system = '/etc/docker/daemon.json';
  final user =
      '${env['XDG_CONFIG_HOME'] ?? '$home/.config'}/docker/daemon.json';
  if (!File(system).existsSync() && File(user).existsSync()) return user;
  return system;
}

class _IoFile implements DaemonConfigFile {
  _IoFile(this.path);
  @override
  final String path;

  @override
  Future<String?> read() async {
    final f = File(path);
    try {
      if (!await f.exists()) return null;
      return await f.readAsString();
    } on FileSystemException catch (e) {
      throw DaemonConfigException(_why('read', e));
    }
  }

  @override
  Future<void> write(String text) async {
    final f = File(path);
    try {
      if (await f.exists()) await f.copy('$path.bak');
      await f.parent.create(recursive: true);
      await f.writeAsString(text, flush: true);
    } on FileSystemException catch (e) {
      throw DaemonConfigException(_why('write', e));
    }
  }

  String _why(String verb, FileSystemException e) {
    final denied = (e.osError?.errorCode == 13 || e.osError?.errorCode == 5);
    return denied
        ? 'No permission to $verb $path. Edit it as an administrator '
              '(for example with sudo), then reload.'
        : 'Could not $verb $path: ${e.osError?.message ?? e.message}.';
  }
}
