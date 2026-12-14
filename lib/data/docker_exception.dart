enum DockerErrorKind {
  /// Socket missing / connection refused / DNS failure.
  unreachable,

  /// Socket exists but the user may not read it.
  permissionDenied,
  timeout,
  notFound,
  server,
  unsupported,
}

class DockerException implements Exception {
  const DockerException(this.kind, this.message, {this.hint});

  final DockerErrorKind kind;
  final String message;

  /// A concrete next step for the user.
  final String? hint;

  @override
  String toString() => 'DockerException(${kind.name}): $message';
}
