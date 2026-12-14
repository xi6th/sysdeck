import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/app.dart';
import 'package:systems/data/cli_runner.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/data/mcp_cli.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/models/mcp.dart';
import 'package:systems/state/mcp_cubit.dart';
import 'package:systems/state/monitor_cubit.dart';

import 'fakes.dart';

/// Answers `docker mcp ...` from a script and records what was asked.
class FakeMcpRunner implements CliRunner {
  /// Command (joined args) -> result. Missing commands exit 1 like an
  /// unknown subcommand.
  final Map<String, CliResult> script = {};
  final List<List<String>> calls = [];
  final List<String?> stdins = [];

  void ok(String command, [String out = '']) =>
      script[command] = CliResult(0, out, '');
  void fail(String command, String err) =>
      script[command] = CliResult(1, '', err);

  @override
  Future<bool> composeAvailable() async => true;

  @override
  Stream<String> run(List<String> args, {String? workingDirectory}) =>
      const Stream.empty();

  @override
  Future<CliResult> capture(
    List<String> args, {
    String? stdin,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add(args);
    stdins.add(stdin);
    return script[args.join(' ')] ??
        const CliResult(1, '', "docker: unknown command: docker mcp\n");
  }
}

const _servers =
    '[{"name":"github-official","description":"GitHub tools","tools":["a","b","c"],"oauth":{"provider":"github"}},'
    '{"name":"fetch","description":"Fetch web pages","tools":["x"]}]';

void main() {
  late FakeMcpRunner cli;

  setUp(() {
    cli = FakeMcpRunner()
      ..ok('mcp version', 'v0.41.0')
      ..ok('mcp server ls --json', _servers)
      ..ok(
        'mcp profile ls --format json',
        '{"profiles":[{"id":"web-dev","name":"web-dev","servers":["fetch"]}]}',
      )
      ..ok(
        'mcp client ls --global --json',
        '[{"name":"cursor","connected":false},{"name":"claude-code","connected":true,"profile":"web-dev"}]',
      )
      ..ok('mcp secret ls --json', '[{"name":"github.token"}]')
      ..ok(
        'mcp oauth ls --json',
        '[{"app":"github","authorized":true},{"app":"notion","authorized":false}]',
      )
      ..ok(
        'mcp catalog show mcp/docker-mcp-catalog --format json',
        '{"servers":{"fetch":{"description":"Fetch web pages","tools":["x"]},'
            '"playwright":{"description":"Browser automation"}}}',
      );
  });

  group('parsing', () {
    test('records from a list, a wrapped list and a name-keyed map', () {
      expect(asRecords(decodeLooseJson('[{"name":"a"},"b"]')).length, 2);
      expect(
        asRecords(decodeLooseJson('{"servers":[{"name":"a"}]}')).single['name'],
        'a',
      );
      final named = asRecords(decodeLooseJson('{"servers":{"x":{"d":1}}}'));
      expect(named.single['name'], 'x');
      expect(asRecords(null), isEmpty);
    });

    test('JSON after a warning line is still read', () {
      expect(decodeLooseJson('warning: old plugin\n[{"name":"a"}]'), isNotNull);
      expect(decodeLooseJson('not json at all'), isNull);
    });

    test('server counts tools whether given as a list or a number', () {
      expect(
        McpServer.fromJson({
          'name': 'a',
          'tools': [1, 2],
        }).toolCount,
        2,
      );
      expect(McpServer.fromJson({'name': 'a', 'toolCount': 5}).toolCount, 5);
      expect(McpServer.fromJson({'name': 'a'}).toolCount, isNull);
    });

    test('secret table skips the header and the empty message', () {
      expect(
        parseSecretTable(
          'NAME  PROVIDER\nfoo.bar  docker\nbaz  x\n',
        ).map((s) => s.name),
        ['foo.bar', 'baz'],
      );
      expect(parseSecretTable('No secrets found\n'), isEmpty);
    });
  });

  group('McpCli', () {
    test('reads servers, profiles, clients, oauth and the catalog', () async {
      final mcp = McpCli(cli);
      expect(await mcp.available(), isTrue);
      final servers = await mcp.enabledServers();
      expect(servers.map((s) => s.name), ['github-official', 'fetch']);
      expect(servers.first.needsOAuth, isTrue);
      expect(servers.first.toolCount, 3);
      expect((await mcp.profiles()).single.servers, ['fetch']);
      final clients = await mcp.clients();
      expect(clients.map((c) => c.connected), [false, true]);
      expect(clients.last.profile, 'web-dev');
      expect((await mcp.oauthApps()).map((a) => a.authorized), [true, false]);
      expect((await mcp.catalog()).map((s) => s.name), ['fetch', 'playwright']);
    });

    test('a missing plugin is reported plainly', () async {
      cli.script.clear();
      final mcp = McpCli(cli);
      expect(await mcp.available(), isFalse);
      await expectLater(
        mcp.enabledServers(),
        throwsA(
          isA<DockerException>().having(
            (e) => e.kind,
            'kind',
            DockerErrorKind.unsupported,
          ),
        ),
      );
    });

    test('CLI errors keep the first line of what the plugin said', () async {
      cli.fail('mcp server enable fetch', 'server not found\nusage: ...');
      await expectLater(
        McpCli(cli).enable('fetch'),
        throwsA(
          isA<DockerException>().having(
            (e) => e.message,
            'message',
            'server not found',
          ),
        ),
      );
    });

    test('secret values go on stdin and never into the arguments', () async {
      cli.ok('mcp secret set github.token');
      await McpCli(cli).setSecret('github.token', 'ghp_supersecret');
      expect(cli.calls.last, ['mcp', 'secret', 'set', 'github.token']);
      expect(cli.stdins.last, 'ghp_supersecret');
      expect(cli.calls.expand((c) => c).join(' '), isNot(contains('ghp_')));
    });

    test('names that look like flags are refused before running anything', () {
      final mcp = McpCli(cli);
      for (final bad in ['--all', '-x', 'a b', '', 'a;rm']) {
        expect(
          () => mcp.enable(bad),
          throwsA(isA<DockerException>()),
          reason: bad,
        );
      }
      expect(cli.calls, isEmpty);
    });

    test('server names become catalog references', () {
      expect(
        McpCli.serverRef('fetch'),
        'catalog://mcp/docker-mcp-catalog/fetch',
      );
      expect(McpCli.serverRef('docker://img:1'), 'docker://img:1');
    });

    test(
      'secrets fall back to the table when --json is not supported',
      () async {
        cli.script.remove('mcp secret ls --json');
        cli.ok('mcp secret ls', 'NAME\nfoo\nbar\n');
        expect((await McpCli(cli).secrets()).map((s) => s.name), [
          'foo',
          'bar',
        ]);
      },
    );

    test('authorize retries without --open-browser on older plugins', () async {
      cli.fail(
        'mcp oauth authorize github --open-browser',
        'Error: unknown flag: --open-browser',
      );
      cli.ok('mcp oauth authorize github');
      await McpCli(cli).authorize('github');
      expect(cli.calls.map((c) => c.join(' ')), [
        'mcp oauth authorize github --open-browser',
        'mcp oauth authorize github',
      ]);
    });

    test('profile and client commands carry the right arguments', () async {
      cli
        ..ok('mcp profile create --name dev')
        ..ok(
          'mcp profile server add dev --server catalog://mcp/docker-mcp-catalog/fetch',
        )
        ..ok('mcp client connect --global cursor --profile dev')
        ..ok('mcp client disconnect --global cursor');
      final mcp = McpCli(cli);
      await mcp.createProfile('dev');
      await mcp.addServerToProfile('dev', 'fetch');
      await mcp.connectClient('cursor', profile: 'dev');
      await mcp.disconnectClient('cursor');
      expect(cli.calls.length, 4);
    });
  });

  group('McpCubit', () {
    MonitorCubit monitor() => MonitorCubit(
      apiFactory: (_) => FakeDockerApi([container('db')]),
      interval: const Duration(seconds: 30),
    );

    test('local socket with the plugin is available', () async {
      final m = monitor();
      await m.connect(const DockerEndpoint.socket());
      final c = McpCubit(m, cli: cli);
      await c.checkAvailability();
      expect(c.availability, McpAvailability.available);
      await c.refreshServers();
      expect(c.servers.items.length, 2);
      expect(c.isEnabled('fetch'), isTrue);
      c.close();
      m.close();
    });

    test('without the plugin it says missing, and reads nothing', () async {
      cli.script.clear();
      final m = monitor();
      await m.connect(const DockerEndpoint.socket());
      final c = McpCubit(m, cli: cli);
      await c.refreshServers();
      expect(c.availability, McpAvailability.missing);
      expect(c.servers.loaded, isFalse);
      c.close();
      m.close();
    });

    test('a remote host is unsupported and runs no commands', () async {
      final m = monitor();
      await m.connect(const DockerEndpoint.tcp(host: 'box.lan'));
      final c = McpCubit(m, cli: cli);
      await c.checkAvailability();
      expect(c.availability, McpAvailability.unsupported);
      expect(cli.calls, isEmpty);
      c.close();
      m.close();
    });

    test(
      'disabling a server runs the command, then re-reads the list',
      () async {
        final m = monitor();
        await m.connect(const DockerEndpoint.socket());
        final c = McpCubit(m, cli: cli);
        await c.refreshServers();
        cli
          ..ok('mcp server disable fetch')
          ..ok('mcp server ls --json', '[{"name":"github-official"}]');
        await c.disableServer('fetch');
        expect(c.servers.items.map((s) => s.name), ['github-official']);
        expect(c.isBusy('server:fetch'), isFalse);
        c.close();
        m.close();
      },
    );

    test('a failed action clears the busy flag and rethrows', () async {
      final m = monitor();
      await m.connect(const DockerEndpoint.socket());
      final c = McpCubit(m, cli: cli);
      await c.checkAvailability();
      cli.fail('mcp server enable fetch', 'boom');
      await expectLater(
        c.enableServer('fetch'),
        throwsA(isA<DockerException>()),
      );
      expect(c.isBusy('server:fetch'), isFalse);
      c.close();
      m.close();
    });
  });

  group('MCP page', () {
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> pumpApp(
      WidgetTester t, {
      Size size = const Size(1440, 1400),
    }) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SysdeckApp(
          apiFactory: (_) => FakeDockerApi([container('db')]),
          initialEndpoint: const DockerEndpoint.socket(),
          interval: const Duration(seconds: 30),
          cli: cli,
        ),
      );
      await settle(t);
      // The sidebar says "MCP Toolkit"; the phone tab bar says "MCP".
      await t.tap(find.text(size.width >= 900 ? 'MCP Toolkit' : 'MCP').first);
      await settle(t);
    }

    Future<void> finish(WidgetTester t) => t.pumpWidget(const SizedBox());

    testWidgets('lists enabled servers with their tool counts', (t) async {
      await pumpApp(t);
      expect(find.text('github-official'), findsOneWidget);
      expect(find.text('Fetch web pages'), findsOneWidget);
      expect(find.text('OAuth'), findsWidgets);
      await finish(t);
    });

    testWidgets('explains a missing plugin and can check again', (t) async {
      cli.script.clear();
      await pumpApp(t);
      expect(
        find.text('The docker mcp plugin is not installed'),
        findsOneWidget,
      );
      cli.ok('mcp version', 'v1');
      cli.ok('mcp server ls --json', _servers);
      await t.tap(find.text('Check again'));
      await settle(t);
      expect(find.text('github-official'), findsOneWidget);
      await finish(t);
    });

    testWidgets('tabs switch between servers, clients, secrets and OAuth', (
      t,
    ) async {
      await pumpApp(t);
      await t.tap(find.text('Clients'));
      await settle(t);
      expect(find.text('cursor'), findsOneWidget);
      expect(find.text('Not connected'), findsOneWidget);
      await t.tap(find.text('Secrets'));
      await settle(t);
      expect(find.text('github.token'), findsOneWidget);
      await t.tap(find.text('OAuth').last);
      await settle(t);
      expect(find.text('notion'), findsOneWidget);
      await finish(t);
    });

    testWidgets('adding a secret sends the value on stdin and hides it', (
      t,
    ) async {
      cli.ok('mcp secret set api.key');
      await pumpApp(t);
      await t.tap(find.text('Secrets'));
      await settle(t);
      await t.tap(find.text('Add secret').first);
      await settle(t);
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await t.enterText(fields.at(0), 'api.key');
      await t.enterText(fields.at(1), 'sekret-value');
      // The value box is obscured until the eye button is pressed.
      final value = t.widget<TextField>(fields.at(1));
      expect(value.obscureText, isTrue);
      await t.tap(find.text('Save'));
      await settle(t);
      expect(cli.calls.last, ['mcp', 'secret', 'ls', '--json']);
      final set = cli.calls.indexWhere(
        (c) => c.join(' ') == 'mcp secret set api.key',
      );
      expect(set, isNonNegative);
      expect(cli.stdins[set], 'sekret-value');
      await finish(t);
    });

    testWidgets('disabling a server asks first', (t) async {
      cli.ok('mcp server disable fetch');
      await pumpApp(t);
      await t.tap(find.byTooltip('Actions for fetch'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 700));
      await t.tap(find.text('Disable…'));
      await settle(t);
      expect(find.text('Disable fetch?'), findsOneWidget);
      expect(
        cli.calls.any((c) => c.join(' ') == 'mcp server disable fetch'),
        isFalse,
      );
      await t.tap(find.text('Disable').last);
      await settle(t);
      expect(
        cli.calls.any((c) => c.join(' ') == 'mcp server disable fetch'),
        isTrue,
      );
      await finish(t);
    });

    testWidgets('fits a phone', (t) async {
      await pumpApp(t, size: const Size(375, 800));
      expect(find.text('github-official'), findsOneWidget);
      expect(t.takeException(), isNull);
      await finish(t);
    });
  });
}
