import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/cli_runner.dart';
import '../data/docker_exception.dart';
import '../data/mcp_cli.dart';
import '../models/endpoint.dart';
import '../models/mcp.dart';
import 'monitor_cubit.dart';
import 'state_util.dart';

enum McpAvailability {
  /// Not asked yet.
  unknown,
  available,

  /// docker works but has no `mcp` plugin.
  missing,

  /// Remote hosts and browsers: the toolkit lives on the local machine.
  unsupported,
}

/// One list the page shows: its data, whether it loaded, and why not.
class McpSection<T> {
  const McpSection({
    this.items = const [],
    this.loaded = false,
    this.loading = false,
    this.error,
  });

  final List<T> items;
  final bool loaded;
  final bool loading;
  final DockerException? error;

  McpSection<T> copyWith({
    List<T>? items,
    bool? loaded,
    bool? loading,
    Object? error = keep,
  }) => McpSection<T>(
    items: items ?? this.items,
    loaded: loaded ?? this.loaded,
    loading: loading ?? this.loading,
    error: pick<DockerException>(error, this.error),
  );
}

class McpState {
  const McpState({
    this.availability = McpAvailability.unknown,
    this.availabilityError,
    this.servers = const McpSection(),
    this.catalog = const McpSection(),
    this.profiles = const McpSection(),
    this.clients = const McpSection(),
    this.secrets = const McpSection(),
    this.oauth = const McpSection(),
    this.busy = const {},
  });

  final McpAvailability availability;
  final DockerException? availabilityError;
  final McpSection<McpServer> servers;
  final McpSection<McpCatalogServer> catalog;
  final McpSection<McpProfile> profiles;
  final McpSection<McpClient> clients;
  final McpSection<McpSecret> secrets;
  final McpSection<McpOAuthApp> oauth;
  final Set<String> busy;

  McpState copyWith({
    McpAvailability? availability,
    Object? availabilityError = keep,
    McpSection<McpServer>? servers,
    McpSection<McpCatalogServer>? catalog,
    McpSection<McpProfile>? profiles,
    McpSection<McpClient>? clients,
    McpSection<McpSecret>? secrets,
    McpSection<McpOAuthApp>? oauth,
    Set<String>? busy,
  }) => McpState(
    availability: availability ?? this.availability,
    availabilityError: pick<DockerException>(
      availabilityError,
      this.availabilityError,
    ),
    servers: servers ?? this.servers,
    catalog: catalog ?? this.catalog,
    profiles: profiles ?? this.profiles,
    clients: clients ?? this.clients,
    secrets: secrets ?? this.secrets,
    oauth: oauth ?? this.oauth,
    busy: busy ?? this.busy,
  );
}

/// State for the MCP Toolkit page: what is enabled, in which profile, which
/// AI clients are wired up, plus secrets and OAuth grants. Every action runs
/// a `docker mcp` command and then re-reads the affected list.
class McpCubit extends Cubit<McpState> {
  McpCubit(this.monitor, {this._cli})
    : _endpoint = monitor.endpoint,
      super(const McpState()) {
    _monitorSub = monitor.stream.listen((_) => _onMonitor());
  }

  final MonitorCubit monitor;
  final CliRunner? _cli;
  McpCli? _made;
  McpCli get _mcp =>
      _made ??= McpCli(_cli ?? createCliRunner(monitor.endpoint));

  StreamSubscription<Object?>? _monitorSub;
  DockerEndpoint? _endpoint;
  bool _checking = false;

  McpAvailability get availability => state.availability;
  DockerException? get availabilityError => state.availabilityError;
  McpSection<McpServer> get servers => state.servers;
  McpSection<McpCatalogServer> get catalog => state.catalog;
  McpSection<McpProfile> get profiles => state.profiles;
  McpSection<McpClient> get clients => state.clients;
  McpSection<McpSecret> get secrets => state.secrets;
  McpSection<McpOAuthApp> get oauth => state.oauth;

  bool isBusy(String key) => state.busy.contains(key);

  /// Only a local daemon has Docker Desktop's toolkit next to it.
  bool get supported => composeCliSupported(monitor.endpoint);

  void _emit(McpState s) {
    if (!isClosed) emit(s);
  }

  void _onMonitor() {
    if (monitor.endpoint == _endpoint) return;
    _endpoint = monitor.endpoint;
    _made = null;
    _emit(const McpState());
  }

  /// Finds out whether the plugin exists. Cheap, so pages call it freely.
  Future<void> checkAvailability({bool force = false}) async {
    if (!supported) {
      _emit(state.copyWith(availability: McpAvailability.unsupported));
      return;
    }
    if (_checking ||
        (!force && state.availability == McpAvailability.available)) {
      return;
    }
    _checking = true;
    try {
      final ok = await _mcp.available();
      _emit(
        state.copyWith(
          availability: ok
              ? McpAvailability.available
              : McpAvailability.missing,
          availabilityError: null,
        ),
      );
    } on DockerException catch (e) {
      _emit(
        state.copyWith(
          availability: e.kind == DockerErrorKind.unsupported
              ? McpAvailability.missing
              : McpAvailability.unknown,
          availabilityError: e,
        ),
      );
    } finally {
      _checking = false;
    }
  }

  Future<void> _load<T>(
    McpSection<T> Function(McpState) get,
    McpState Function(McpState, McpSection<T>) put,
    Future<List<T>> Function() read,
  ) async {
    if (get(state).loading || isClosed) return;
    if (state.availability != McpAvailability.available) {
      await checkAvailability();
      if (state.availability != McpAvailability.available) return;
    }
    _emit(put(state, get(state).copyWith(loading: true)));
    try {
      final items = await read();
      _emit(put(state, get(state).copyWith(items: items, error: null)));
    } on DockerException catch (e) {
      _emit(put(state, get(state).copyWith(error: e)));
    } finally {
      _emit(put(state, get(state).copyWith(loading: false, loaded: true)));
    }
  }

  Future<void> refreshServers() => _load(
    (s) => s.servers,
    (s, v) => s.copyWith(servers: v),
    _mcp.enabledServers,
  );
  Future<void> refreshCatalog() =>
      _load((s) => s.catalog, (s, v) => s.copyWith(catalog: v), _mcp.catalog);
  Future<void> refreshProfiles() => _load(
    (s) => s.profiles,
    (s, v) => s.copyWith(profiles: v),
    _mcp.profiles,
  );
  Future<void> refreshClients() =>
      _load((s) => s.clients, (s, v) => s.copyWith(clients: v), _mcp.clients);
  Future<void> refreshSecrets() =>
      _load((s) => s.secrets, (s, v) => s.copyWith(secrets: v), _mcp.secrets);
  Future<void> refreshOAuth() =>
      _load((s) => s.oauth, (s, v) => s.copyWith(oauth: v), _mcp.oauthApps);

  bool isEnabled(String server) => servers.items.any((s) => s.name == server);

  /// Runs [task] with [key] marked busy, then re-reads with [after]. Throws
  /// whatever the task throws, so the page can report it.
  Future<void> _mutate(
    String key,
    Future<void> Function() task,
    Future<void> Function() after,
  ) async {
    if (state.busy.contains(key)) return;
    _emit(state.copyWith(busy: {...state.busy, key}));
    try {
      await task();
    } finally {
      _emit(state.copyWith(busy: {...state.busy}..remove(key)));
    }
    await after();
  }

  Future<void> enableServer(String name) =>
      _mutate('server:$name', () => _mcp.enable(name), () async {
        await refreshServers();
      });

  Future<void> disableServer(String name) =>
      _mutate('server:$name', () => _mcp.disable(name), () async {
        await refreshServers();
      });

  Future<void> createProfile(String name, {List<String> servers = const []}) =>
      _mutate(
        'profile:+',
        () => _mcp.createProfile(name, servers: servers),
        refreshProfiles,
      );

  Future<void> removeProfile(String id) =>
      _mutate('profile:$id', () => _mcp.removeProfile(id), () async {
        await refreshProfiles();
        await refreshClients();
      });

  Future<void> addServerToProfile(String id, String server) => _mutate(
    'profile:$id',
    () => _mcp.addServerToProfile(id, server),
    refreshProfiles,
  );

  Future<void> connectClient(String name, {String? profile}) => _mutate(
    'client:$name',
    () => _mcp.connectClient(name, profile: profile),
    refreshClients,
  );

  Future<void> disconnectClient(String name) => _mutate(
    'client:$name',
    () => _mcp.disconnectClient(name),
    refreshClients,
  );

  Future<void> setSecret(String name, String value) => _mutate(
    'secret:$name',
    () => _mcp.setSecret(name, value),
    refreshSecrets,
  );

  Future<void> removeSecret(String name) =>
      _mutate('secret:$name', () => _mcp.removeSecret(name), refreshSecrets);

  Future<void> authorize(String app) =>
      _mutate('oauth:$app', () => _mcp.authorize(app), refreshOAuth);

  Future<void> revoke(String app) =>
      _mutate('oauth:$app', () => _mcp.revoke(app), refreshOAuth);

  @override
  Future<void> close() {
    _monitorSub?.cancel();
    return super.close();
  }
}
