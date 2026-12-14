import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:systems/state/hub_cubit.dart';
import 'package:systems/app.dart';
import 'package:systems/data/cli_runner.dart' show CliResult;
import 'package:systems/data/docker_exception.dart';
import 'package:systems/models/docker_models.dart';
import 'package:systems/models/endpoint.dart';
import 'package:systems/models/resources.dart';
import 'package:systems/ui/open_url.dart';
import 'package:systems/ui/widgets/select_menu.dart';

import 'fakes.dart';

void main() {
  late FakeDockerApi api;
  late FakeHubApi hub;

  setUp(() {
    hub = FakeHubApi();
    api = FakeDockerApi([
      container(
        'db',
        image: 'nginx:1.27',
        imageId: 'sha256:${'a' * 64}',
        networks: ['shop_default'],
        project: 'shop',
        service: 'db',
      ),
      container(
        'web',
        state: RunState.exited,
        status: 'Exited (0) 1 hour ago',
        exitCode: 0,
        project: 'shop',
        service: 'web',
      ),
      container('cache', project: 'shop', service: 'cache'),
    ]);
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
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
        apiFactory: (_) => api,
        initialEndpoint: const DockerEndpoint.socket(),
        interval: const Duration(seconds: 30),
        hubApi: hub,
        // Never the machine's real kubectl: a slow one leaves a timer behind.
        kubectl: (_) async =>
            const CliResult(127, '', 'kubectl was not found.'),
      ),
    );
    await settle(t);
  }

  Finder dialogFields() => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextField),
  );

  /// The pager sits under a long list: scroll down to it.
  Future<void> toPager(WidgetTester t) async {
    await t.scrollUntilVisible(
      find.byTooltip('Next page'),
      300,
      // The page's own list, not the sidebar's.
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await settle(t);
  }

  Future<void> finish(WidgetTester t) => t.pumpWidget(const SizedBox());

  Future<void> goTo(WidgetTester t, String label) async {
    await t.tap(find.text(label).first);
    await settle(t);
  }

  Future<void> openMenu(WidgetTester t, String tooltip, String item) async {
    await t.tap(find.byTooltip(tooltip));
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    await t.tap(find.text(item));
    await settle(t);
  }

  group('navigation', () {
    testWidgets('sidebar shows counts and switches pages', (t) async {
      await pumpApp(t);
      // Images, volumes and the rest live under the Containers group.
      expect(find.text('CONTAINERS'), findsOneWidget);
      expect(find.text('RESOURCES'), findsNothing);
      await goTo(t, 'Images');
      expect(find.text('nginx:1.27'), findsWidgets);
      expect(find.text('Untagged'), findsOneWidget);
      await goTo(t, 'Volumes');
      expect(find.text('pgdata'), findsOneWidget);
      await goTo(t, 'Networks');
      expect(find.text('shop_default'), findsOneWidget);
      expect(find.text('Built-in'), findsOneWidget);
      await goTo(t, 'Compose');
      expect(find.text('shop'), findsWidgets);
      await finish(t);
    });

    testWidgets('phone gets a bottom bar instead of the sidebar', (t) async {
      await pumpApp(t, size: const Size(375, 780));
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('RESOURCES'), findsNothing);
      await goTo(t, 'Volumes');
      expect(find.text('pgdata'), findsOneWidget);
      await finish(t);
    });
  });

  group('images', () {
    testWidgets('removal asks first and cancelling changes nothing', (t) async {
      await pumpApp(t);
      await goTo(t, 'Images');
      await openMenu(t, 'Actions for <none>', 'Remove…');
      expect(find.text('Remove <none>?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await settle(t);
      expect(api.actions.where((a) => a.startsWith('rmi')), isEmpty);
      await finish(t);
    });

    testWidgets('confirming removes the image', (t) async {
      await pumpApp(t);
      await goTo(t, 'Images');
      await openMenu(t, 'Actions for <none>', 'Remove…');
      await t.tap(find.text('Remove image'));
      await settle(t);
      expect(api.actions.single, startsWith('rmi:sha256:bbb'));
      expect(find.text('Untagged'), findsNothing);
      await finish(t);
    });

    testWidgets('a refusal is reported, not swallowed', (t) async {
      api.failRemove = const DockerException(
        DockerErrorKind.server,
        'image is being used by a running container',
      );
      await pumpApp(t);
      await goTo(t, 'Images');
      await openMenu(t, 'Actions for nginx:1.27', 'Remove…');
      await t.tap(find.text('Remove image'));
      await settle(t);
      expect(
        find.textContaining('being used by a running container'),
        findsOneWidget,
      );
      await finish(t);
    });

    testWidgets('pull shows progress then closes', (t) async {
      await pumpApp(t);
      await goTo(t, 'Images');
      await t.tap(find.text('Pull image').first);
      await settle(t);
      await t.enterText(find.byType(TextField).last, 'alpine');
      await t.tap(find.widgetWithText(FilledButton, 'Pull'));
      await settle(t);
      expect(api.actions, contains('pull:alpine'));
      expect(find.text('Pulled alpine'), findsOneWidget);
      await finish(t);
    });

    testWidgets('clean up lists what goes and reports the result', (t) async {
      await pumpApp(t);
      await goTo(t, 'Images');
      await t.tap(find.widgetWithText(OutlinedButton, 'Clean up'));
      await settle(t);
      expect(find.text('Remove 1 untagged images?'), findsOneWidget);
      await t.tap(find.text('Remove untagged'));
      await settle(t);
      expect(api.actions, contains('prune:images'));
      expect(find.textContaining('Removed 1 images'), findsOneWidget);
      await finish(t);
    });
  });

  group('volumes and networks', () {
    testWidgets('create validates, then adds', (t) async {
      await pumpApp(t);
      await goTo(t, 'Volumes');
      await t.tap(find.widgetWithText(FilledButton, 'Create volume'));
      await settle(t);
      await t.tap(find.widgetWithText(FilledButton, 'Create'));
      await settle(t);
      expect(find.text('Enter a name.'), findsOneWidget);
      await t.enterText(find.byType(TextField).last, 'bad name');
      await t.tap(find.widgetWithText(FilledButton, 'Create'));
      await settle(t);
      expect(find.textContaining('Use letters'), findsOneWidget);
      await t.enterText(find.byType(TextField).last, 'fresh');
      await t.tap(find.widgetWithText(FilledButton, 'Create'));
      await settle(t);
      expect(api.actions, contains('mkvol:fresh'));
      expect(find.text('fresh'), findsOneWidget);
      await finish(t);
    });

    testWidgets('deleting a volume warns about data loss', (t) async {
      await pumpApp(t);
      await goTo(t, 'Volumes');
      await openMenu(t, 'Actions for scratch', 'Delete…');
      expect(find.textContaining('cannot be recovered'), findsOneWidget);
      await t.tap(find.text('Delete volume'));
      await settle(t);
      expect(api.actions, contains('rmvol:scratch'));
      await finish(t);
    });

    testWidgets('unused-only filter and search narrow the list', (t) async {
      await pumpApp(t);
      await goTo(t, 'Volumes');
      await t.tap(find.text('Unused only'));
      await settle(t);
      expect(find.text('pgdata'), findsNothing);
      expect(find.text('scratch'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'zzz');
      await settle(t);
      expect(find.text('No matching volumes'), findsOneWidget);
      await finish(t);
    });

    testWidgets('built-in networks have no remove action', (t) async {
      await pumpApp(t);
      await goTo(t, 'Networks');
      expect(find.byTooltip('Actions for bridge'), findsNothing);
      expect(find.byTooltip('Actions for shop_default'), findsOneWidget);
      await finish(t);
    });
  });

  group('compose', () {
    testWidgets('shows the project and stops everything in it', (t) async {
      await pumpApp(t);
      await goTo(t, 'Compose');
      expect(find.text('2/3 running'), findsOneWidget);
      await t.tap(find.text('Stop all'));
      await settle(t);
      expect(api.actions.where((a) => a.startsWith('stop:')), hasLength(2));
      expect(find.text('Stopped shop'), findsOneWidget);
      await finish(t);
    });

    testWidgets('start all only starts what is stopped', (t) async {
      await pumpApp(t);
      await goTo(t, 'Compose');
      await t.tap(find.text('Start all'));
      await settle(t);
      expect(api.actions.where((a) => a.startsWith('start:')), hasLength(1));
      await finish(t);
    });

    testWidgets('tapping a service opens its detail page', (t) async {
      await pumpApp(t);
      await goTo(t, 'Compose');
      await t.tap(find.text('db').first);
      await settle(t);
      expect(find.text('LOGS'), findsOneWidget);
      await finish(t);
    });
  });

  group('container management', () {
    testWidgets('menu removes with the volume option', (t) async {
      await pumpApp(t);
      await openMenu(t, 'More actions for web', 'Remove…');
      expect(find.text('Remove web?'), findsOneWidget);
      await t.tap(find.byType(CheckboxListTile));
      await t.pump();
      await t.tap(find.text('Remove container'));
      await settle(t);
      expect(api.actions.single, endsWith('force=true:volumes=true'));
      expect(find.text('Removed web'), findsOneWidget);
      await finish(t);
    });

    testWidgets('stop and restart need no confirmation', (t) async {
      await pumpApp(t);
      await openMenu(t, 'More actions for cache', 'Stop');
      expect(api.actions.single, startsWith('stop:cache'));
      await finish(t);
    });

    testWidgets('rename validates the name', (t) async {
      await pumpApp(t);
      await openMenu(t, 'More actions for cache', 'Rename…');
      await t.enterText(find.byType(TextField).last, '-nope');
      await t.tap(find.text('Rename'));
      await settle(t);
      expect(find.textContaining('Use letters'), findsOneWidget);
      await t.enterText(find.byType(TextField).last, 'cache2');
      await t.tap(find.text('Rename'));
      await settle(t);
      expect(api.actions.single, endsWith(':cache2'));
      await finish(t);
    });

    testWidgets('detail page hides env values until asked', (t) async {
      await pumpApp(t);
      await t.tap(find.text('db').first);
      await settle(t);
      await t.scrollUntilVisible(
        find.textContaining('ENVIRONMENT'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tap(find.textContaining('ENVIRONMENT'));
      await settle(t);
      expect(find.text('API_KEY'), findsOneWidget);
      expect(find.textContaining('s3cret'), findsNothing);
      await t.tap(find.text('Show values'));
      await settle(t);
      expect(find.text('s3cret-value'), findsOneWidget);
      await finish(t);
    });

    testWidgets('detail page filters log lines', (t) async {
      await pumpApp(t);
      await t.tap(find.text('db').first);
      await settle(t);
      expect(
        find.textContaining('upstream timed out', findRichText: true),
        findsOneWidget,
      );
      await t.enterText(
        find.widgetWithText(TextField, 'Filter lines').first,
        'listening',
      );
      await settle(t);
      expect(
        find.textContaining('upstream timed out', findRichText: true),
        findsNothing,
      );
      expect(
        find.textContaining('listening on :80', findRichText: true),
        findsOneWidget,
      );
      await finish(t);
    });
  });

  group('run container', () {
    testWidgets('empty form is rejected with a reason', (t) async {
      await pumpApp(t);
      await openRun(t);
      await settle(t);
      await t.tap(find.widgetWithText(FilledButton, 'Run'));
      await settle(t);
      expect(find.textContaining('Enter an image'), findsOneWidget);
      expect(api.created, isEmpty);
      await finish(t);
    });

    testWidgets('pulls a missing image, then creates and starts', (t) async {
      await pumpApp(t);
      await openRun(t);
      await settle(t);
      final fields = dialogFields();
      await t.enterText(fields.at(0), 'alpine');
      await t.enterText(fields.at(1), 'tmp');
      await t.enterText(fields.at(2), '8080:80');
      await t.tap(find.widgetWithText(FilledButton, 'Run'));
      await settle(t);
      expect(api.actions.first, 'pull:alpine');
      expect(api.created.single.name, 'tmp');
      expect(api.created.single.ports.single.hostPort, 8080);
      expect(api.actions.last, startsWith('start:'));
      expect(find.text('Started tmp'), findsOneWidget);
      await finish(t);
    });

    testWidgets('Docker errors stay in the dialog', (t) async {
      api.actionFails = const DockerException(
        DockerErrorKind.server,
        'port is already allocated',
      );
      await pumpApp(t);
      await openRun(t);
      await settle(t);
      await t.enterText(dialogFields().at(0), 'nginx:1.27');
      await t.tap(find.widgetWithText(FilledButton, 'Run'));
      await settle(t);
      expect(find.textContaining('port is already allocated'), findsOneWidget);
      expect(find.text('Run container'), findsWidgets);
      await finish(t);
    });

    testWidgets('Docker Hub search fills the image field', (t) async {
      await pumpApp(t);
      await openRun(t);
      await settle(t);
      await t.enterText(dialogFields().at(0), 'ngi');
      await t.tap(find.byTooltip('Search Docker Hub'));
      await settle(t);
      expect(find.text('Official'), findsOneWidget);
      await t.tap(find.textContaining('Official build'));
      await settle(t);
      expect(
        t.widget<TextField>(dialogFields().at(0)).controller!.text,
        'nginx',
      );
      await finish(t);
    });
  });

  group('registry login', () {
    testWidgets('validates, signs in, then offers sign out', (t) async {
      await pumpApp(t);
      await goTo(t, 'Images');
      await t.tap(find.widgetWithText(OutlinedButton, 'Sign in').first);
      await settle(t);
      await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await settle(t);
      expect(find.text('Enter your username.'), findsOneWidget);
      expect(find.textContaining('Enter your password'), findsOneWidget);

      await t.enterText(dialogFields().at(1), 'me');
      await t.enterText(dialogFields().at(2), 'secret-token');
      await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await settle(t);
      expect(api.loggedIn?.username, 'me');
      expect(find.text('Signed in to docker.io as me'), findsOneWidget);
      expect(find.text('me'), findsWidgets);
      // The password is never shown again.
      expect(find.textContaining('secret-token'), findsNothing);
      await finish(t);
    });

    testWidgets('the account avatar signs in, opens Settings, signs out', (
      t,
    ) async {
      await pumpApp(t);
      Future<void> openMenu() async {
        await t.tap(find.byType(PopupMenuButton<String>).first);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
      }

      // Signed out: the menu offers sign in, and names no one.
      await openMenu();
      expect(find.text('Not signed in'), findsOneWidget);
      expect(find.text('Sign out'), findsNothing);
      await t.tap(find.text('Sign in to registry'));
      await settle(t);
      await t.enterText(dialogFields().at(1), 'me');
      await t.enterText(dialogFields().at(2), 'secret-token');
      await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await settle(t);
      expect(api.loggedIn?.username, 'me');

      // Signed in: the avatar carries the initial and the menu the name.
      expect(find.text('M'), findsOneWidget);
      await openMenu();
      expect(find.text('me'), findsWidgets);
      await t.tap(find.text('Sign out'));
      await settle(t);
      expect(find.text('Signed out of docker.io'), findsOneWidget);
      expect(find.text('M'), findsNothing);

      // Settings opens from the same menu.
      await openMenu();
      await t.tap(find.text('Settings').last);
      await settle(t);
      expect(find.text('Settings'), findsWidgets);
      await finish(t);
    });

    testWidgets('a refusal stays in the dialog with a hint', (t) async {
      api.loginFails = const DockerException(
        DockerErrorKind.server,
        'incorrect username or password',
        hint: 'Check the username and password.',
      );
      await pumpApp(t);
      await goTo(t, 'Images');
      await t.tap(find.widgetWithText(OutlinedButton, 'Sign in').first);
      await settle(t);
      await t.enterText(dialogFields().at(1), 'me');
      await t.enterText(dialogFields().at(2), 'bad');
      await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await settle(t);
      expect(
        find.textContaining('incorrect username or password'),
        findsOneWidget,
      );
      expect(find.text('Sign in to a registry'), findsOneWidget);
      await finish(t);
    });

    testWidgets('password field is obscured until revealed', (t) async {
      await pumpApp(t);
      await goTo(t, 'Images');
      await t.tap(find.widgetWithText(OutlinedButton, 'Sign in').first);
      await settle(t);
      TextField pass() => t.widget<TextField>(dialogFields().at(2));
      expect(pass().obscureText, isTrue);
      await t.tap(find.byTooltip('Show password'));
      await t.pump();
      expect(pass().obscureText, isFalse);
      await finish(t);
    });
  });

  group('docker hub', () {
    testWidgets('lists official images, then your repos after sign in', (
      t,
    ) async {
      final opened = <String>[];
      await pumpApp(t);
      await goTo(t, 'Docker Hub');
      expect(hub.asked, ['library']);
      expect(find.text('nginx'), findsOneWidget);
      expect(find.text('Official'), findsOneWidget);
      expect(find.text('1.5B'), findsOneWidget);

      await t.tap(find.widgetWithText(OutlinedButton, 'Sign in').first);
      await settle(t);
      await t.enterText(dialogFields().at(1), 'Me');
      await t.enterText(dialogFields().at(2), 'secret-token');
      await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await settle(t);
      // Follows the account without being asked.
      expect(hub.asked.last, 'me');
      expect(find.text('me/api'), findsOneWidget);
      // Private repos arrive with the sign-in, and are marked.
      expect(find.text('me/secret'), findsOneWidget);
      expect(find.text('Private'), findsOneWidget);
      expect(find.text('My repositories'), findsNothing);
      urlOpener = (u) async {
        opened.add(u.toString());
        return true;
      };
      await t.tap(find.widgetWithText(OutlinedButton, 'Manage on Docker Hub'));
      await settle(t);
      expect(opened.last, 'https://hub.docker.com/repositories/me');

      // After browsing elsewhere, one tap returns to your own.
      await t.tap(find.widgetWithText(OutlinedButton, 'me'));
      await settle(t);
      await t.enterText(dialogFields().last, 'library');
      await t.tap(find.widgetWithText(FilledButton, 'Show repositories'));
      await settle(t);
      expect(find.text('me/secret'), findsNothing);
      await t.tap(find.text('My repositories'));
      await settle(t);
      expect(find.text('me/secret'), findsOneWidget);
      await finish(t);
    });

    testWidgets('browsing a namespace that does not exist says so', (t) async {
      await pumpApp(t);
      await goTo(t, 'Docker Hub');
      await t.tap(find.widgetWithText(OutlinedButton, 'library'));
      await settle(t);
      await t.enterText(dialogFields().last, 'nobodyhere');
      await t.tap(find.widgetWithText(FilledButton, 'Show repositories'));
      await settle(t);
      expect(find.textContaining('nobodyhere'), findsWidgets);
      expect(find.textContaining('No Docker Hub user'), findsOneWidget);
      await finish(t);
    });

    testWidgets('buttons open Docker Hub in the browser', (t) async {
      final opened = <String>[];
      urlOpener = (u) async {
        opened.add(u.toString());
        return true;
      };
      addTearDown(() => urlOpener = (u) async => false);
      await pumpApp(t);
      await goTo(t, 'Docker Hub');
      await t.tap(find.widgetWithText(OutlinedButton, 'Open Docker Hub'));
      await settle(t);
      expect(opened, ['https://hub.docker.com/']);

      await t.tap(find.widgetWithText(OutlinedButton, 'Hardened Images'));
      await settle(t);
      expect(opened.last, hubHardenedCatalog);

      // Sign-in happens on Hub's site; the app only takes the token.
      await t.tap(find.widgetWithText(OutlinedButton, 'Sign in').first);
      await settle(t);
      await t.tap(find.text('Open Docker Hub in browser'));
      await settle(t);
      expect(opened.last, hubTokenPage);
      await finish(t);
    });

    testWidgets('a repository opens its own page in the app', (t) async {
      final opened = <String>[];
      urlOpener = (u) async {
        opened.add(u.toString());
        return true;
      };
      addTearDown(() => urlOpener = (u) async => false);
      await pumpApp(t);
      await goTo(t, 'Docker Hub');
      await t.tap(find.text('nginx'));
      await settle(t);

      // The page is in the app: nothing was sent to a browser.
      expect(opened, isEmpty);
      expect(hub.detailsAsked, ['library/nginx']);
      expect(find.text('Quick reference'), findsOneWidget);
      expect(find.text('Web servers'), findsOneWidget);
      expect(find.text('docker run nginx'), findsOneWidget);
      // The shell is still around it.
      expect(find.text('Sysdeck'), findsOneWidget);

      await t.tap(find.text('Tags · 3'));
      await settle(t);
      expect(find.text('1.27'), findsOneWidget);
      expect(find.text('linux/amd64, linux/arm64'), findsWidgets);

      // Pull a specific tag.
      await t.tap(find.byTooltip('Pull 1.27'));
      await settle(t);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('nginx:1.27'), findsWidgets);
      // Its suggestion list covers the Close button; dismiss it directly.
      Navigator.of(t.element(find.byType(AlertDialog))).pop();
      await settle(t);

      // Opening it on the web is still one click away.
      await t.tap(find.widgetWithText(OutlinedButton, 'Open on Docker Hub'));
      await settle(t);
      expect(opened, ['https://hub.docker.com/_/nginx']);

      await t.tap(find.byTooltip('Back to Docker Hub'));
      await settle(t);
      expect(find.text('Search all of Docker Hub'), findsOneWidget);
      await finish(t);
    });

    testWidgets('a repository that fails to load says why', (t) async {
      hub.detailFails = const DockerException(
        DockerErrorKind.server,
        'Docker Hub answered 500.',
      );
      await pumpApp(t);
      await goTo(t, 'Docker Hub');
      await t.tap(find.text('nginx'));
      await settle(t);
      expect(find.text('Could not load this repository'), findsOneWidget);
      expect(find.text('Docker Hub answered 500.'), findsOneWidget);
      hub.detailFails = null;
      await t.tap(find.text('Try again'));
      await settle(t);
      expect(find.text('Quick reference'), findsOneWidget);
      await finish(t);
    });

    testWidgets('a missing browser is reported, not silent', (t) async {
      urlOpener = (u) async => false;
      addTearDown(() => urlOpener = (u) async => false);
      await pumpApp(t);
      await goTo(t, 'Docker Hub');
      await t.tap(find.widgetWithText(OutlinedButton, 'Open Docker Hub'));
      await settle(t);
      expect(find.textContaining('Could not open a browser'), findsOneWidget);
      await finish(t);
    });

    testWidgets('searching looks across all of Docker Hub', (t) async {
      hub.byNamespace['supabase'] = [
        HubRepo(
          namespace: 'supabase',
          name: 'postgres',
          description: 'Postgres for Supabase',
          stars: 5,
          pulls: 1000,
          updated: null,
          isPrivate: false,
        ),
      ];
      await pumpApp(t);
      await goTo(t, 'Docker Hub');
      expect(find.text('supabase/postgres'), findsNothing);

      await t.enterText(find.byType(TextField).first, 'supa');
      await t.pump(const Duration(milliseconds: 500));
      await settle(t);
      // Found even though the page was showing the "library" namespace.
      expect(hub.searched, ['supa']);
      expect(find.text('supabase/postgres'), findsOneWidget);
      expect(find.text('nginx'), findsNothing);

      await t.enterText(find.byType(TextField).first, 'zzzz');
      await t.pump(const Duration(milliseconds: 500));
      await settle(t);
      expect(
        find.textContaining('No repositories match "zzzz"'),
        findsOneWidget,
      );
      // The box is still there to fix the search.
      expect(find.byType(TextField), findsWidgets);

      await t.tap(find.byTooltip('Clear search'));
      await t.pump(const Duration(milliseconds: 100));
      await settle(t);
      expect(find.text('nginx'), findsOneWidget);
      await finish(t);
    });

    testWidgets('All categories pulls every category at once', (t) async {
      HubRepo repo(String ns, String name, int pulls) => HubRepo(
        namespace: ns,
        name: name,
        description: name,
        stars: 1,
        pulls: pulls,
        updated: null,
        isPrivate: false,
      );
      hub.byNamespace['acme'] = [
        repo('acme', 'database-tools', 10),
        repo('acme', 'monitoring-agent', 500),
        repo('acme', 'iot-hub', 50),
      ];
      await pumpApp(t);
      await goTo(t, 'Docker Hub');
      await t.tap(find.byType(SelectMenu<HubCategory?>));
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('select-search')), 'All cat');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('select-option-All categories')));
      await settle(t);

      // One search per topic, each most-pulled first.
      for (final c in hubCategories) {
        expect(hub.searched, contains(c.terms));
      }
      expect(
        hub.sortedByPulls.toSet(),
        hubCategories.map((c) => c.terms).toSet(),
      );
      // Repositories from different topics are listed together, most pulled
      // first, and each once.
      expect(find.text('database-tools'), findsOneWidget);
      expect(find.text('monitoring-agent'), findsOneWidget);
      expect(find.text('iot-hub'), findsOneWidget);
      expect(
        t.getTopLeft(find.text('monitoring-agent')).dy,
        lessThan(t.getTopLeft(find.text('iot-hub')).dy),
      );
    });

    testWidgets('the Filter button browses categories', (t) async {
      hub.byNamespace['acme'] = [
        HubRepo(
          namespace: 'acme',
          name: 'database-tools',
          description: 'Tools',
          stars: 1,
          pulls: 10,
          updated: null,
          isPrivate: false,
        ),
      ];
      await pumpApp(t);
      await goTo(t, 'Docker Hub');
      // No chips cluttering the page; one button instead.
      expect(find.byType(FilterChip), findsNothing);

      final select = find.byType(SelectMenu<HubCategory?>);
      Future<void> openMenu() async {
        await t.tap(select);
        await settle(t);
      }

      Finder option(String label) =>
          find.byKey(ValueKey('select-option-$label'));

      // Rows are built lazily, so narrow the list with the search field
      // first, as a person would, then tap the row.
      final search = find.byKey(const ValueKey('select-search'));
      Future<void> choose(String label) async {
        await t.enterText(search, label);
        await t.pump();
        await t.tap(option(label));
        await settle(t);
      }

      Finder shows(String label) =>
          find.descendant(of: select, matching: find.text(label));

      // Closed, it reads like a select: "All repositories" and a chevron.
      expect(shows('All repositories'), findsOneWidget);
      await openMenu();
      expect(option('All repositories'), findsOneWidget);
      expect(hubCategories.length, 16);
      // A dropdown, not a dialog: the page stays in place behind it.
      expect(find.byType(AlertDialog), findsNothing);
      await choose('Databases & storage');
      expect(hub.searched, ['database']);
      expect(hub.sortedByPulls, ['database']);
      expect(find.text('acme/database-tools'), findsOneWidget);
      expect(find.text('nginx'), findsNothing);
      // The field names the active category and the panel has closed.
      expect(shows('Databases & storage'), findsOneWidget);
      expect(option('Networking'), findsNothing);

      // Typing takes over from the category.
      await t.enterText(find.byType(TextField).first, 'nginx');
      await t.pump(const Duration(milliseconds: 500));
      await settle(t);
      expect(shows('All repositories'), findsOneWidget);

      // "All repositories" returns to the namespace list.
      await openMenu();
      await choose('Web servers');
      expect(shows('Web servers'), findsOneWidget);
      await openMenu();
      await choose('All repositories');
      expect(shows('All repositories'), findsOneWidget);
      expect(find.text('nginx'), findsOneWidget);

      // The panel has a search field; typing narrows the options.
      await openMenu();
      expect(search, findsOneWidget);
      await t.enterText(search, 'net');
      await t.pump();
      expect(option('Networking'), findsOneWidget);
      expect(option('Databases & storage'), findsNothing);
      await t.enterText(search, 'zzzz');
      await t.pump();
      expect(find.textContaining('No matches for "zzzz"'), findsOneWidget);
      // Enter on a narrowed list picks the first match.
      await t.enterText(search, 'web');
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(t);
      expect(shows('Web servers'), findsOneWidget);
      await openMenu();
      await choose('All repositories');

      // Escape closes it without changing anything; arrows and Enter pick.
      await openMenu();
      expect(option('Networking'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
      expect(option('Networking'), findsNothing);
      await openMenu();
      // "All repositories" is first, "All categories" second, then topics.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(t);
      expect(shows('Networking'), findsOneWidget);
      await finish(t);
    });

    testWidgets('pages through a long namespace', (t) async {
      hub.byNamespace['big'] = [
        for (var i = 1; i <= 60; i++)
          HubRepo(
            namespace: 'big',
            name: 'app${i.toString().padLeft(2, '0')}',
            description: '',
            stars: 0,
            pulls: i,
            updated: DateTime(2026, 1, 1),
            isPrivate: false,
          ),
      ];
      await pumpApp(t);
      await goTo(t, 'Docker Hub');
      // Official images are a single page: no pager.
      expect(find.byTooltip('Next page'), findsNothing);

      await t.tap(find.widgetWithText(OutlinedButton, 'library'));
      await settle(t);
      await t.enterText(dialogFields().last, 'big');
      await t.tap(find.widgetWithText(FilledButton, 'Show repositories'));
      await settle(t);
      expect(find.text('big/app01'), findsOneWidget);
      await toPager(t);
      expect(find.text('Page 1 of 3'), findsOneWidget);
      expect(find.textContaining('Showing 1–25 of 60'), findsOneWidget);
      expect(
        t
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.chevron_left),
            )
            .onPressed,
        isNull,
      );

      await t.tap(find.byTooltip('Next page'));
      await settle(t);
      expect(find.text('big/app01'), findsNothing);
      await toPager(t);
      expect(find.textContaining('Showing 26–50 of 60'), findsOneWidget);

      await t.tap(find.byTooltip('Next page'));
      await settle(t);
      await toPager(t);
      expect(find.textContaining('Showing 51–60 of 60'), findsOneWidget);
      expect(
        t
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.chevron_right),
            )
            .onPressed,
        isNull,
      );
      expect(hub.pagesAsked.where((p) => p > 1), [2, 3]);

      await t.tap(find.byTooltip('Previous page'));
      await settle(t);
      expect(find.text('Page 2 of 3'), findsOneWidget);
      await finish(t);
    });

    testWidgets('pull opens the pull dialog prefilled', (t) async {
      await pumpApp(t);
      await goTo(t, 'Docker Hub');
      await t.tap(find.byTooltip('Pull nginx'));
      await settle(t);
      expect(find.text('Pull image'), findsOneWidget);
      expect(
        t.widget<TextField>(dialogFields().first).controller!.text,
        'nginx:latest',
      );
      await finish(t);
    });

    testWidgets('fits a phone', (t) async {
      await pumpApp(t, size: const Size(375, 780));
      await goTo(t, 'Hub');
      expect(find.text('nginx'), findsOneWidget);
      expect(t.takeException(), isNull);
      await finish(t);
    });
  });
}

/// "Run container" lives in the account menu in the top bar.
Future<void> openRun(WidgetTester t) async {
  await t.tap(find.byTooltip('Account'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  await t.tap(find.text('Run container'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}
