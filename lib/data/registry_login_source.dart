import '../models/resources.dart';
import 'registry_login_source_stub.dart'
    if (dart.library.io) 'registry_login_source_io.dart'
    as impl;

/// The Docker Hub login this computer already holds, put there by
/// `docker login`, Docker Desktop or a browser sign-in. Reading it lets the
/// app connect to the same account without asking for a password again.
abstract class RegistryLoginSource {
  /// The Docker Hub login, or null when this computer has none the app can
  /// use. Never throws: a missing or unreadable config means no login.
  Future<RegistryAuth?> read();
}

RegistryLoginSource createRegistryLoginSource() =>
    impl.createRegistryLoginSource();
