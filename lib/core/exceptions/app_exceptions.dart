/// Base class for all application-level exceptions, providing a consistent
/// error contract across the codebase.
abstract class AppException implements Exception {
  /// Human-readable error message.
  final String message;

  /// Optional machine-readable error code.
  final String? code;

  /// The underlying exception that caused this one, if any.
  final Object? cause;

  AppException(this.message, {this.code, this.cause});

  @override
  String toString() => '$runtimeType: $message';
}

/// Thrown when a network-level failure occurs (e.g. no connectivity).
class NetworkException extends AppException {
  NetworkException(String message, {String? code, Object? cause})
      : super(message, code: code, cause: cause);
}

/// Thrown when the remote server returns an error or is unreachable.
class ServerException extends AppException {
  ServerException(String message, {String? code, Object? cause})
      : super(message, code: code, cause: cause);
}

/// Thrown when an authentication or authorisation failure occurs.
class AuthException extends AppException {
  AuthException(String message, {String? code, Object? cause})
      : super(message, code: code, cause: cause);
}

/// Thrown when user-supplied input fails validation.
class ValidationException extends AppException {
  ValidationException(String message, {String? code, Object? cause})
      : super(message, code: code, cause: cause);
}

/// Thrown when an error cannot be categorised into a more specific type.
class UnknownException extends AppException {
  UnknownException(String message, {String? code, Object? cause})
      : super(message, code: code, cause: cause);
}
