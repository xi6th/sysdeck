// Read-only check against the real Docker Hub. Opt in with
// DOCKER_TEST_HUB=1; it needs internet and sends no credentials.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:systems/state/hub_cubit.dart';
import 'package:systems/data/docker_exception.dart';
import 'package:systems/data/hub_api.dart';
import 'package:systems/models/resources.dart';

void main() {
  final skip = Platform.environment['DOCKER_TEST_HUB'] == '1'
      ? null
      : 'set DOCKER_TEST_HUB=1';

  test('lists the official images', () async {
    final api = createHubApi();
    addTearDown(api.close);
    final page = await api.repositories('library');
    expect(page.total, greaterThan(50));
    expect(page.repos.first.namespace, 'library');
    expect(page.repos.any((r) => r.name == 'nginx'), isTrue);
  }, skip: skip);

  test('a valid but unused namespace is simply empty', () async {
    final api = createHubApi();
    addTearDown(api.close);
    final page = await api.repositories('zzdockermonitornobody');
    expect(page.repos, isEmpty);
    expect(page.total, 0);
  }, skip: skip);

  test('a malformed namespace is explained, not a server error', () async {
    final api = createHubApi();
    addTearDown(api.close);
    await expectLater(
      api.repositories('zz-no-such-namespace-docker-monitor-too-long'),
      throwsA(
        isA<DockerException>()
            .having((e) => e.kind, 'kind', DockerErrorKind.notFound)
            .having((e) => e.message, 'message', contains('Docker Hub')),
      ),
    );
  }, skip: skip);

  test('a refused token falls back to public repos with a note', () async {
    final api = createHubApi();
    addTearDown(api.close);
    // A made-up token for an account name that exists: Hub must refuse it.
    final page = await api.repositories(
      'library',
      auth: const RegistryAuth(username: 'library', password: 'not-a-token'),
    );
    expect(page.repos, isNotEmpty);
    expect(page.authNote, isNotNull);
  }, skip: skip);

  test('search finds repositories in any namespace, with paging', () async {
    final api = createHubApi();
    addTearDown(api.close);
    final first = await api.search('supabase');
    expect(first.total, greaterThan(25));
    expect(first.repos.length, 25);
    expect(first.repos.any((r) => r.namespace == 'supabase'), isTrue);
    final second = await api.search('supabase', page: 2);
    expect(second.repos.first.reference, isNot(first.repos.first.reference));
  }, skip: skip);

  test('every browse category finds repositories, most pulled first', () async {
    final api = createHubApi();
    addTearDown(api.close);
    for (final c in hubCategories) {
      final page = await api.search(c.terms, pageSize: 5, byPulls: true);
      expect(page.repos, isNotEmpty, reason: c.label);
      final pulls = [for (final r in page.repos) r.pulls];
      expect(pulls, orderedEquals([...pulls]..sort((a, b) => b.compareTo(a))));
      // Hub rate limits; stay polite.
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }, skip: skip);

  test('a repository page loads its overview and tags', () async {
    final api = createHubApi();
    addTearDown(api.close);
    final d = await api.detail('library', 'nginx');
    expect(d.repo.name, 'nginx');
    expect(d.overview, isNotEmpty);
    expect(d.categories, isNotEmpty);
    final t = await api.tags('library', 'nginx', pageSize: 5);
    expect(t.tags.length, 5);
    expect(t.total, greaterThan(5));
    expect(t.tags.any((x) => x.platforms.isNotEmpty), isTrue);
    await expectLater(
      api.detail('library', 'zz-no-such-repo-docker-monitor'),
      throwsA(isA<DockerException>()),
    );
  }, skip: skip);
}
