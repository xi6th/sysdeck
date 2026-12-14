/// Everything the System pages show, sampled from the local machine.
class HostInfo {
  const HostInfo({
    required this.hostname,
    required this.os,
    required this.kernel,
    required this.cpuModel,
  });
  final String hostname;
  final String os;
  final String kernel;
  final String cpuModel;
}

class DiskUsage {
  const DiskUsage({
    required this.device,
    required this.mount,
    required this.fs,
    required this.total,
    required this.used,
  });
  final String device;
  final String mount;
  final String fs;
  final int total;
  final int used;
  double get fraction => total == 0 ? 0 : used / total;
}

/// Throughput of one whole disk (not its partitions).
class DiskIo {
  const DiskIo(this.name, this.readRate, this.writeRate);
  final String name;
  final double readRate;
  final double writeRate;
}

class NetIface {
  const NetIface({
    required this.name,
    required this.up,
    required this.rxBytes,
    required this.txBytes,
    required this.rxRate,
    required this.txRate,
    required this.rxErrors,
    required this.txErrors,
  });
  final String name;
  final bool up;
  final int rxBytes;
  final int txBytes;
  final double rxRate;
  final double txRate;
  final int rxErrors;
  final int txErrors;

  bool get loopback => name == 'lo';

  /// Interfaces Docker and virtualisation create, as opposed to real links.
  bool get virtual =>
      name.startsWith('veth') ||
      name.startsWith('br-') ||
      name.startsWith('docker') ||
      name.startsWith('virbr') ||
      name.startsWith('vnet') ||
      name.startsWith('tap');
}

class TempSensor {
  const TempSensor({
    required this.chip,
    required this.label,
    required this.celsius,
    this.high,
    this.critical,
  });
  final String chip;
  final String label;
  final double celsius;
  final double? high;
  final double? critical;
}

class FanSensor {
  const FanSensor(this.chip, this.label, this.rpm);
  final String chip;
  final String label;
  final int rpm;
}

class BatteryInfo {
  const BatteryInfo({
    required this.name,
    required this.percent,
    required this.status,
    this.onAc,
  });
  final String name;
  final int percent;

  /// Charging, Discharging, Full…
  final String status;
  final bool? onAc;
}

class ListeningPort {
  const ListeningPort({
    required this.proto,
    required this.address,
    required this.port,
    this.process,
    this.pid,
  });
  final String proto;
  final String address;
  final int port;
  final String? process;
  final int? pid;

  /// Reachable from other machines, not just this one.
  bool get exposed =>
      !(address.startsWith('127.') ||
          address == '::1' ||
          address == 'localhost');
}

class ServiceUnit {
  const ServiceUnit({
    required this.name,
    required this.load,
    required this.active,
    required this.sub,
    required this.description,
  });
  final String name;
  final String load;
  final String active;
  final String sub;
  final String description;

  bool get failed => active == 'failed' || load == 'error';
  bool get running => sub == 'running';
}

class HostSnapshot {
  const HostSnapshot({
    required this.info,
    required this.at,
    required this.cpuPercent,
    required this.cores,
    required this.perCore,
    required this.memTotal,
    required this.memUsed,
    required this.memCached,
    required this.swapTotal,
    required this.swapUsed,
    required this.load1,
    required this.load5,
    required this.load15,
    required this.uptime,
    required this.disks,
    required this.diskIo,
    required this.nets,
    required this.temps,
    required this.fans,
    required this.batteries,
    required this.processCount,
  });

  final HostInfo info;
  final DateTime at;
  final double cpuPercent;
  final int cores;
  final List<double> perCore;
  final int memTotal;
  final int memUsed;
  final int memCached;
  final int swapTotal;
  final int swapUsed;
  final double load1;
  final double load5;
  final double load15;
  final Duration uptime;
  final List<DiskUsage> disks;
  final List<DiskIo> diskIo;
  final List<NetIface> nets;
  final List<TempSensor> temps;
  final List<FanSensor> fans;
  final List<BatteryInfo> batteries;
  final int processCount;

  double get memFraction => memTotal == 0 ? 0 : memUsed / memTotal;
  double get swapFraction => swapTotal == 0 ? 0 : swapUsed / swapTotal;

  double get rxRate =>
      nets.where((n) => !n.loopback).fold(0.0, (a, n) => a + n.rxRate);
  double get txRate =>
      nets.where((n) => !n.loopback).fold(0.0, (a, n) => a + n.txRate);
  double get diskRead => diskIo.fold(0.0, (a, d) => a + d.readRate);
  double get diskWrite => diskIo.fold(0.0, (a, d) => a + d.writeRate);

  TempSensor? get hottest {
    TempSensor? h;
    for (final t in temps) {
      if (h == null || t.celsius > h.celsius) h = t;
    }
    return h;
  }
}
