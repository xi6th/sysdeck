import 'dart:io';

/// Last resort on Linux when the plugin cannot open a link.
Future<bool> openWithSystem(Uri url) async {
  if (!Platform.isLinux) return false;
  try {
    final r = await Process.run('xdg-open', [url.toString()]);
    return r.exitCode == 0;
  } on ProcessException {
    return false;
  }
}
