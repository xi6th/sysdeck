import '../models/disk_scan.dart';
import 'disk_scanner_stub.dart'
    if (dart.library.io) 'disk_scanner_io.dart'
    as impl;

/// Finds what is using disk space and opens it in the file manager.
/// Read-only: nothing is ever deleted or changed.
abstract class DiskScanner {
  factory DiskScanner() => impl.createDiskScanner();

  bool get supported;

  /// The user's home folder, where scans start.
  String get home;

  /// Sizes of the files and folders directly inside [path], biggest first,
  /// streamed as `du` finds them. Cancel the subscription to stop `du`.
  Stream<ScanUpdate> scan(String path);

  /// The biggest individual files anywhere under [path].
  Stream<ScanUpdate> biggestFiles(
    String path, {
    int minBytes = 50 << 20,
    int limit = 100,
  });

  /// Every drive and partition, mounted or not (`lsblk`).
  Future<List<BlockDisk>> blockDevices();

  /// Mounts [device] the way the desktop does (`udisksctl`, which asks for
  /// permission when needed) and returns where it landed.
  Future<String> mount(String device);

  /// Unmounts [device] the same way.
  Future<void> unmount(String device);

  /// Shows [path] in the file manager: folders open, files are selected in
  /// their folder. Returns false when nothing could be opened.
  Future<bool> reveal(String path);
}
