/// Marks "leave this field as it is" in a `copyWith`, so a nullable field can
/// also be set back to null: `copyWith(error: null)` clears it, while leaving
/// the argument out keeps it.
const keep = Object();

/// The value for a `copyWith` field: [given] unless it is [keep].
T? pick<T>(Object? given, T? current) =>
    identical(given, keep) ? current : given as T?;
