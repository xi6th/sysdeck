import '../models/security.dart';
import 'security_source_stub.dart'
    if (dart.library.io) 'security_source_io.dart'
    as impl;

/// Looks at how this computer is set up and who has been using it.
/// Read-only: it reports, it never changes a setting.
abstract class SecuritySource {
  factory SecuritySource() => impl.createSecuritySource();

  bool get supported;
  Future<SecurityReport> read();
}
