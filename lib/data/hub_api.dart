import '../models/hub_detail.dart';
import '../models/resources.dart';
import 'hub_api_stub.dart' if (dart.library.io) 'hub_api_io.dart' as impl;

/// Docker Hub's public web API (`hub.docker.com/v2`). It is separate from the
/// Docker Engine API: it lists what is published in a user's or
/// organisation's namespace, without needing the local daemon.
abstract class HubApi {
  /// Public repositories in [namespace], most recently updated first.
  ///
  /// With [auth] for the same Docker Hub account, private repositories are
  /// included. [auth] is sent only to Docker Hub.
  Future<HubRepoPage> repositories(
    String namespace, {
    RegistryAuth? auth,
    int page = 1,
    int pageSize = 25,
  });

  /// Searches every public repository on Docker Hub: best match first, or
  /// most pulled first with [byPulls] (used for browsing a topic).
  Future<HubRepoPage> search(
    String query, {
    int page = 1,
    int pageSize = 25,
    bool byPulls = false,
  });

  /// The repository's own page: description, categories, dates.
  Future<HubRepoDetail> detail(String namespace, String name);

  /// Tags of a repository, most recently updated first.
  Future<HubTagPage> tags(
    String namespace,
    String name, {
    int page = 1,
    int pageSize = 20,
  });

  void close();
}

HubApi createHubApi() => impl.createHubApi();
