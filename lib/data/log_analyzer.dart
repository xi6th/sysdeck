import 'dart:convert';

import '../models/log_entry.dart';

/// Reads `journalctl -o json` output (one JSON object per line) into
/// entries, newest first. Lines that are not JSON are skipped.
List<LogEntry> parseJournal(String raw) {
  final out = <LogEntry>[];
  for (final line in const LineSplitter().convert(raw)) {
    if (line.isEmpty || line.codeUnitAt(0) != 0x7B) continue;
    try {
      final m = jsonDecode(line);
      if (m is! Map) continue;
      final micros = int.tryParse('${m['__REALTIME_TIMESTAMP']}');
      if (micros == null) continue;
      String text(Object? v) => v is String ? v : '';
      var msg = m['MESSAGE'];
      msg = msg is String ? msg : '(binary message)';
      final source = [
        text(m['SYSLOG_IDENTIFIER']),
        text(m['_COMM']),
        text(m['_SYSTEMD_UNIT']),
      ].firstWhere((s) => s.isNotEmpty, orElse: () => 'unknown');
      final unit = text(m['_SYSTEMD_UNIT']);
      out.add(
        LogEntry(
          time: DateTime.fromMicrosecondsSinceEpoch(micros),
          priority: (int.tryParse('${m['PRIORITY']}') ?? 6).clamp(0, 7),
          source: source,
          message: msg.length > 600 ? '${msg.substring(0, 600)}…' : msg,
          unit: unit.isEmpty ? null : unit,
          pid: int.tryParse('${m['_PID']}'),
        ),
      );
    } on FormatException {
      continue;
    }
  }
  out.sort((a, b) => b.time.compareTo(a.time));
  return out;
}

final _patterns = <LogCategory, List<RegExp>>{
  LogCategory.authFailure: [
    RegExp(r'Failed password', caseSensitive: false),
    RegExp(r'authentication failure', caseSensitive: false),
    RegExp(r'Invalid user', caseSensitive: false),
    RegExp(r'incorrect password attempt', caseSensitive: false),
    RegExp(r'FAILED LOGIN'),
    RegExp(r'Failed publickey'),
    RegExp(r'maximum authentication attempts'),
    RegExp(r'user NOT in sudoers'),
  ],
  LogCategory.sudo: [RegExp(r'\bCOMMAND=')],
  LogCategory.login: [
    RegExp(r'^Accepted (password|publickey|keyboard)'),
    RegExp(r'session opened for user'),
    RegExp(r'^New session \d+ of user'),
    RegExp(r'^Session \d+ logged out'),
  ],
  LogCategory.accountChange: [
    RegExp(r'\b(new|delete) (user|group)\b', caseSensitive: false),
    RegExp(r'\b(useradd|userdel|usermod|groupadd|groupdel|groupmod)\b'),
    RegExp(r'password changed for'),
    RegExp(r'\bchange user\b|\badd .* to group\b'),
  ],
  LogCategory.serviceFailure: [
    RegExp(r'^Failed to start '),
    RegExp(r'Failed with result'),
    RegExp(r'entered failed state'),
    RegExp(r'Main process exited, code=(killed|exited), status=[1-9]'),
  ],
  LogCategory.crash: [
    RegExp(r'Out of memory', caseSensitive: false),
    RegExp(r'oom-kill|oom_reaper|Killed process', caseSensitive: false),
    RegExp(r'segfault'),
    RegExp(r'dumped core|core dumped', caseSensitive: false),
    RegExp(r'general protection fault|kernel BUG|Kernel panic'),
  ],
  LogCategory.hardware: [
    RegExp(r'I/O error', caseSensitive: false),
    RegExp(r'(EXT4|XFS|BTRFS|NTFS|ntfs3)-?fs.*error', caseSensitive: false),
    RegExp(r'Machine check|Hardware Error|critical medium error'),
    RegExp(r'SMART.*(fail|error)', caseSensitive: false),
    RegExp(r'nvme.*(timeout|reset|error)', caseSensitive: false),
  ],
  LogCategory.usb: [
    RegExp(r'New USB device found'),
    RegExp(r'USB disconnect'),
    RegExp(r'usb \d+-[\d.]+: new .*speed'),
  ],
  LogCategory.firewall: [
    RegExp(r'\[UFW BLOCK\]'),
    RegExp(r'IN=\S* OUT=\S* .*SRC=\d'),
  ],
};

/// Which kinds of activity a message belongs to (usually none or one).
List<LogCategory> categorize(LogEntry e) {
  final found = <LogCategory>[];
  for (final c in _patterns.entries) {
    if (c.key == LogCategory.sudo && e.source != 'sudo') continue;
    if (c.value.any((p) => p.hasMatch(e.message))) found.add(c.key);
  }
  // A refused sudo is a failed login, not an admin command.
  if (found.contains(LogCategory.authFailure)) {
    found.remove(LogCategory.sudo);
  }
  return found;
}

final _hex = RegExp(r'\b[0-9a-f]{8,}\b', caseSensitive: false);
final _num = RegExp(r'\d+');
final _quoted = RegExp(r'"[^"]*"|\x27[^\x27]*\x27');

/// The shape of a message: numbers, ids and quoted values blurred, so the
/// same complaint repeated with different details counts as one.
String blur(String message) => message
    .replaceAll(_quoted, '"…"')
    .replaceAll(_hex, '…')
    .replaceAll(_num, '#')
    .trim();

class _Basics {
  _Basics(this.errors, this.warnings, this.sources, this.buckets);
  final int errors;
  final int warnings;
  final List<SourceStat> sources;
  final List<TimeBucket> buckets;
}

/// The cheap summaries: counts, busiest programs and the activity chart.
_Basics _basics(
  List<LogEntry> entries,
  DateTime from,
  DateTime to,
  int bucketCount,
) {
  var errors = 0;
  var warnings = 0;
  final bySource = <String, List<int>>{};
  final span = to.difference(from).inMilliseconds;
  final width = span <= 0 ? 1 : (span / bucketCount).ceil();
  final total = List<int>.filled(bucketCount, 0);
  final errs = List<int>.filled(bucketCount, 0);
  final warns = List<int>.filled(bucketCount, 0);
  for (final e in entries) {
    if (e.isError) errors++;
    if (e.isWarning) warnings++;
    final s = bySource.putIfAbsent(e.source, () => [0, 0, 0]);
    s[0]++;
    if (e.isError) s[1]++;
    if (e.isWarning) s[2]++;
    final b = (e.time.difference(from).inMilliseconds / width).floor().clamp(
      0,
      bucketCount - 1,
    );
    total[b]++;
    if (e.isError) errs[b]++;
    if (e.isWarning) warns[b]++;
  }
  final sources =
      bySource.entries
          .map((e) => SourceStat(e.key, e.value[0], e.value[1], e.value[2]))
          .toList()
        ..sort((a, b) => b.count.compareTo(a.count));
  return _Basics(errors, warnings, sources, [
    for (var i = 0; i < bucketCount; i++)
      TimeBucket(
        from.add(Duration(milliseconds: width * i)),
        total[i],
        errs[i],
        warns[i],
      ),
  ]);
}

/// Turns entries (newest first) into the summaries the page shows.
LogAnalysis analyze(
  List<LogEntry> entries, {
  required DateTime from,
  required DateTime to,
  bool truncated = false,
  bool limited = false,
  int bucketCount = 48,
  String? cursor,
}) {
  final groups = <String, _Group>{};
  final cats = <LogCategory, List<LogEntry>>{};
  for (final e in entries) {
    if (e.priority <= 4) {
      final key = '${e.source}\u0000${blur(e.message)}';
      groups.putIfAbsent(key, () => _Group(e)).add(e);
    }
    for (final c in categorize(e)) {
      cats.putIfAbsent(c, () => []).add(e);
    }
  }
  final recurring =
      groups.values.where((g) => g.count >= 2).map((g) => g.done()).toList()
        ..sort((a, b) {
          final byCount = b.count.compareTo(a.count);
          return byCount != 0 ? byCount : a.priority.compareTo(b.priority);
        });
  final basics = _basics(entries, from, to, bucketCount);
  return LogAnalysis(
    entries: entries,
    from: from,
    to: to,
    errors: basics.errors,
    warnings: basics.warnings,
    sources: basics.sources,
    buckets: basics.buckets,
    recurring: recurring.take(30).toList(),
    categories: {
      for (final c in cats.entries)
        c.key: CategoryStat(c.value.length, c.value.take(5).toList()),
    },
    truncated: truncated,
    limited: limited,
    cursor: cursor,
  );
}

/// Adds [fresh] entries (newest first) to [old] without re-reading the
/// journal: counts and the chart are recounted (cheap), the pattern matching
/// runs only on what is new. Entries that fell out of the window are dropped.
LogAnalysis appendEntries(
  LogAnalysis old,
  List<LogEntry> fresh, {
  required DateTime to,
  required Duration range,
  String? cursor,
  int limit = 30000,
}) {
  var entries = [...fresh, ...old.entries];
  final from = old.truncated && entries.isNotEmpty
      ? entries.last.time
      : to.subtract(range);
  while (entries.isNotEmpty && entries.last.time.isBefore(from)) {
    entries.removeLast();
  }
  var truncated = old.truncated;
  if (entries.length > limit) {
    entries = entries.sublist(0, limit);
    truncated = true;
  }
  final basics = _basics(entries, from, to, old.buckets.length);

  final cats = <LogCategory, CategoryStat>{...old.categories};
  final found = <LogCategory, List<LogEntry>>{};
  final byKey = <String, _Group>{};
  for (final r in old.recurring) {
    final g = _Group.fromRecurring(r);
    byKey['${r.source}\u0000${r.pattern}'] = g;
  }
  for (final e in fresh) {
    for (final c in categorize(e)) {
      found.putIfAbsent(c, () => []).add(e);
    }
    if (e.priority <= 4) {
      final key = '${e.source}\u0000${blur(e.message)}';
      byKey.putIfAbsent(key, () => _Group(e, seed: false)).add(e);
    }
  }
  for (final f in found.entries) {
    final prev = cats[f.key];
    cats[f.key] = CategoryStat(
      (prev?.count ?? 0) + f.value.length,
      [...f.value, ...?prev?.latest].take(5).toList(),
    );
  }
  final recurring =
      byKey.values.where((g) => g.count >= 2).map((g) => g.done()).toList()
        ..sort((a, b) {
          final byCount = b.count.compareTo(a.count);
          return byCount != 0 ? byCount : a.priority.compareTo(b.priority);
        });
  return LogAnalysis(
    entries: entries,
    from: from,
    to: to,
    errors: basics.errors,
    warnings: basics.warnings,
    sources: basics.sources,
    buckets: basics.buckets,
    recurring: recurring.take(30).toList(),
    categories: cats,
    truncated: truncated,
    limited: old.limited,
    cursor: cursor ?? old.cursor,
  );
}

class _Group {
  _Group(LogEntry first, {bool seed = true})
    : source = first.source,
      pattern = blur(first.message),
      sample = first.message,
      priority = first.priority,
      first = first.time,
      last = first.time;

  _Group.fromRecurring(RecurringMessage r)
    : source = r.source,
      pattern = r.pattern,
      sample = r.sample,
      priority = r.priority,
      count = r.count,
      first = r.first,
      last = r.last;
  final String source;
  final String pattern;
  String sample;
  int priority;
  int count = 0;
  DateTime first;
  DateTime last;

  // Entries arrive newest first, so the first one seen is the latest.
  void add(LogEntry e) {
    count++;
    if (e.priority < priority) priority = e.priority;
    if (e.time.isBefore(first)) first = e.time;
    if (e.time.isAfter(last)) {
      last = e.time;
      sample = e.message;
    }
  }

  RecurringMessage done() => RecurringMessage(
    source: source,
    pattern: pattern,
    sample: sample,
    count: count,
    priority: priority,
    first: first,
    last: last,
  );
}

/// Parses and analyses in one step, so a whole journal read can run in an
/// isolate and only the summary comes back.
LogAnalysis analyzeRaw(
  String raw, {
  required DateTime from,
  required DateTime to,
  required bool truncated,
  required bool limited,
}) {
  final entries = parseJournal(raw);
  // When the read was cut short the chart should cover what was read.
  final start = truncated && entries.isNotEmpty ? entries.last.time : from;
  return analyze(
    entries,
    from: start,
    to: to,
    truncated: truncated,
    limited: limited,
    cursor: newestCursor(raw),
  );
}

/// The `__CURSOR` of the first entry in [raw] (the newest when read with `-r`).
String? newestCursor(String raw, {bool last = false}) {
  final lines = const LineSplitter().convert(raw).where((l) => l.isNotEmpty);
  if (lines.isEmpty) return null;
  try {
    final m = jsonDecode(last ? lines.last : lines.first);
    final c = m is Map ? m['__CURSOR'] : null;
    return c is String ? c : null;
  } on FormatException {
    return null;
  }
}
