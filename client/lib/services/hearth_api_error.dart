class HearthApiException implements Exception {
  HearthApiException(this.message, {this.statusCode, this.retryAfterSeconds});

  factory HearthApiException.fromDio(dynamic error) {
    final response = error?.response;
    final status = response?.statusCode as int?;
    String message = 'Request failed';
    final data = response?.data;
    if (data is Map && data['error'] != null) {
      message = data['error'].toString();
    } else if (error?.message != null) {
      message = error.message.toString();
    }
    final retry = data is Map ? data['retry_after_seconds'] : null;
    return HearthApiException(message, statusCode: status, retryAfterSeconds: retry is int ? retry : null);
  }

  final String message;
  final int? statusCode;

  /// Seconds to wait before trying again (sent with a 429).
  final int? retryAfterSeconds;

  @override
  String toString() => message;
}

/// "Too many attempts. Try again in 10 minutes." Same wording as the web app.
String lockoutMessage(int seconds) {
  final minutes = (seconds / 60).ceil();
  final wait = minutes <= 1 ? 'a minute' : '$minutes minutes';
  return 'Too many attempts. Try again in $wait.';
}
