import 'web_login_stub.dart' if (dart.library.io) 'web_login_io.dart' as impl;

/// What a browser sign-in reports while it runs.
sealed class WebLoginEvent {
  const WebLoginEvent();
}

/// The one-time code to confirm in the browser, and the page that takes it.
class WebLoginCode extends WebLoginEvent {
  const WebLoginCode({required this.code, required this.url});
  final String code;
  final String url;
}

/// The sign-in ended. [ok] is false when it was refused, timed out or the
/// docker tool failed; [message] then says why.
class WebLoginDone extends WebLoginEvent {
  const WebLoginDone({required this.ok, this.message});
  final bool ok;
  final String? message;
}

/// Signs in to Docker Hub through the browser by running Docker's own
/// `docker login` (its device-code flow), so the app never sees a password
/// and borrows no one's OAuth client. The login lands where Docker keeps it,
/// and the app then reads it like any other login on this computer.
abstract class WebLogin {
  /// Whether this platform can run it at all.
  bool get supported;

  /// Starts a sign-in. Cancelling the subscription abandons it. The stream
  /// ends after a [WebLoginDone].
  Stream<WebLoginEvent> start();
}

WebLogin createWebLogin() => impl.createWebLogin();
