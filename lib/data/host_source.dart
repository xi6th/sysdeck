import '../models/host_metrics.dart';
import 'host_source_stub.dart'
    if (dart.library.io) 'host_source_io.dart'
    as impl;

/// Reads machine-wide metrics from the computer the app runs on. Read-only:
/// nothing here changes the system.
abstract class HostSource {
  factory HostSource() => impl.createHostSource();

  bool get supported;

  /// CPU, memory, disks, network and sensors. Rates are the change since
  /// the previous call, so the first call reports 0 for them.
  Future<HostSnapshot> read();

  /// Sockets listening for connections (`ss`).
  Future<List<ListeningPort>> ports();

  /// systemd service units (`systemctl`).
  Future<List<ServiceUnit>> services();
}
