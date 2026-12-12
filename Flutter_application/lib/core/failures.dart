/// Typed failures for API/network code. Screens map these to friendly
/// messages; raw backend detail strings are kept in [HttpFailure.code]
/// for reason-code handling, never shown verbatim as the only message.
sealed class Failure implements Exception {
  const Failure(this.message);
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

class NetworkFailure extends Failure {
  const NetworkFailure([super.message = 'Network error']);
}

class TimeoutFailure extends Failure {
  const TimeoutFailure([super.message = 'Request timed out']);
}

/// HTTP error with a backend reason code where available
/// (e.g. DEVICE_OFFLINE, FACE_LOCKED_OUT, FACE_ENGINE_UNAVAILABLE).
class HttpFailure extends Failure {
  const HttpFailure(this.statusCode, this.code, [String? message])
      : super(message ?? code);
  final int statusCode;
  final String code;
}

class ParseFailure extends Failure {
  const ParseFailure([super.message = 'Unexpected server response']);
}
