import '../models/resources.dart';
import 'registry_login_source.dart';

RegistryLoginSource createRegistryLoginSource() => _None();

class _None implements RegistryLoginSource {
  @override
  Future<RegistryAuth?> read() async => null;
}
