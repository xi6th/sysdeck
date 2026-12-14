enum CheckState {
  pass('Good'),
  warn('Review'),
  fail('Fix'),
  unknown('Unknown');

  const CheckState(this.word);
  final String word;
}

/// One thing looked at on this computer and what was found.
class SecurityCheck {
  const SecurityCheck({
    required this.id,
    required this.group,
    required this.title,
    required this.state,
    required this.detail,
    this.advice,
    this.command,
  });
  final String id;

  /// Access, Network, Updates, System hardening…
  final String group;
  final String title;
  final CheckState state;

  /// What was found, in plain words.
  final String detail;

  /// What to do about it. The app never changes the system itself.
  final String? advice;

  /// A command the user can run themselves to fix it.
  final String? command;
}

/// A line from `last`: someone logged in at some time.
class LoginRecord {
  const LoginRecord({
    required this.user,
    required this.terminal,
    required this.from,
    required this.when,
    required this.status,
    required this.active,
  });
  final String user;
  final String terminal;

  /// Where from: a host or address, or empty for the local screen.
  final String from;
  final String when;

  /// "still logged in", or how long it lasted.
  final String status;
  final bool active;

  bool get remote => from.isNotEmpty && from != ':0' && !from.startsWith(':');
}

/// A session open right now (`loginctl`).
class ActiveSession {
  const ActiveSession({
    required this.id,
    required this.user,
    required this.seat,
    required this.tty,
    required this.type,
    required this.remote,
    required this.remoteHost,
    required this.since,
  });
  final String id;
  final String user;
  final String seat;
  final String tty;
  final String type;
  final bool remote;
  final String remoteHost;
  final String since;
}

class SecurityReport {
  const SecurityReport({
    required this.checks,
    required this.logins,
    required this.sessions,
    required this.failedLogins,
    required this.failedLoginsNote,
    required this.checkedAt,
  });
  final List<SecurityCheck> checks;
  final List<LoginRecord> logins;
  final List<ActiveSession> sessions;

  /// Raw lines from `lastb`, when this account may read them.
  final List<String> failedLogins;

  /// Why [failedLogins] is empty when it could not be read.
  final String? failedLoginsNote;
  final DateTime checkedAt;

  int count(CheckState s) => checks.where((c) => c.state == s).length;
}
