import 'dart:async';

import 'package:flutter/material.dart' show IconData, Icons;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/docker_exception.dart';
import '../data/hub_api.dart';
import '../models/resources.dart';
import 'monitor_cubit.dart';
import 'state_util.dart';

/// A browse topic. Docker Hub has no public category API, so each topic runs
/// an ordinary Hub-wide search for [terms].
class HubCategory {
  const HubCategory(this.label, this.terms, this.icon);
  final String label;
  final String terms;
  final IconData icon;
}

/// Every topic at once: the most pulled repositories of each, merged.
const hubAllCategories = HubCategory(
  'All categories',
  '*',
  Icons.apps_outlined,
);

const hubCategories = <HubCategory>[
  HubCategory('Networking', 'networking', Icons.hub_outlined),
  HubCategory('Security', 'security', Icons.shield_outlined),
  HubCategory('Languages & frameworks', 'framework', Icons.code),
  HubCategory('Integration & delivery', 'ci cd', Icons.sync_alt),
  HubCategory('Message queues', 'message queue', Icons.queue_outlined),
  HubCategory('API management', 'api gateway', Icons.api),
  HubCategory('Internet of things', 'iot', Icons.sensors),
  HubCategory(
    'Machine learning & AI',
    'machine learning',
    Icons.psychology_outlined,
  ),
  HubCategory('Developer tools', 'developer tools', Icons.build_outlined),
  HubCategory('Data science', 'data science', Icons.insights),
  HubCategory('Web servers', 'web server', Icons.dns_outlined),
  HubCategory('Operating systems', 'operating system', Icons.computer),
  HubCategory('Content management system', 'cms', Icons.article_outlined),
  HubCategory('Databases & storage', 'database', Icons.storage_outlined),
  HubCategory(
    'Monitoring & observability',
    'monitoring',
    Icons.monitor_heart_outlined,
  ),
  HubCategory('Web analytics', 'web analytics', Icons.bar_chart),
];

class HubState {
  const HubState({
    this.chosen,
    this.query = '',
    this.category,
    this.page = 1,
    this.loading = false,
    this.repos = const [],
    this.total = 0,
    this.loaded = false,
    this.error,
    this.notice,
    this.loadedFor,
  });

  /// A namespace picked by hand; null follows the signed-in account.
  final String? chosen;

  /// What is typed in the search box. Non-empty searches all of Docker Hub
  /// instead of listing the namespace.
  final String query;

  /// The browse topic picked from the list, if any.
  final HubCategory? category;
  final int page;
  final bool loading;
  final List<HubRepo> repos;
  final int total;
  final bool loaded;
  final DockerException? error;

  /// Why private repositories may be missing, if Hub refused the sign-in.
  final String? notice;

  /// The namespace the list on screen belongs to.
  final String? loadedFor;

  HubState copyWith({
    Object? chosen = keep,
    String? query,
    Object? category = keep,
    int? page,
    bool? loading,
    List<HubRepo>? repos,
    int? total,
    bool? loaded,
    Object? error = keep,
    Object? notice = keep,
    Object? loadedFor = keep,
  }) => HubState(
    chosen: pick<String>(chosen, this.chosen),
    query: query ?? this.query,
    category: pick<HubCategory>(category, this.category),
    page: page ?? this.page,
    loading: loading ?? this.loading,
    repos: repos ?? this.repos,
    total: total ?? this.total,
    loaded: loaded ?? this.loaded,
    error: pick<DockerException>(error, this.error),
    notice: pick<String>(notice, this.notice),
    loadedFor: pick<String>(loadedFor, this.loadedFor),
  );
}

/// Repositories published on Docker Hub for one namespace. The namespace
/// follows the Docker Hub account you are signed in to, unless you pick
/// another one; before sign-in it shows Docker's official images.
class HubCubit extends Cubit<HubState> {
  HubCubit(this.monitor, {this.api}) : super(const HubState()) {
    _monitorSub = monitor.stream.listen((_) => _onMonitor());
  }

  final MonitorCubit monitor;

  /// Overridable for tests.
  final HubApi? api;
  HubApi? _made;
  HubApi get _client => api ?? (_made ??= createHubApi());

  /// The Hub client, for pages that load one repository.
  HubApi get client => _client;

  StreamSubscription<Object?>? _monitorSub;
  Timer? _debounce;
  bool _loading = false;
  bool _stale = false;

  /// Repositories per page.
  static const pageSize = 25;

  /// In [hubAllCategories] each topic gives this many per page, so a page
  /// holds up to this times the number of topics, most pulled first.
  static const perCategory = 5;

  bool get allCategories => state.category == hubAllCategories && query.isEmpty;

  String get query => state.query;
  bool get searching => term.isNotEmpty;
  HubCategory? get category => state.category;

  /// What is actually searched: typed text, else the chosen topic.
  String get term => query.isNotEmpty ? query : (category?.terms ?? '');
  int get page => state.page;
  bool get loading => state.loading;
  int get pageCount => total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;
  List<HubRepo> get repos => state.repos;
  int get total => state.total;
  bool get loaded => state.loaded;
  DockerException? get error => state.error;
  String? get notice => state.notice;

  String get namespace {
    final chosen = state.chosen;
    if (chosen != null) return chosen;
    final user = monitor.registryUser;
    if (user != null && user.isHub && user.username.isNotEmpty) {
      return user.username.toLowerCase();
    }
    return 'library';
  }

  /// Signed in to Docker Hub itself (not another registry).
  bool get signedIn {
    final u = monitor.registryUser;
    return u != null && u.isHub && u.username.isNotEmpty;
  }

  /// Whether [namespace] is the signed-in account's own.
  bool get isOwn => isOwnNamespace(namespace);

  bool isOwnNamespace(String ns) {
    final u = monitor.registryUser;
    return u != null && u.isHub && u.username.toLowerCase() == ns;
  }

  void _emit(HubState s) {
    if (!isClosed) emit(s);
  }

  void _onMonitor() {
    // Signing in or out changes the default namespace.
    final loadedFor = state.loadedFor;
    if (loadedFor != null && namespace != loadedFor) {
      _emit(state.copyWith(page: 1));
      refresh();
    }
  }

  /// Searches every public repository on Hub once typing pauses; an empty
  /// [value] goes back to the namespace listing.
  void setQuery(String value) {
    final q = value.trim();
    if (q == query) return;
    _emit(
      state.copyWith(
        query: q,
        category: q.isNotEmpty ? null : state.category,
        page: 1,
      ),
    );
    _debounce?.cancel();
    _debounce = Timer(
      q.isEmpty ? Duration.zero : const Duration(milliseconds: 350),
      () {
        _emit(state.copyWith(loading: true));
        refresh();
      },
    );
  }

  /// Browses a topic; choosing the active one again goes back to the
  /// namespace listing.
  Future<void> setCategory(HubCategory? value) {
    _emit(
      state.copyWith(
        category: value == state.category ? null : value,
        query: '',
        page: 1,
        loading: true,
      ),
    );
    return refresh();
  }

  /// Shows another user's or organisation's repositories.
  Future<void> setNamespace(String value) {
    _emit(state.copyWith(chosen: value.trim().toLowerCase(), page: 1));
    return refresh();
  }

  /// Back to the signed-in account (or official images).
  Future<void> resetNamespace() {
    _emit(state.copyWith(chosen: null, page: 1));
    return refresh();
  }

  /// Moves to [target] (clamped) and loads it, keeping the old rows on
  /// screen until the new ones arrive.
  Future<void> goToPage(int target) {
    final t = target.clamp(1, pageCount);
    if (t == page && loaded) return Future.value();
    _emit(state.copyWith(page: t, loading: true));
    return refresh();
  }

  /// One request per topic, together; a topic that fails is left out unless
  /// every one does.
  Future<HubRepoPage> _searchAll() async {
    DockerException? failure;
    final pages = await Future.wait(
      hubCategories.map((c) async {
        try {
          return await _client.search(
            c.terms,
            page: page,
            pageSize: perCategory,
            byPulls: true,
          );
        } on DockerException catch (e) {
          failure = e;
          return null;
        }
      }),
    );
    final got = pages.whereType<HubRepoPage>().toList();
    if (got.isEmpty && failure != null) throw failure!;
    final seen = <String>{};
    final repos = <HubRepo>[
      for (final p in got)
        for (final r in p.repos)
          if (seen.add('${r.namespace}/${r.name}')) r,
    ]..sort((a, b) => b.pulls.compareTo(a.pulls));
    // The deepest topic sets how many pages there are.
    final deepest = got.fold<int>(0, (m, p) => p.total > m ? p.total : m);
    final pageCount = (deepest + perCategory - 1) ~/ perCategory;
    return HubRepoPage(repos: repos, total: pageCount * pageSize);
  }

  Future<void> refresh() async {
    final ns = namespace;
    final q = term;
    if (_loading) {
      // A newer namespace was asked for mid-request; run again afterwards.
      _stale = true;
      return;
    }
    _loading = true;
    try {
      final result = allCategories
          ? await _searchAll()
          : q.isNotEmpty
          ? await _client.search(
              q,
              page: page,
              pageSize: pageSize,
              byPulls: query.isEmpty,
            )
          : await _client.repositories(
              ns,
              auth: isOwnNamespace(ns) ? monitor.registryCredentials : null,
              page: page,
              pageSize: pageSize,
            );
      if (isClosed) return;
      if (q != term) {
        // Typing moved on while this was loading.
        _stale = true;
      } else if (q.isNotEmpty || ns == namespace) {
        var next = state.copyWith(
          repos: result.repos,
          total: result.total,
          notice: result.authNote,
          error: null,
          loaded: true,
          loadedFor: q.isEmpty ? ns : state.loadedFor,
        );
        // The list shrank under us (repos deleted): step back to the end.
        if (next.repos.isEmpty && next.total > 0 && next.page > pageCount) {
          next = next.copyWith(page: (next.total + pageSize - 1) ~/ pageSize);
          _stale = true;
        }
        _emit(next);
      }
    } on DockerException catch (e) {
      if (isClosed) return;
      var next = state.copyWith(error: e, loaded: true);
      // Different namespace: drop the old list rather than show it under
      // the wrong name.
      if (q.isNotEmpty || state.loadedFor != ns) {
        next = next.copyWith(
          repos: const [],
          total: 0,
          loadedFor: q.isEmpty ? ns : state.loadedFor,
        );
      }
      _emit(next);
    } finally {
      _loading = false;
      if (!isClosed) _emit(state.copyWith(loading: false));
    }
    if (isClosed) return;
    if (_stale) {
      _stale = false;
      unawaited(refresh());
    }
  }

  @override
  Future<void> close() {
    _debounce?.cancel();
    _monitorSub?.cancel();
    (api ?? _made)?.close();
    return super.close();
  }
}
