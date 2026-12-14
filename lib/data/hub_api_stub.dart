import 'docker_exception.dart';
import 'hub_api.dart';
import '../models/hub_detail.dart';
import '../models/resources.dart';

HubApi createHubApi() => _Unsupported();

class _Unsupported implements HubApi {
  @override
  Future<HubRepoPage> repositories(
    String namespace, {
    RegistryAuth? auth,
    int page = 1,
    int pageSize = 25,
  }) => Future.error(
    const DockerException(
      DockerErrorKind.unsupported,
      'Docker Hub cannot be reached from a browser build.',
    ),
  );

  @override
  Future<HubRepoPage> search(
    String query, {
    int page = 1,
    int pageSize = 25,
    bool byPulls = false,
  }) => repositories(query);

  @override
  Future<HubRepoDetail> detail(String namespace, String name) =>
      repositories(namespace).then((_) => throw StateError('unreachable'));

  @override
  Future<HubTagPage> tags(
    String namespace,
    String name, {
    int page = 1,
    int pageSize = 20,
  }) => repositories(namespace).then((_) => throw StateError('unreachable'));

  @override
  void close() {}
}
