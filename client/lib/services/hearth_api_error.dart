class HearthApiException implements Exception {
  HearthApiException(this.message, {this.statusCode});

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
    return HearthApiException(message, statusCode: status);
  }

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}