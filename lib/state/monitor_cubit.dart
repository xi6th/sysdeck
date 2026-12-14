import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/docker_api.dart';
import '../data/registry_login_source.dart';
import '../data/web_login.dart';
import '../data/docker_exception.dart';
import '../models/docker_models.dart';
import '../models/endpoint.dart';
import '../models/metrics.dart';
import '../models/resources.dart';

enum LinkState {
  /// No endpoint chosen yet (mobile / first run).
  unconfigured,
  connecting,
  live,

  /// Last poll failed. Previous data stays visible, marked stale.
  error,
}

enum ContainerFilter { all, running, attention, stopped }

/// Things you can do to one container.
enum ContainerOp { start, stop, restart, pause, unpause, kill, remove }

typedef ApiFactory = DockerApi Function(DockerEndpoint endpoint);

/// What the monitor knows at one moment. A new one is published after every
/// change, so listeners can rely on it not changing underneath them.
class MonitorState {
  const MonitorState({
    this.endpoint,
    this.link = LinkState.unconfigured,
    this.error,
    this.host,
    this.containers = const [],
    this.updatedAt,
    this.series = const {},
    this.fleet = const [],
    this.busy = const {},
    this.registryAuth,
    this.registryFromMachine = false,
  });

  final DockerEndpoint? endpoint;
  final LinkState link;
  final DockerException? error;
  final HostInfo? host;

  /// What the pages show: sorted, and without kube-system when hidden.
  final List<ContainerSummary> containers;
  final DateTime? updatedAt;

  /// Rolling metrics per container id.
  final Map<String, MetricSeries> series;

  /// Oldest first; everything within the history window.
  final List<FleetPoint> fleet;

  /// Ids with a start, stop or similar in flight.
  final Set<String> busy;

  /// The registry login, password included. Use [MonitorCubit.registryUser]
  /// for display.
  final RegistryAuth? registryAuth;

  /// The login was picked up from this computer's own Docker login rather
  /// than typed in here.
  final bool registryFromMachine;
}

/// Polls Docker, keeps rolling metric history, and exposes fleet totals.
class MonitorCubit extends Cubit<MonitorState> {
  MonitorCubit({
    required this._apiFactory,
    DockerEndpoint? endpoint,
    this._interval = const Duration(seconds: 3),
    this.backoffBase = const Duration(seconds: 2),
    this.maxBackoff = const Duration(seconds: 30),
    this._historyWindow = MetricSeries.defaultWindow,
    this.eventDebounce = const Duration(milliseconds: 250),
    RegistryLoginSource? loginSource,
    this._webLogin,
    this.loginWatch = const Duration(seconds: 10),
  }) : _loginSource = loginSource,
       super(const MonitorState()) {
    if (endpoint != null) connect(endpoint);
    if (loginSource != null) {
      _loginTimer = Timer.periodic(loginWatch, (_) => syncMachineLogin());
    }
  }

  final RegistryLoginSource? _loginSource;
  final WebLogin? _webLogin;

  /// How often this computer's Docker login is looked at for changes.
  final Duration loginWatch;
  Timer? _loginTimer;

  final ApiFactory _apiFactory;
  Duration _interval;

  /// How often Docker is polled. Changing it takes effect right away.
  Duration get interval => _interval;
  set interval(Duration value) {
    if (value == _interval) return;
    _interval = value;
    // Only re-time a poll that is merely waiting; one in flight, a retry
    // after a failure or a paused monitor keep their own schedule.
    if (_api != null && _link == LinkState.live && !_polling && !_paused) {
      _schedule(_generation, value);
    }
    _publish();
  }

  bool _hideKubeSystem = false;
  List<ContainerSummary> _allContainers = const [];

  /// Leaves Kubernetes system containers (kube-system pods) out of
  /// [containers]. They are still polled, so showing them again is instant.
  bool get hideKubeSystem => _hideKubeSystem;
  set hideKubeSystem(bool value) {
    if (value == _hideKubeSystem) return;
    _hideKubeSystem = value;
    _containers = _visible(_allContainers);
    _publish();
  }

  List<ContainerSummary> _visible(List<ContainerSummary> all) =>
      _hideKubeSystem ? all.where((c) => !c.isKubeSystem).toList() : all;

  /// Retry delay after the first failure; doubles up to [maxBackoff]. Applies
  /// to both polling and the event stream (Docker Desktop: 2 s, 30 s).
  final Duration backoffBase;
  final Duration maxBackoff;

  /// How much metric history is kept (Docker Desktop keeps one hour).
  Duration _historyWindow;
  Duration get historyWindow => _historyWindow;
  set historyWindow(Duration value) {
    if (value == _historyWindow) return;
    _historyWindow = value;
    for (final s in _series.values) {
      s.window = value;
    }
    if (_fleet.isNotEmpty) {
      final cutoff = _fleet.last.at.subtract(value);
      _fleet.removeWhere((p) => p.at.isBefore(cutoff));
    }
    _publish();
  }

  /// Wait this long after a container event so a burst becomes one refresh.
  final Duration eventDebounce;

  DockerEndpoint? _endpoint;
  DockerApi? _api;
  Timer? _timer;
  int _generation = 0;
  int _failures = 0;
  bool _paused = false;
  bool _polling = false;
  bool _dirty = false; // an event arrived while a poll was in flight

  StreamSubscription<DockerEvent>? _events;
  Timer? _eventRetry;
  Timer? _eventDebounce;
  int _eventFailures = 0;

  LinkState _link = LinkState.unconfigured;
  DockerException? _error;
  HostInfo? _host;
  List<ContainerSummary> _containers = const [];
  DateTime? _updatedAt;
  final Map<String, MetricSeries> _series = {};
  final List<FleetPoint> _fleet = [];

  final Set<String> _busy = {};

  /// Publishes the current picture as the new state.
  void _publish() {
    if (isClosed) return;
    emit(
      MonitorState(
        endpoint: _endpoint,
        link: _link,
        error: _error,
        host: _host,
        containers: List.unmodifiable(_containers),
        updatedAt: _updatedAt,
        series: Map.unmodifiable(_series),
        fleet: List.unmodifiable(_fleet),
        busy: Set.unmodifiable(_busy),
        registryAuth: _registryAuth,
        registryFromMachine: _registryFromMachine,
      ),
    );
  }

  DockerEndpoint? get endpoint => state.endpoint;

  /// The live API handle, shared with detail pages. Null until connected.
  DockerApi? get api => _api;
  LinkState get link => state.link;
  DockerException? get error => state.error;
  HostInfo? get host => state.host;
  List<ContainerSummary> get containers => state.containers;
  DateTime? get updatedAt => state.updatedAt;

  /// True once at least one poll succeeded for the current endpoint.
  bool get hasData => state.updatedAt != null;

  MetricSeries? seriesFor(String id) => state.series[id];

  /// Oldest first; everything within [historyWindow].
  List<FleetPoint> get fleetHistory => state.fleet;
  ContainerSummary? containerById(String id) {
    for (final c in state.containers) {
      if (c.id == id) return c;
    }
    return null;
  }

  RegistryAuth? _registryAuth;

  /// Who is signed in to a registry, if anyone (password omitted).
  RegistryAuth? get registryUser => state.registryAuth?.withoutSecret();

  /// The full login, for sending to the registry it belongs to only.
  RegistryAuth? get registryCredentials => state.registryAuth;

  /// Verifies the credentials with the registry, then keeps them for this
  /// session. Throws [DockerException] if refused.
  Future<void> loginRegistry(
    RegistryAuth auth, {
    bool fromMachine = false,
  }) async {
    final api = _api;
    if (api == null) {
      throw const DockerException(
        DockerErrorKind.unreachable,
        'Not connected to Docker.',
      );
    }
    await api.login(auth);
    _registryAuth = auth;
    _registryFromMachine = fromMachine;
    _registryOptOut = false;
    api.registryAuth = auth;
    _publish();
  }

  /// Signs out. A sign-out the user asked for also stops the app picking the
  /// computer's login up again until they ask for it.
  void logoutRegistry({bool byUser = true}) {
    _registryAuth = null;
    _registryFromMachine = false;
    if (byUser) _registryOptOut = true;
    _api?.registryAuth = null;
    _publish();
  }

  bool _registryFromMachine = false;
  bool _registryOptOut = false;
  String? _rejectedLogin;
  bool _syncing = false;
  Completer<void>? _syncDone;

  /// Whether Docker Hub can be signed in to through the browser here.
  bool get canWebLogin =>
      (_webLogin?.supported ?? false) && _loginSource != null;

  /// Signs in through the browser: reports the code to confirm, then, once
  /// the website has signed the user in, connects the app to that account
  /// straight away. Cancel the subscription to abandon it.
  Stream<WebLoginEvent> startWebLogin() {
    final web = _webLogin;
    if (web == null || !web.supported) {
      return Stream.value(
        const WebLoginDone(
          ok: false,
          message: 'Signing in through the browser is not available here.',
        ),
      );
    }
    // asyncMap, not an async* loop: cancelling must reach the sign-in at once
    // so the docker process is stopped, not at the next event.
    return web.start().asyncMap((e) async {
      if (e is! WebLoginDone || !e.ok) return e;
      final who = await syncMachineLogin(force: true);
      return who == null
          ? const WebLoginDone(
              ok: false,
              message:
                  'You signed in, but the app could not use that login. '
                  'Try an access token instead.',
            )
          : const WebLoginDone(ok: true);
    });
  }

  /// Whether this computer's Docker login can be looked for at all.
  bool get canUseMachineLogin => _loginSource != null;

  /// Follows this computer's Docker login: connects to it when one appears
  /// (a browser sign-in, `docker login`, Docker Desktop), and lets go of it
  /// when it is removed. A login typed in here is never replaced, and a
  /// sign-out by the user is respected unless [force] is set. Returns the
  /// account now connected from the computer, or null.
  Future<String?> syncMachineLogin({bool force = false}) async {
    final source = _loginSource;
    if (source == null || _api == null || isClosed) return null;
    // One look at a time; a caller who arrives meanwhile waits its turn so a
    // request from the user is never swallowed by a background check.
    while (_syncing) {
      await _syncDone?.future;
      if (isClosed) return null;
    }
    if (_registryOptOut && !force) return null;
    _syncing = true;
    final done = _syncDone = Completer<void>();
    try {
      final found = await source.read();
      final current = _registryAuth;
      if (found == null) {
        if (current != null && _registryFromMachine) {
          logoutRegistry(byUser: false);
        }
        return null;
      }
      if (current != null && !_registryFromMachine) return null;
      if (current != null &&
          current.username == found.username &&
          current.password == found.password) {
        return found.username;
      }
      final key = '${found.username}\u0000${found.password}';
      if (_rejectedLogin == key && !force) return null;
      try {
        await loginRegistry(found, fromMachine: true);
        _rejectedLogin = null;
        return found.username;
      } on DockerException {
        // Do not ask the registry about the same refused login every tick.
        _rejectedLogin = key;
        return null;
      }
    } finally {
      _syncing = false;
      done.complete();
    }
  }

  /// Point the monitor at an endpoint and start polling.
  Future<void> connect(DockerEndpoint endpoint) async {
    _generation++;
    _timer?.cancel();
    _stopEvents();
    _api?.close();
    _api = null;
    _endpoint = endpoint;
    _containers = const [];
    _allContainers = const [];
    _series.clear();
    _fleet.clear();
    _host = null;
    _updatedAt = null;
    _error = null;
    _failures = 0;
    _link = LinkState.connecting;
    _publish();

    try {
      _api = _apiFactory(endpoint)..registryAuth = _registryAuth;
    } on DockerException catch (e) {
      _fail(e);
      return;
    }
    await _poll(_generation);
    unawaited(syncMachineLogin());
  }

  /// True while a start or kill for this container is in flight.
  bool isBusy(String id) => state.busy.contains(id);

  /// Throws [DockerException] if Docker refuses (e.g. already stopped).
  Future<void> start(String id) => perform(id, ContainerOp.start);
  Future<void> kill(String id) => perform(id, ContainerOp.kill);

  Future<void> perform(
    String id,
    ContainerOp op, {
    bool removeVolumes = false,
  }) => _act(
    id,
    (api) => switch (op) {
      ContainerOp.start => api.startContainer(id),
      ContainerOp.stop => api.stopContainer(id),
      ContainerOp.restart => api.restartContainer(id),
      ContainerOp.pause => api.pauseContainer(id),
      ContainerOp.unpause => api.unpauseContainer(id),
      ContainerOp.kill => api.killContainer(id),
      ContainerOp.remove => api.removeContainer(
        id,
        force: true,
        volumes: removeVolumes,
      ),
    },
  );

  Future<void> rename(String id, String name) =>
      _act(id, (api) => api.renameContainer(id, name));

  /// Creates and starts a container, pulling the image first if it is not on
  /// the host. [onPull] receives pull progress. Returns the new container id.
  Future<String> runContainer(
    RunSpec spec, {
    void Function(PullUpdate update)? onPull,
  }) async {
    final api = _api;
    if (api == null) {
      throw const DockerException(
        DockerErrorKind.unreachable,
        'Not connected to Docker.',
      );
    }
    try {
      String id;
      try {
        id = await api.createContainer(spec);
      } on DockerException catch (e) {
        if (e.kind != DockerErrorKind.notFound) rethrow;
        await for (final u in api.pullImage(spec.image)) {
          onPull?.call(u);
        }
        id = await api.createContainer(spec);
      }
      await api.startContainer(id);
      return id;
    } finally {
      if (!isClosed) await refresh();
    }
  }

  Future<void> _act(String id, Future<void> Function(DockerApi api) run) async {
    final api = _api;
    if (api == null || !_busy.add(id)) return;
    _publish();
    try {
      await run(api);
    } finally {
      _busy.remove(id);
      // Show the new state straight away rather than at the next tick.
      if (!isClosed) await refresh();
    }
  }

  /// Poll now instead of waiting for the next tick.
  Future<void> refresh() async {
    if (_api == null) return;
    _timer?.cancel();
    await _poll(_generation);
  }

  void pause() {
    _paused = true;
    _timer?.cancel();
    _stopEvents();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    if (_api != null) unawaited(refresh());
  }

  Future<void> _poll(int generation) async {
    final api = _api;
    if (api == null) return;
    _polling = true;
    _dirty = false;
    try {
      _host ??= await api.info();
      final list = await api.listContainers();
      if (generation != _generation || isClosed) return;

      final running = list.where((c) => c.isRunning).toList();
      final raws = await _fetchStats(api, running);
      if (generation != _generation || isClosed) return;

      _allContainers = _sorted(list);
      _containers = _visible(_allContainers);
      final ids = list.map((c) => c.id).toSet();
      _series.removeWhere((id, _) => !ids.contains(id));
      raws.forEach(
        (id, raw) =>
            (_series[id] ??= MetricSeries(window: historyWindow)).add(raw),
      );
      _recordFleetPoint();
      _updatedAt = DateTime.now();
      _error = null;
      _failures = 0;
      _link = LinkState.live;
      _publish();
    } on DockerException catch (e) {
      if (generation != _generation || isClosed) return;
      _fail(e);
      return;
    } finally {
      _polling = false;
    }
    if (!_paused) _startEvents(generation);
    // A change landed mid-poll, so what we just read may already be stale.
    _schedule(generation, _dirty ? Duration.zero : interval);
  }

  // ---- container events ---------------------------------------------------

  /// Follows Docker's event stream so state changes show up right away
  /// instead of at the next poll. Reconnects with exponential backoff.
  void _startEvents(int generation) {
    final api = _api;
    if (api == null || isClosed || _events != null || _eventRetry != null) {
      return;
    }
    final openedAt = DateTime.now();
    // Start slightly in the past so nothing falls between poll and subscribe.
    final stream = api.containerEvents(
      since: openedAt.subtract(const Duration(seconds: 2)),
    );
    _events = stream.listen(
      (event) {
        _eventFailures = 0;
        if (event.changesState) _onContainerEvent(generation);
      },
      onError: (Object _) => _eventsEnded(generation, openedAt),
      onDone: () => _eventsEnded(generation, openedAt),
      cancelOnError: true,
    );
  }

  void _eventsEnded(int generation, DateTime openedAt) {
    _events = null;
    if (generation != _generation || isClosed || _paused) return;
    // A connection that lasted a while was healthy; start the delay over.
    if (DateTime.now().difference(openedAt) >= maxBackoff) _eventFailures = 0;
    _eventFailures++;
    _eventRetry = Timer(_backoff(_eventFailures), () {
      _eventRetry = null;
      if (generation == _generation) _startEvents(generation);
    });
  }

  void _onContainerEvent(int generation) {
    _eventDebounce?.cancel();
    _eventDebounce = Timer(eventDebounce, () {
      if (generation != _generation || isClosed || _paused) return;
      if (_polling) {
        _dirty = true;
      } else {
        unawaited(refresh());
      }
    });
  }

  void _stopEvents() {
    _events?.cancel();
    _events = null;
    _eventRetry?.cancel();
    _eventRetry = null;
    _eventDebounce?.cancel();
    _eventDebounce = null;
    _eventFailures = 0;
  }

  /// [backoffBase] doubling per failure, capped at [maxBackoff].
  Duration _backoff(int failures) {
    final delay = backoffBase * (1 << (failures - 1).clamp(0, 10));
    return delay > maxBackoff ? maxBackoff : delay;
  }

  void _recordFleetPoint() {
    // Rates need two samples, so the very first poll has nothing to chart.
    final latest = _series.values.map((s) => s.latest).whereType<MetricPoint>();
    if (latest.isEmpty) return;
    _fleet.add(
      FleetPoint(
        at: DateTime.now(),
        cpuPercent: latest.fold(0.0, (a, p) => a + p.cpuPercent),
        memBytes: latest.fold(0, (a, p) => a + p.memUsed),
        netRate: latest.fold(0.0, (a, p) => a + p.netRxRate + p.netTxRate),
      ),
    );
    final cutoff = _fleet.last.at.subtract(historyWindow);
    _fleet.removeWhere((p) => p.at.isBefore(cutoff));
  }

  void _fail(DockerException e) {
    _error = e;
    _link = LinkState.error;
    _failures++;
    _publish();
    if (_api != null) {
      _schedule(_generation, _backoff(_failures));
    }
  }

  void _schedule(int generation, Duration delay) {
    _timer?.cancel();
    if (_paused || isClosed) return;
    _timer = Timer(delay, () => _poll(generation));
  }

  /// Fetch stats a few at a time so a big host does not open dozens of
  /// simultaneous requests.
  Future<Map<String, RawStats>> _fetchStats(
    DockerApi api,
    List<ContainerSummary> running,
  ) async {
    const batch = 8;
    final out = <String, RawStats>{};
    for (var i = 0; i < running.length; i += batch) {
      final chunk = running.skip(i).take(batch);
      await Future.wait(
        chunk.map((c) async {
          try {
            final raw = await api.stats(c.id);
            if (raw != null) out[c.id] = raw;
          } on DockerException {
            // One container failing should not hide the rest.
          }
        }),
      );
    }
    return out;
  }

  /// Problems first, then running, then everything else; name within group.
  /// Stable groups keep rows from jumping as numbers change.
  static List<ContainerSummary> _sorted(List<ContainerSummary> list) {
    int rank(ContainerSummary c) => c.needsAttention
        ? 0
        : c.isRunning
        ? 1
        : c.state == RunState.paused
        ? 2
        : 3;
    return [...list]..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  }

  // ---- fleet totals -------------------------------------------------------

  int get runningCount => _containers.where((c) => c.isRunning).length;
  int get attentionCount => _containers.where((c) => c.needsAttention).length;
  int get stoppedCount => _containers
      .where((c) => !c.isRunning && c.state != RunState.restarting)
      .length;

  double get totalCpuPercent =>
      _series.values.fold(0.0, (sum, s) => sum + (s.latest?.cpuPercent ?? 0));
  int get totalMemBytes =>
      _series.values.fold(0, (sum, s) => sum + (s.latest?.memUsed ?? 0));

  List<ContainerSummary> filtered(ContainerFilter filter, String query) {
    final q = query.trim().toLowerCase();
    return _containers.where((c) {
      final matchesFilter = switch (filter) {
        ContainerFilter.all => true,
        ContainerFilter.running => c.isRunning,
        ContainerFilter.attention => c.needsAttention,
        ContainerFilter.stopped =>
          !c.isRunning && c.state != RunState.restarting,
      };
      if (!matchesFilter) return false;
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) ||
          c.image.toLowerCase().contains(q) ||
          c.shortId.startsWith(q) ||
          c.ports.any((p) => p.label.contains(q));
    }).toList();
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    _loginTimer?.cancel();
    _stopEvents();
    _api?.close();
    return super.close();
  }
}
