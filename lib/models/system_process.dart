/// One process on the machine this app runs on.
class SystemProcess {
  const SystemProcess({
    required this.pid,
    required this.ppid,
    required this.name,
    required this.command,
    required this.user,
    required this.uid,
    required this.state,
    required this.threads,
    required this.rssBytes,
    required this.cpu,
    this.containerId,
  });

  final int pid;
  final int ppid;

  /// Short name (`comm`), e.g. "nginx".
  final String name;

  /// Full command line; the name in brackets for kernel threads.
  final String command;
  final String user;
  final int uid;

  /// Linux state letter: R running, S sleeping, D waiting on disk, Z zombie…
  final String state;
  final int threads;
  final int rssBytes;

  /// Percent of one core, as `top` shows it (can pass 100 on many cores).
  final double cpu;

  /// Full 64-character id when the process belongs to a Docker container.
  final String? containerId;

  bool get inContainer => containerId != null;
}

/// Machine-wide numbers shown above the list.
class HostStats {
  const HostStats({
    required this.cpuPercent,
    required this.cores,
    required this.memTotal,
    required this.memUsed,
    required this.load1,
    required this.load5,
    required this.load15,
    required this.uptime,
  });

  /// Busy share of all cores, 0–100.
  final double cpuPercent;
  final int cores;
  final int memTotal;
  final int memUsed;
  final double load1;
  final double load5;
  final double load15;
  final Duration uptime;

  double get memFraction => memTotal == 0 ? 0 : memUsed / memTotal;
}

class ProcessSnapshot {
  const ProcessSnapshot(this.processes, this.stats, this.selfPid, this.selfUid);
  final List<SystemProcess> processes;
  final HostStats stats;
  final int selfPid;
  final int selfUid;
}

/// Every process of one program (all the `chrome` processes, say), so the
/// total they use together is visible.
class ProcessGroup {
  ProcessGroup(this.name, this.members);
  final String name;
  final List<SystemProcess> members;

  int get count => members.length;
  double get cpu => members.fold(0.0, (n, p) => n + p.cpu);

  /// Resident memory added up. Pages shared between processes (libraries)
  /// are counted once per process, so a big group can read higher than the
  /// memory it really takes.
  int get rssBytes => members.fold(0, (n, p) => n + p.rssBytes);
  int get threads => members.fold(0, (n, p) => n + p.threads);
  int get firstPid => members.map((p) => p.pid).reduce((a, b) => a < b ? a : b);

  Set<String> get users => {for (final p in members) p.user};
  Set<String> get containerIds => {
    for (final p in members)
      if (p.containerId != null) p.containerId!,
  };

  /// The program's path, taken from its largest process.
  String get executable {
    final big = members.reduce((a, b) => a.rssBytes >= b.rssBytes ? a : b);
    final c = big.command;
    // Paths with spaces are cut at the first option, which is good enough.
    final end = c.indexOf(' ');
    return end <= 0 ? c : c.substring(0, end);
  }
}
