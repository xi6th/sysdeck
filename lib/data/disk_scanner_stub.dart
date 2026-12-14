import '../models/disk_scan.dart';
import 'disk_scanner.dart';
import 'docker_exception.dart';

DiskScanner createDiskScanner() => _Unsupported();

class _Unsupported implements DiskScanner {
  static const _e = DockerException(
    DockerErrorKind.unsupported,
    'Disk analysis is not available here.',
  );
  @override
  bool get supported => false;
  @override
  String get home => '/';
  @override
  Stream<ScanUpdate> scan(String path) => Stream.error(_e);
  @override
  Stream<ScanUpdate> biggestFiles(
    String path, {
    int minBytes = 0,
    int limit = 0,
  }) => Stream.error(_e);
  @override
  Future<List<BlockDisk>> blockDevices() => Future.error(_e);
  @override
  Future<String> mount(String device) => Future.error(_e);
  @override
  Future<void> unmount(String device) => Future.error(_e);
  @override
  Future<bool> reveal(String path) async => false;
}
