import '../models/mcp.dart';
import 'cli_runner.dart';
import 'docker_exception.dart';

/// The default catalog Docker ships with the toolkit.
const defaultMcpCatalog = 'mcp/docker-mcp-catalog';

/// Docker Desktop's MCP Toolkit screens are a front end for the `docker mcp`
/// CLI plugin, and so is this. Nothing here talks to MCP servers directly.
class McpCli {
  McpCli(this._runner);
  final CliRunner _runner;

  // Names go into the argument list, so one starting with "-" could be read
  // as a flag. Real names, refs and ids never do.
  static final _safe = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:/@=+-]*$');

  static String _arg(String value, String what) {
    final v = value.trim();
    if (!_safe.hasMatch(v)) {
      throw DockerException(
        DockerErrorKind.server,
        'Invalid $what "$value".',
        hint:
            'Use letters, digits and . _ : / @ - only, starting with a '
            'letter or digit.',
      );
    }
    return v;
  }

  /// A catalog server name or a full reference, as `profile server add`
  /// wants it (`catalog://mcp/docker-mcp-catalog/<name>`).
  static String serverRef(
    String nameOrRef, {
    String catalog = defaultMcpCatalog,
  }) {
    final v = _arg(nameOrRef, 'server');
    return v.contains('://') ? v : 'catalog://$catalog/$v';
  }

  /// Whether the `docker mcp` plugin is installed.
  Future<bool> available() async {
    final r = await _runner.capture(['mcp', 'version']);
    return r.ok;
  }

  Future<CliResult> _run(
    List<String> args, {
    String? stdin,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final r = await _runner.capture(args, stdin: stdin, timeout: timeout);
    if (r.ok) return r;
    final text = (r.stderr.trim().isNotEmpty ? r.stderr : r.stdout).trim();
    if (RegExp(
      r'unknown command|is not a docker command',
      caseSensitive: false,
    ).hasMatch(text)) {
      throw const DockerException(
        DockerErrorKind.unsupported,
        'The docker mcp plugin is not installed.',
        hint:
            'Docker Desktop includes it. On plain Docker Engine, install the '
            'docker-mcp CLI plugin.',
      );
    }
    final firstLine = text
        .split('\n')
        .firstWhere(
          (l) => l.trim().isNotEmpty,
          orElse: () => 'exit code ${r.exitCode}',
        );
    throw DockerException(
      DockerErrorKind.server,
      firstLine.trim(),
      hint: 'docker ${args.take(3).join(' ')} failed (exit ${r.exitCode}).',
    );
  }

  Future<List<Map<String, dynamic>>> _records(
    List<String> args, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final r = await _run(args, timeout: timeout);
    return asRecords(decodeLooseJson(r.stdout));
  }

  // ---- servers -------------------------------------------------------------

  Future<List<McpServer>> enabledServers() async => [
    for (final j in await _records(['mcp', 'server', 'ls', '--json']))
      McpServer.fromJson(j),
  ];

  Future<void> enable(String server) =>
      _run(['mcp', 'server', 'enable', _arg(server, 'server')]);

  Future<void> disable(String server) =>
      _run(['mcp', 'server', 'disable', _arg(server, 'server')]);

  // ---- catalog -------------------------------------------------------------

  Future<List<McpCatalogServer>> catalog({
    String ref = defaultMcpCatalog,
  }) async => [
    for (final j in await _records([
      'mcp',
      'catalog',
      'show',
      _arg(ref, 'catalog'),
      '--format',
      'json',
    ], timeout: const Duration(seconds: 90)))
      McpCatalogServer.fromServer(McpServer.fromJson(j)),
  ];

  // ---- profiles ------------------------------------------------------------

  Future<List<McpProfile>> profiles() async => [
    for (final j in await _records([
      'mcp',
      'profile',
      'ls',
      '--format',
      'json',
    ]))
      McpProfile.fromJson(j),
  ];

  Future<void> createProfile(String name, {List<String> servers = const []}) =>
      _run([
        'mcp',
        'profile',
        'create',
        '--name',
        _arg(name, 'profile name'),
        for (final s in servers) ...['--server', serverRef(s)],
      ]);

  Future<void> removeProfile(String id) =>
      _run(['mcp', 'profile', 'remove', _arg(id, 'profile')]);

  Future<void> addServerToProfile(String id, String server) => _run([
    'mcp',
    'profile',
    'server',
    'add',
    _arg(id, 'profile'),
    '--server',
    serverRef(server),
  ]);

  // ---- AI clients ----------------------------------------------------------

  Future<List<McpClient>> clients() async => [
    for (final j in await _records([
      'mcp',
      'client',
      'ls',
      '--global',
      '--json',
    ]))
      McpClient.fromJson(j),
  ];

  Future<void> connectClient(String client, {String? profile}) => _run([
    'mcp',
    'client',
    'connect',
    '--global',
    _arg(client, 'client'),
    if (profile != null) ...['--profile', _arg(profile, 'profile')],
  ]);

  Future<void> disconnectClient(String client) =>
      _run(['mcp', 'client', 'disconnect', '--global', _arg(client, 'client')]);

  // ---- secrets -------------------------------------------------------------

  /// Names only; the CLI never prints the values.
  Future<List<McpSecret>> secrets() async {
    final json = await _runner.capture(['mcp', 'secret', 'ls', '--json']);
    if (json.ok) {
      final decoded = decodeLooseJson(json.stdout);
      final records = asRecords(decoded);
      if (records.isNotEmpty) {
        return [
          for (final j in records)
            McpSecret(
              '${j['name'] ?? j['key'] ?? j['id'] ?? 'unknown'}',
              provider: j['provider'] as String?,
            ),
        ];
      }
      if (decoded != null) return const [];
    }
    // Older plugins have no --json; read the table instead.
    final plain = await _run(['mcp', 'secret', 'ls']);
    return parseSecretTable(plain.stdout);
  }

  /// The value travels on stdin, never in the argument list.
  Future<void> setSecret(String name, String value) =>
      _run(['mcp', 'secret', 'set', _arg(name, 'secret name')], stdin: value);

  Future<void> removeSecret(String name) =>
      _run(['mcp', 'secret', 'rm', _arg(name, 'secret name')]);

  // ---- OAuth ---------------------------------------------------------------

  Future<List<McpOAuthApp>> oauthApps() async => [
    for (final j in await _records(['mcp', 'oauth', 'ls', '--json']))
      McpOAuthApp.fromJson(j),
  ];

  /// Opens the provider's page in a browser and waits for the callback.
  Future<void> authorize(String app) async {
    final base = ['mcp', 'oauth', 'authorize', _arg(app, 'app')];
    const wait = Duration(minutes: 5);
    try {
      await _run([...base, '--open-browser'], timeout: wait);
    } on DockerException catch (e) {
      // Older plugins open the browser on their own and have no such flag.
      if (!e.message.toLowerCase().contains('unknown flag')) rethrow;
      await _run(base, timeout: wait);
    }
  }

  Future<void> revoke(String app) =>
      _run(['mcp', 'oauth', 'revoke', _arg(app, 'app')]);
}
