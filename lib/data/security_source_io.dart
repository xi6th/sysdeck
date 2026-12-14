import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/security.dart';
import 'security_source.dart';

SecuritySource createSecuritySource() => LinuxSecuritySource();

typedef SecRunner =
    Future<ProcessResult> Function(String exe, List<String> args);

Future<ProcessResult> _run0(String exe, List<String> args) =>
    Process.run(exe, args).timeout(
      const Duration(seconds: 25),
      onTimeout: () => ProcessResult(0, 124, '', 'timed out'),
    );

/// Reads settings from /proc, /sys, /etc and a few read-only commands. Each
/// check stands alone: one that cannot run is reported as unknown instead of
/// failing the page.
class LinuxSecuritySource implements SecuritySource {
  LinuxSecuritySource({SecRunner? run, String? home, String root = ''})
    : _run = run ?? _run0,
      _home = home ?? Platform.environment['HOME'],
      // ignore: prefer_initializing_formals
      _root = root;
  final SecRunner _run;
  final String? _home;

  /// Prefix for /etc, /proc and /sys paths; empty on a real system.
  final String _root;

  @override
  bool get supported => Platform.isLinux;

  Future<String?> _read(String path) async {
    try {
      return await File('$_root$path').readAsString();
    } on Object {
      return null;
    }
  }

  Future<String?> _out(String exe, List<String> args) async {
    try {
      final r = await _run(exe, args);
      return r.exitCode == 0 ? '${r.stdout}' : null;
    } on Object {
      return null;
    }
  }

  Future<bool> _active(String unit) async {
    final o = await _out('systemctl', ['is-active', unit]);
    return o != null && o.trim() == 'active';
  }

  @override
  Future<SecurityReport> read() async {
    final results = await Future.wait<List<SecurityCheck>>([
      _firewall(),
      _mandatoryAccess(),
      _secureBoot(),
      _encryption(),
      _updates(),
      _ssh(),
      _kernel(),
      _accounts(),
      _sshKeys(),
    ]);
    final checks = [for (final r in results) ...r];
    final (failed, note) = await _failedLogins();
    return SecurityReport(
      checks: checks,
      logins: await _logins(),
      sessions: await _sessions(),
      failedLogins: failed,
      failedLoginsNote: note,
      checkedAt: DateTime.now(),
    );
  }

  // --- Network ------------------------------------------------------------

  Future<List<SecurityCheck>> _firewall() async {
    final on = <String>[];
    for (final u in ['ufw', 'firewalld', 'nftables']) {
      if (await _active(u)) on.add(u);
    }
    if (on.isNotEmpty) {
      return [
        SecurityCheck(
          id: 'firewall',
          group: 'Network',
          title: 'Firewall',
          state: CheckState.pass,
          detail: 'Running: ${on.join(', ')}.',
        ),
      ];
    }
    return const [
      SecurityCheck(
        id: 'firewall',
        group: 'Network',
        title: 'Firewall',
        state: CheckState.warn,
        detail: 'No firewall service (ufw, firewalld, nftables) is running.',
        advice:
            'Anything listening on this machine is reachable from the '
            'network. A desktop behind a router is lower risk, but a firewall '
            'is cheap protection.',
        command: 'sudo apt install ufw && sudo ufw enable',
      ),
    ];
  }

  // --- System hardening ----------------------------------------------------

  Future<List<SecurityCheck>> _mandatoryAccess() async {
    final apparmor = (await _read(
      '/sys/module/apparmor/parameters/enabled',
    ))?.trim();
    if (apparmor == 'Y') {
      return const [
        SecurityCheck(
          id: 'mac',
          group: 'System hardening',
          title: 'Program confinement',
          state: CheckState.pass,
          detail: 'AppArmor is enabled.',
        ),
      ];
    }
    final selinux = (await _read('/sys/fs/selinux/enforce'))?.trim();
    if (selinux == '1') {
      return const [
        SecurityCheck(
          id: 'mac',
          group: 'System hardening',
          title: 'Program confinement',
          state: CheckState.pass,
          detail: 'SELinux is enforcing.',
        ),
      ];
    }
    return [
      SecurityCheck(
        id: 'mac',
        group: 'System hardening',
        title: 'Program confinement',
        state: CheckState.warn,
        detail: selinux == '0'
            ? 'SELinux is installed but only permissive.'
            : 'Neither AppArmor nor SELinux is active.',
        advice:
            'These limit what a compromised program can reach. Enable '
            'AppArmor (Debian/Ubuntu) or SELinux enforcing (Fedora/RHEL).',
        command: 'sudo apt install apparmor apparmor-utils',
      ),
    ];
  }

  Future<List<SecurityCheck>> _secureBoot() async {
    final o = await _out('mokutil', ['--sb-state']);
    if (o == null) {
      return const [
        SecurityCheck(
          id: 'secureboot',
          group: 'System hardening',
          title: 'Secure Boot',
          state: CheckState.unknown,
          detail: 'Could not read the Secure Boot state.',
          advice: 'Install `mokutil`, or check it in your firmware settings.',
        ),
      ];
    }
    final on = o.toLowerCase().contains('enabled');
    return [
      SecurityCheck(
        id: 'secureboot',
        group: 'System hardening',
        title: 'Secure Boot',
        state: on ? CheckState.pass : CheckState.warn,
        detail: on
            ? 'Secure Boot is enabled.'
            : 'Secure Boot is off, so a tampered bootloader would not be '
                  'caught.',
        advice: on
            ? null
            : 'Turn it on in the firmware (UEFI) settings. Dual-boot setups '
                  'with Windows support it.',
      ),
    ];
  }

  Future<List<SecurityCheck>> _encryption() async {
    final o = await _out('lsblk', ['-n', '-o', 'TYPE']);
    if (o == null) return const [];
    final crypt = o.split('\n').where((l) => l.trim() == 'crypt').length;
    return [
      SecurityCheck(
        id: 'encryption',
        group: 'System hardening',
        title: 'Disk encryption',
        state: crypt > 0 ? CheckState.pass : CheckState.warn,
        detail: crypt > 0
            ? '$crypt encrypted volume${crypt == 1 ? '' : 's'} unlocked.'
            : 'No encrypted volumes. Anyone with the disk can read it.',
        advice: crypt > 0
            ? null
            : 'Matters most for laptops. Full-disk encryption (LUKS) is '
                  'normally chosen when installing.',
      ),
    ];
  }

  Future<List<SecurityCheck>> _kernel() async {
    Future<int?> sysctl(String name) async => int.tryParse(
      (await _read('/proc/sys/${name.replaceAll('.', '/')}'))?.trim() ?? '',
    );
    final aslr = await sysctl('kernel.randomize_va_space');
    final kptr = await sysctl('kernel.kptr_restrict');
    final ptrace = await sysctl('kernel.yama.ptrace_scope');
    final syn = await sysctl('net.ipv4.tcp_syncookies');
    if (aslr == null && kptr == null && ptrace == null && syn == null) {
      return const [];
    }
    SecurityCheck one({
      required String id,
      required String title,
      required int? value,
      required bool good,
      required String ok,
      required String bad,
      required String command,
    }) {
      if (value == null) {
        return SecurityCheck(
          id: id,
          group: 'System hardening',
          title: title,
          state: CheckState.unknown,
          detail: 'Not available on this kernel.',
        );
      }
      return SecurityCheck(
        id: id,
        group: 'System hardening',
        title: title,
        state: good ? CheckState.pass : CheckState.warn,
        detail: good ? ok : bad,
        command: good ? null : command,
      );
    }

    return [
      one(
        id: 'aslr',
        title: 'Address randomisation (ASLR)',
        value: aslr,
        good: aslr == 2,
        ok: 'Full randomisation is on.',
        bad: 'ASLR is not fully on (value $aslr). Memory exploits are easier.',
        command: 'sudo sysctl -w kernel.randomize_va_space=2',
      ),
      one(
        id: 'kptr',
        title: 'Kernel address hiding',
        value: kptr,
        good: (kptr ?? 0) >= 1,
        ok: 'Kernel pointers are hidden from users.',
        bad: 'Kernel addresses are visible to normal users.',
        command: 'sudo sysctl -w kernel.kptr_restrict=1',
      ),
      one(
        id: 'ptrace',
        title: 'Process inspection (ptrace)',
        value: ptrace,
        good: (ptrace ?? 0) >= 1,
        ok: 'A program cannot inspect its unrelated siblings.',
        bad:
            'Any program of yours can read the memory of your other '
            'programs (ptrace_scope 0).',
        command: 'sudo sysctl -w kernel.yama.ptrace_scope=1',
      ),
      one(
        id: 'syncookies',
        title: 'SYN flood protection',
        value: syn,
        good: syn == 1,
        ok: 'SYN cookies are on.',
        bad: 'SYN cookies are off.',
        command: 'sudo sysctl -w net.ipv4.tcp_syncookies=1',
      ),
    ];
  }

  // --- Updates -------------------------------------------------------------

  Future<List<SecurityCheck>> _updates() async {
    final out = <SecurityCheck>[];
    final list = await _out('apt', ['list', '--upgradable']);
    if (list != null) {
      final lines = list
          .split('\n')
          .where((l) => l.contains('/') && l.contains('upgradable'))
          .toList();
      final security = lines.where((l) => l.contains('-security')).length;
      out.add(
        SecurityCheck(
          id: 'updates',
          group: 'Updates',
          title: 'Software updates',
          state: security > 0
              ? CheckState.fail
              : lines.isNotEmpty
              ? CheckState.warn
              : CheckState.pass,
          detail: lines.isEmpty
              ? 'Everything is up to date.'
              : '${lines.length} update${lines.length == 1 ? '' : 's'} '
                    'waiting'
                    '${security > 0 ? ', $security of them security fixes' : ''}.',
          advice: lines.isEmpty
              ? null
              : 'Security updates close known holes. Install them soon.',
          command: lines.isEmpty ? null : 'sudo apt update && sudo apt upgrade',
        ),
      );
    }
    if (await File('$_root/var/run/reboot-required').exists()) {
      out.add(
        const SecurityCheck(
          id: 'reboot',
          group: 'Updates',
          title: 'Restart needed',
          state: CheckState.warn,
          detail: 'An update needs a restart to take effect.',
          advice:
              'Until then the old, possibly vulnerable, code keeps running.',
        ),
      );
    }
    final auto = await _read('/etc/apt/apt.conf.d/20auto-upgrades');
    if (auto != null) {
      final on = RegExp(r'Unattended-Upgrade\s+"1"').hasMatch(auto);
      out.add(
        SecurityCheck(
          id: 'autoupdate',
          group: 'Updates',
          title: 'Automatic security updates',
          state: on ? CheckState.pass : CheckState.warn,
          detail: on
              ? 'Security updates install automatically.'
              : 'Automatic updates are off.',
          command: on
              ? null
              : 'sudo apt install unattended-upgrades && '
                    'sudo dpkg-reconfigure -plow unattended-upgrades',
        ),
      );
    }
    return out;
  }

  // --- Access --------------------------------------------------------------

  Future<List<SecurityCheck>> _ssh() async {
    final running = await _active('ssh') || await _active('sshd');
    if (!running) {
      return const [
        SecurityCheck(
          id: 'ssh',
          group: 'Access',
          title: 'SSH server',
          state: CheckState.pass,
          detail: 'Not running, so nobody can log in remotely over SSH.',
        ),
      ];
    }
    var conf = await _read('/etc/ssh/sshd_config') ?? '';
    try {
      final d = Directory('$_root/etc/ssh/sshd_config.d');
      if (await d.exists()) {
        await for (final f in d.list()) {
          if (f is File && f.path.endsWith('.conf')) {
            conf += '\n${await f.readAsString()}';
          }
        }
      }
    } on Object {
      // Unreadable drop-ins: judge by what could be read.
    }
    String? value(String key) {
      // The first value wins in sshd_config.
      for (final l in conf.split('\n')) {
        final m = RegExp(
          '^\\s*$key\\s+(\\S+)',
          caseSensitive: false,
        ).firstMatch(l);
        if (m != null) return m.group(1)!.toLowerCase();
      }
      return null;
    }

    final root = value('PermitRootLogin');
    final pass = value('PasswordAuthentication');
    final rootOk = root == 'no' || root == 'prohibit-password' || root == null;
    final passOk = pass == 'no';
    final bad = <String>[
      if (!rootOk) 'root can log in with a password',
      if (!passOk) 'passwords are accepted (not only keys)',
    ];
    return [
      SecurityCheck(
        id: 'ssh',
        group: 'Access',
        title: 'SSH server',
        state: !rootOk
            ? CheckState.fail
            : passOk
            ? CheckState.pass
            : CheckState.warn,
        detail: bad.isEmpty
            ? 'Running, keys only, root login refused.'
            : 'Running, and ${bad.join('; ')}.',
        advice: bad.isEmpty
            ? null
            : 'Password logins invite guessing attacks. Use keys, then set '
                  'PasswordAuthentication no and PermitRootLogin no.',
        command: bad.isEmpty ? null : 'sudoedit /etc/ssh/sshd_config',
      ),
    ];
  }

  Future<List<SecurityCheck>> _accounts() async {
    final out = <SecurityCheck>[];
    final passwd = await _read('/etc/passwd');
    if (passwd != null) {
      final extra = <String>[];
      for (final l in passwd.split('\n')) {
        final f = l.split(':');
        if (f.length > 3 && f[2] == '0' && f[0] != 'root') extra.add(f[0]);
      }
      out.add(
        SecurityCheck(
          id: 'uid0',
          group: 'Access',
          title: 'Accounts with root power',
          state: extra.isEmpty ? CheckState.pass : CheckState.fail,
          detail: extra.isEmpty
              ? 'Only root has user id 0.'
              : 'Also user id 0: ${extra.join(', ')}.',
          advice: extra.isEmpty
              ? null
              : 'A second account with id 0 is a classic backdoor. Check '
                    'that you created it.',
        ),
      );
    }
    final group = await _read('/etc/group');
    final me = Platform.environment['USER'];
    if (group != null) {
      List<String> members(String g) {
        for (final l in group.split('\n')) {
          final f = l.split(':');
          if (f.length > 3 && f[0] == g) {
            return f[3].split(',').where((s) => s.isNotEmpty).toList();
          }
        }
        return const [];
      }

      final docker = members('docker');
      if (docker.isNotEmpty) {
        final you = me != null && docker.contains(me);
        out.add(
          SecurityCheck(
            id: 'dockergroup',
            group: 'Access',
            title: 'Docker group',
            state: CheckState.warn,
            detail:
                '${docker.join(', ')} ${docker.length == 1 ? 'is' : 'are'} '
                'in the docker group${you ? ' (that includes you)' : ''}.',
            advice:
                'Docker access is root access: anyone in the group can mount '
                'the whole disk in a container. Keep the group small.',
          ),
        );
      }
      final sudoers = {...members('sudo'), ...members('wheel')};
      if (sudoers.isNotEmpty) {
        out.add(
          SecurityCheck(
            id: 'sudoers',
            group: 'Access',
            title: 'Who can use sudo',
            state: sudoers.length <= 2 ? CheckState.pass : CheckState.warn,
            detail: sudoers.join(', '),
            advice: sudoers.length <= 2
                ? null
                : 'Everyone listed can act as root. Remove people who do not '
                      'need it.',
          ),
        );
      }
    }
    return out;
  }

  Future<List<SecurityCheck>> _sshKeys() async {
    final home = _home;
    if (home == null) return const [];
    final dir = Directory('$home/.ssh');
    try {
      if (!await dir.exists()) return const [];
      final loose = <String>[];
      var keys = 0;
      await for (final f in dir.list(followLinks: false)) {
        if (f is! File) continue;
        final name = f.uri.pathSegments.last;
        if (!name.startsWith('id_') || name.endsWith('.pub')) continue;
        keys++;
        if (f.statSync().mode & 0x3F != 0) loose.add(name);
      }
      if (keys == 0) return const [];
      return [
        SecurityCheck(
          id: 'sshkeys',
          group: 'Access',
          title: 'SSH private keys',
          state: loose.isEmpty ? CheckState.pass : CheckState.fail,
          detail: loose.isEmpty
              ? '$keys key${keys == 1 ? '' : 's'}, readable only by you.'
              : '${loose.join(', ')} can be read by other users.',
          advice: loose.isEmpty
              ? null
              : 'A private key others can read is a stolen key. Restrict it.',
          command: loose.isEmpty
              ? null
              : 'chmod 600 ${loose.map((n) => '~/.ssh/$n').join(' ')}',
        ),
      ];
    } on Object {
      return const [];
    }
  }

  // --- Who has been here ---------------------------------------------------

  Future<List<LoginRecord>> _logins() async {
    final o = await _out('last', ['-n', '25', '-w']);
    if (o == null) return const [];
    return parseLast(o);
  }

  Future<List<ActiveSession>> _sessions() async {
    final o = await _out('loginctl', ['list-sessions', '--output=json']);
    if (o == null) return const [];
    try {
      final list = jsonDecode(o);
      if (list is! List) return const [];
      final out = <ActiveSession>[];
      for (final s in list.whereType<Map>().take(12)) {
        final id = '${s['session']}';
        final show =
            await _out('loginctl', [
              'show-session',
              id,
              '-p',
              'Remote',
              '-p',
              'RemoteHost',
              '-p',
              'Type',
              '-p',
              'Since',
            ]) ??
            '';
        String prop(String k) {
          for (final l in show.split('\n')) {
            if (l.startsWith('$k=')) return l.substring(k.length + 1).trim();
          }
          return '';
        }

        out.add(
          ActiveSession(
            id: id,
            user: '${s['user'] ?? ''}',
            seat: '${s['seat'] ?? ''}',
            tty: '${s['tty'] ?? ''}',
            type: prop('Type'),
            remote: prop('Remote') == 'yes',
            remoteHost: prop('RemoteHost'),
            since: prop('Since'),
          ),
        );
      }
      return out;
    } on FormatException {
      return const [];
    }
  }

  Future<(List<String>, String?)> _failedLogins() async {
    try {
      final r = await _run('lastb', ['-n', '15', '-w']);
      if (r.exitCode != 0) {
        return (
          const <String>[],
          'Failed logins are kept in /var/log/btmp, which only root and the '
              '`utmp` group may read.',
        );
      }
      final lines = '${r.stdout}'
          .split('\n')
          .where((l) => l.trim().isNotEmpty && !l.startsWith('btmp begins'))
          .toList();
      return (lines, null);
    } on Object {
      return (const <String>[], 'Could not run `lastb`.');
    }
  }
}

final _when = RegExp(r'\w{3} \w{3} +\d+ \d\d:\d\d(?: \d{4})?');

/// Parses `last -w`. Columns drift between versions, so each line is split
/// around its date instead of by fixed positions.
List<LoginRecord> parseLast(String text) {
  final out = <LoginRecord>[];
  for (final line in text.split('\n')) {
    if (line.trim().isEmpty ||
        line.startsWith('wtmp') ||
        line.startsWith('btmp') ||
        line.startsWith('reboot') ||
        line.startsWith('shutdown')) {
      continue;
    }
    final m = _when.firstMatch(line);
    if (m == null) continue;
    final head = line.substring(0, m.start).trim().split(RegExp(r'\s+'));
    if (head.length < 2) continue;
    final status = line.substring(m.end).replaceFirst(RegExp(r'^\s*-?\s*'), '');
    out.add(
      LoginRecord(
        user: head[0],
        terminal: head[1],
        from: head.length > 2 ? head.sublist(2).join(' ') : '',
        when: m.group(0)!.replaceAll(RegExp(r'\s+'), ' '),
        status: status.trim(),
        active: status.contains('still logged in'),
      ),
    );
  }
  return out;
}
