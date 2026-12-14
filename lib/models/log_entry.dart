/// One line of the system journal.
class LogEntry {
  const LogEntry({
    required this.time,
    required this.priority,
    required this.source,
    required this.message,
    this.unit,
    this.pid,
  });

  final DateTime time;

  /// syslog priority: 0 emergency … 3 error, 4 warning … 7 debug.
  final int priority;

  /// The program that wrote it (`sshd`, `kernel`, `sudo`…).
  final String source;
  final String message;

  /// The systemd unit it ran under, when there was one.
  final String? unit;
  final int? pid;

  bool get isError => priority <= 3;
  bool get isWarning => priority == 4;
}

/// Kinds of activity worth a second look, found by reading the messages.
enum LogCategory {
  authFailure(
    'Failed logins',
    'Wrong passwords, unknown users and refused authentication.',
    severe: true,
  ),
  sudo(
    'Admin commands',
    'Commands run with sudo, and sudo attempts that were refused.',
  ),
  login('Logins', 'Sessions opened or closed for a user.'),
  accountChange(
    'Account changes',
    'Users or groups added, changed or removed; passwords changed.',
    severe: true,
  ),
  serviceFailure('Service failures', 'Services that failed to start or died.'),
  crash(
    'Crashes & out-of-memory',
    'Programs killed by the kernel or that dumped core.',
    severe: true,
  ),
  hardware(
    'Disk & hardware errors',
    'I/O errors, filesystem errors and hardware faults.',
    severe: true,
  ),
  usb('USB devices', 'Devices plugged in or removed.'),
  firewall('Firewall blocks', 'Connections the firewall dropped.');

  const LogCategory(this.label, this.what, {this.severe = false});
  final String label;
  final String what;

  /// Worth attention even when it happens once.
  final bool severe;
}

/// A message that keeps coming back, grouped by its shape.
class RecurringMessage {
  const RecurringMessage({
    required this.source,
    required this.pattern,
    required this.sample,
    required this.count,
    required this.priority,
    required this.first,
    required this.last,
  });
  final String source;

  /// The message with numbers and ids blurred out.
  final String pattern;

  /// A real example (the latest).
  final String sample;
  final int count;

  /// The most serious priority seen.
  final int priority;
  final DateTime first;
  final DateTime last;
}

class SourceStat {
  const SourceStat(this.name, this.count, this.errors, this.warnings);
  final String name;
  final int count;
  final int errors;
  final int warnings;
}

class TimeBucket {
  const TimeBucket(this.start, this.total, this.errors, this.warnings);
  final DateTime start;
  final int total;
  final int errors;
  final int warnings;
}

class CategoryStat {
  const CategoryStat(this.count, this.latest);
  final int count;

  /// The most recent few entries, newest first.
  final List<LogEntry> latest;
}

/// Everything learned from one read of the journal.
class LogAnalysis {
  const LogAnalysis({
    required this.entries,
    required this.from,
    required this.to,
    required this.errors,
    required this.warnings,
    required this.sources,
    required this.buckets,
    required this.recurring,
    required this.categories,
    required this.truncated,
    required this.limited,
    this.cursor,
  });

  /// Newest first.
  final List<LogEntry> entries;
  final DateTime from;
  final DateTime to;
  final int errors;
  final int warnings;
  final List<SourceStat> sources;
  final List<TimeBucket> buckets;
  final List<RecurringMessage> recurring;
  final Map<LogCategory, CategoryStat> categories;

  /// More existed than were read.
  final bool truncated;

  /// The user can only see their own messages, not the system's.
  final bool limited;

  /// Journal position of the newest entry, for reading only what is new.
  final String? cursor;

  static LogAnalysis empty({bool limited = false}) => LogAnalysis(
    entries: const [],
    from: DateTime.fromMillisecondsSinceEpoch(0),
    to: DateTime.fromMillisecondsSinceEpoch(0),
    errors: 0,
    warnings: 0,
    sources: const [],
    buckets: const [],
    recurring: const [],
    categories: const {},
    truncated: false,
    limited: limited,
  );
}

/// What arrived in the journal since a position.
class LogDelta {
  const LogDelta(this.entries, this.cursor);

  /// Newest first.
  final List<LogEntry> entries;
  final String? cursor;
}
