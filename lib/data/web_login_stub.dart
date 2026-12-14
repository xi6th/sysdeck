import 'web_login.dart';

WebLogin createWebLogin() => _None();

class _None implements WebLogin {
  @override
  bool get supported => false;

  @override
  Stream<WebLoginEvent> start() => const Stream.empty();
}
