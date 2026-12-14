import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'open_url_stub.dart' if (dart.library.io) 'open_url_io.dart';

/// Opens a link in the system browser. Replaced in tests.
Future<bool> Function(Uri url) urlOpener = (url) async {
  try {
    if (await launchUrl(url, mode: LaunchMode.externalApplication)) {
      return true;
    }
  } on Object {
    // Plugin missing or failed: try the system opener below.
  }
  return openWithSystem(url);
};

const hubHome = 'https://hub.docker.com/';

/// Docker's curated, hardened base images. Browsed on the website: the
/// catalog is not part of Hub's public API.
const hubHardenedCatalog = '${hubHome}hardened-images/catalog';

/// Where a signed-in Hub user creates an access token.
const hubTokenPage = 'https://app.docker.com/settings/personal-access-tokens';

/// Opens [url] in the browser; if that is impossible, says so and shows the
/// address so it can be copied.
Future<void> openInBrowser(BuildContext context, String url) async {
  final messenger = ScaffoldMessenger.of(context);
  var ok = false;
  try {
    ok = await urlOpener(Uri.parse(url));
  } on Object {
    ok = false;
  }
  if (!ok) {
    messenger.showSnackBar(
      SnackBar(content: Text('Could not open a browser. Go to $url')),
    );
  }
}
