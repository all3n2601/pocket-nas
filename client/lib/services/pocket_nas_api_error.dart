import 'dart:io';

import 'package:dio/dio.dart';

class PocketNasApiException implements Exception {
  PocketNasApiException(this.message, {this.statusCode, this.retryAfterSeconds});

  factory PocketNasApiException.fromDio(dynamic error) {
    final response = error?.response;
    final status = response?.statusCode as int?;
    String message = 'Request failed';
    final data = response?.data;
    if (data is Map && data['error'] != null) {
      message = data['error'].toString();
    } else if (error is DioException && response == null) {
      message = describeConnectionFailure(error) ?? error.message ?? message;
    } else if (error?.message != null) {
      message = error.message.toString();
    }
    final retry = data is Map ? data['retry_after_seconds'] : null;
    return PocketNasApiException(message, statusCode: status, retryAfterSeconds: retry is int ? retry : null);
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


/// Error numbers for "connection refused" (macOS, Windows, Linux/Android).
const _refused = {61, 10061, 111};

/// "No route to host" / "network unreachable" / "timed out" at the socket level.
const _unreachable = {65, 51, 60, 10065, 10051, 10060, 113, 101, 110};

/// Plain-language reason a request never got an answer, or null when the
/// failure is not a connection problem.
String? describeConnectionFailure(DioException e) {
  final target = e.requestOptions.uri.hasAuthority ? e.requestOptions.uri.authority : e.requestOptions.uri.toString();
  final host = e.requestOptions.uri.host;
  switch (e.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
      return "Couldn't reach $target (timed out). Check that the PC is on and on the same network, "
          'that the address is right, and that Windows Firewall allows Pocket NAS.';
    case DioExceptionType.badCertificate:
      return "The certificate for $target isn't trusted. Use http:// on your home network, or install a valid certificate.";
    case DioExceptionType.connectionError:
      final inner = e.error;
      final code = inner is SocketException ? inner.osError?.errorCode : null;
      final text = inner is SocketException ? inner.message.toLowerCase() : '';
      if (text.contains('failed host lookup')) {
        return "Can't find $host. Check the spelling, or use the PC's IP address instead.";
      }
      if (code != null && _refused.contains(code)) {
        return '$target refused the connection. Make sure Pocket NAS is running on that PC and the port is right.';
      }
      if (code != null && _unreachable.contains(code)) {
        return "Couldn't reach $target. Check that both devices are on the same network, that Windows Firewall "
            'allows Pocket NAS, and (on a Mac) that Pocket NAS is allowed under System Settings > Privacy & Security > Local Network.';
      }
      return "Couldn't connect to $target. Check the address and that Pocket NAS is running.";
    default:
      return null;
  }
}
