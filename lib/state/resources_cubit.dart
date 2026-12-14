import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/cli_runner.dart';
import '../data/docker_api.dart';
import '../data/docker_exception.dart';
import '../models/endpoint.dart';
import '../models/resources.dart';
import 'monitor_cubit.dart';
import 'state_util.dart';

class ResourcesState {
  const ResourcesState({
    this.images = const [],
    this.volumes = const [],
    this.networks = const [],
    this.imagesLoaded = false,
    this.volumesLoaded = false,
    this.networksLoaded = false,
    this.imagesError,
    this.volumesError,
    this.networksError,
    this.busy = const {},
  });

  final List<DockerImage> images;
  final List<DockerVolume> volumes;
  final List<DockerNetwork> networks;
  final bool imagesLoaded;
  final bool volumesLoaded;
  final bool networksLoaded;
  final DockerException? imagesError;
  final DockerException? volumesError;
  final DockerException? networksError;
  final Set<String> busy;

  ResourcesState copyWith({
    List<DockerImage>? images,
    List<DockerVolume>? volumes,
    List<DockerNetwork>? networks,
    bool? imagesLoaded,
    bool? volumesLoaded,
    bool? networksLoaded,
    Object? imagesError = keep,
    Object? volumesError = keep,
    Object? networksError = keep,
    Set<String>? busy,
  }) => ResourcesState(
    images: images ?? this.images,
    volumes: volumes ?? this.volumes,
    networks: networks ?? this.networks,
    imagesLoaded: imagesLoaded ?? this.imagesLoaded,
    volumesLoaded: volumesLoaded ?? this.volumesLoaded,
    networksLoaded: networksLoaded ?? this.networksLoaded,
    imagesError: pick<DockerException>(imagesError, this.imagesError),
    volumesError: pick<DockerException>(volumesError, this.volumesError),
    networksError: pick<DockerException>(networksError, this.networksError),
    busy: busy ?? this.busy,
  );
}

/// Images, volumes and networks. Lists load when a page opens and after every
/// change; pages may also poll [refreshImages] and friends.
class ResourcesCubit extends Cubit<ResourcesState> {
  ResourcesCubit(this.monitor, {this.cli})
    : _endpoint = monitor.endpoint,
      super(const ResourcesState()) {
    _monitorSub = monitor.stream.listen((_) => _onMonitor());
  }

  final MonitorCubit monitor;

  /// Overridable for tests.
  final CliRunner? cli;
  StreamSubscription<Object?>? _monitorSub;
  DockerEndpoint? _endpoint;
  bool _warmed = false;

  List<DockerImage> get images => state.images;
  List<DockerVolume> get volumes => state.volumes;
  List<DockerNetwork> get networks => state.networks;
  bool get imagesLoaded => state.imagesLoaded;
  bool get volumesLoaded => state.volumesLoaded;
  bool get networksLoaded => state.networksLoaded;
  DockerException? get imagesError => state.imagesError;
  DockerException? get volumesError => state.volumesError;
  DockerException? get networksError => state.networksError;

  bool isBusy(String key) => state.busy.contains(key);

  void _emit(ResourcesState s) {
    if (!isClosed) emit(s);
  }

  void _onMonitor() {
    // Load once as soon as the host answers, so sidebar counts are ready
    // before any of these pages is opened.
    if (!_warmed && monitor.hasData && !isClosed) {
      _warmed = true;
      refreshImages();
      refreshVolumes();
      refreshNetworks();
    }
    // A different host means every list here is stale.
    if (monitor.endpoint != _endpoint) {
      _warmed = false;
      _endpoint = monitor.endpoint;
      _emit(const ResourcesState());
    }
  }

  DockerApi get _api =>
      monitor.api ??
      (throw const DockerException(
        DockerErrorKind.unreachable,
        'Not connected to Docker.',
      ));

  // ---- usage, derived from the container list --------------------------------

  Set<String> get usedImageIds => {
    for (final c in monitor.containers)
      if (c.imageId.isNotEmpty) c.imageId,
  };

  int containersUsingImage(DockerImage i) =>
      monitor.containers.where((c) => c.imageId == i.id).length;

  int containersUsingNetwork(DockerNetwork n) =>
      monitor.containers.where((c) => c.networks.contains(n.name)).length;

  // ---- loading ------------------------------------------------------------

  Future<void> refreshImages() async {
    try {
      final v = await _api.listImages();
      _emit(state.copyWith(images: v, imagesError: null, imagesLoaded: true));
    } on DockerException catch (e) {
      _emit(state.copyWith(imagesError: e, imagesLoaded: true));
    }
  }

  Future<void> refreshVolumes() async {
    try {
      final v = await _api.listVolumes();
      _emit(
        state.copyWith(volumes: v, volumesError: null, volumesLoaded: true),
      );
    } on DockerException catch (e) {
      _emit(state.copyWith(volumesError: e, volumesLoaded: true));
    }
  }

  Future<void> refreshNetworks() async {
    try {
      final v = await _api.listNetworks();
      _emit(
        state.copyWith(networks: v, networksError: null, networksLoaded: true),
      );
    } on DockerException catch (e) {
      _emit(state.copyWith(networksError: e, networksLoaded: true));
    }
  }

  // ---- changes. Each throws DockerException on refusal. ----------------------

  Future<T> _mutate<T>(
    String key,
    Future<T> Function() run,
    Future<void> Function() reload,
  ) async {
    if (state.busy.contains(key)) throw StateError('already working on $key');
    _emit(state.copyWith(busy: {...state.busy, key}));
    try {
      return await run();
    } finally {
      _emit(state.copyWith(busy: {...state.busy}..remove(key)));
      if (!isClosed) await reload();
    }
  }

  Future<void> removeImage(DockerImage i, {bool force = false}) => _mutate(
    'image:${i.id}',
    () => _api.removeImage(i.id, force: force),
    refreshImages,
  );

  Future<PruneResult> pruneImages() =>
      _mutate('image:*', () => _api.pruneImages(), refreshImages);

  /// Pull progress as it arrives; refreshes the image list when it ends.
  Stream<PullUpdate> pullImage(String reference) async* {
    try {
      yield* _api.pullImage(reference);
    } finally {
      if (!isClosed) unawaited(refreshImages());
    }
  }

  Future<void> removeVolume(DockerVolume v) => _mutate(
    'volume:${v.name}',
    () => _api.removeVolume(v.name),
    refreshVolumes,
  );

  Future<PruneResult> pruneVolumes() =>
      _mutate('volume:*', () => _api.pruneVolumes(), refreshVolumes);

  Future<void> createVolume(String name) =>
      _mutate('volume:+', () => _api.createVolume(name), refreshVolumes);

  Future<void> removeNetwork(DockerNetwork n) => _mutate(
    'network:${n.id}',
    () => _api.removeNetwork(n.id),
    refreshNetworks,
  );

  Future<PruneResult> pruneNetworks() =>
      _mutate('network:*', () => _api.pruneNetworks(), refreshNetworks);

  Future<void> createNetwork(String name) =>
      _mutate('network:+', () => _api.createNetwork(name), refreshNetworks);

  /// Building needs the docker CLI and a folder on this machine.
  bool get buildAvailable => buildCliSupported(monitor.endpoint);

  /// `docker build -t TAG DIR`, streamed. Refreshes the image list when done.
  Stream<String> buildImage(String directory, String tag) async* {
    final runner = cli ?? createCliRunner(monitor.endpoint);
    try {
      yield* runner.run(['build', '--progress', 'plain', '-t', tag, directory]);
    } finally {
      if (!isClosed) unawaited(refreshImages());
    }
  }

  Future<List<HubResult>> searchHub(String term) => _api.searchImages(term);

  @override
  Future<void> close() {
    _monitorSub?.cancel();
    return super.close();
  }
}
