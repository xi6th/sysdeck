import '../models/endpoint.dart';
import 'docker_exception.dart';
import 'docker_transport.dart';

DockerTransport createTransport(DockerEndpoint endpoint) =>
    throw const DockerException(
      DockerErrorKind.unsupported,
      'Browsers cannot talk to the Docker API directly.',
      hint: 'Run the app on desktop or mobile instead.',
    );
