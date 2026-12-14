import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import '../models/log_entry.dart';
import 'docker_exception.dart';
import 'log_analyzer.dart';
import 'log_source.dart';

LogSource createLogSource() => LinuxLogSource();

typedef LogRunner =
    Future<ProcessResult> Function(String exe, List<String> args);

Future<ProcessResult> _run0(String exe, List<String> args) =>
    Process.run(exe, args, stdoutEncoding: const SystemEncoding());

/// `journalctl` reader. Only the fields the analysis uses are requested, so
/// a day of logs stays small enough to hold and scan.
class LinuxLogSource implements LogSource {
  LinuxLogSource({LogRunner? run}) : _run = run ?? _run0;
  final LogRunner _run;

  @override
  bool get supported => Platform.isLinux;

  static const _fields =
      '--output-fields=MESSAGE,PRIORITY,SYSLOG_IDENTIFIER,_COMM,'
      '_SYSTEMD_UNIT,_PID';

  /// How this account can read the whole journal: directly (root, or the
  /// running session already has the `adm` / `systemd-journal` group), or
  /// through `sg` when the account was added to the group but the session
  /// predates it, so no sign-out is needed. Null means only its own messages.
  Future<_Access?> _access() async {
    try {
      final groups = '${(await _run('id', ['-Gn'])).stdout}'.split(
        RegExp(r'\s+'),
      );
      final uid = '${(await _run('id', ['-u'])).stdout}'.trim();
      if (uid == '0' ||
          groups.contains('adm') ||
          groups.contains('systemd-journal')) {
        return const _Access(null);
      }
      final me = '${(await _run('id', ['-un'])).stdout}'.trim();
      for (final g in const ['systemd-journal', 'adm']) {
        final r = await _run('getent', ['group', g]);
        if (r.exitCode != 0) continue;
        // name:x:gid:member,member
        final members = '${r.stdout}'.trim().split(':').last.split(',');
        if (members.contains(me)) return _Access(g);
      }
    } on ProcessException {
      return null;
    }
    return null;
  }

  static final _safe = RegExp(r'^[A-Za-z0-9_@=:;.+\-]+$');

  /// Runs `journalctl [args]`, as the journal group when needed.
  Future<ProcessResult> _journal(_Access? access, List<String> args) {
    final g = access?.group;
    if (g == null) return _run('journalctl', args);
    // Every argument is ours; anything unexpected is refused, not quoted.
    for (final a in args) {
      if (!_safe.hasMatch(a) && !a.startsWith('--output-fields=')) {
        throw ArgumentError('Unexpected journalctl argument: $a');
      }
    }
    // Quoted, because a cursor contains `;`.
    final quoted = args.map((a) => "'$a'").join(' ');
    return _run('sg', [g, '-c', 'journalctl $quoted']);
  }

  @override
  Future<LogAnalysis> read({required Duration range, int limit = 30000}) async {
    final to = DateTime.now();
    final from = to.subtract(range);
    final access = await _access();
    final limited = access == null;
    final ProcessResult r;
    try {
      r = await _journal(access, [
        '--no-pager',
        '-q',
        '-o',
        'json',
        '-r',
        '--since',
        '-${range.inSeconds}s',
        '-n',
        '${limit + 1}',
        _fields,
      ]);
    } on ProcessException {
      throw const DockerException(
        DockerErrorKind.unsupported,
        'Could not run `journalctl`.',
        hint: 'This computer does not use systemd, or it is not installed.',
      );
    }
    if (r.exitCode != 0) {
      throw DockerException(
        DockerErrorKind.server,
        'journalctl failed: ${'${r.stderr}'.trim()}',
      );
    }
    final raw = '${r.stdout}';
    // More than asked for means the window holds more than was read.
    final lines = '\n'.allMatches(raw).length;
    final truncated = lines > limit;
    return Isolate.run(
      () => analyzeRaw(
        raw,
        from: from,
        to: to,
        truncated: truncated,
        limited: limited,
      ),
    );
  }

  static final _cursor = RegExp(r'^[A-Za-z0-9_=;.+\-]+$');

  @override
  Future<LogDelta?> readNew(String cursor) async {
    if (!_cursor.hasMatch(cursor)) return null;
    try {
      final access = await _access();
      final r = await _journal(access, [
        '--no-pager',
        '-q',
        '-o',
        'json',
        '--after-cursor=$cursor',
        _fields,
      ]);
      if (r.exitCode != 0) return null;
      final raw = '${r.stdout}';
      // A flood since the last look is cheaper to take in as a full read.
      if ('\n'.allMatches(raw).length > 5000) return null;
      final entries = parseJournal(raw);
      return LogDelta(entries, newestCursor(raw, last: true) ?? cursor);
    } on Object {
      return null;
    }
  }
}

class _Access {
  const _Access(this.group);

  /// The group to run as, or null when the session already has access.
  final String? group;
}
