import 'package:connectivity_plus/connectivity_plus.dart';

enum UploadNetworkDecision {
  allowed,
  blockedMobile,
  blockedUnknown,
}

Future<UploadNetworkDecision> evaluateUploadNetwork({
  required bool wifiOnly,
  Connectivity? connectivity,
}) async {
  if (!wifiOnly) {
    return UploadNetworkDecision.allowed;
  }
  final checker = connectivity ?? Connectivity();
  final results = await checker.checkConnectivity();
  if (results.isEmpty) {
    return UploadNetworkDecision.blockedUnknown;
  }
  for (final result in results) {
    if (result == ConnectivityResult.wifi ||
        result == ConnectivityResult.ethernet) {
      return UploadNetworkDecision.allowed;
    }
    if (result == ConnectivityResult.mobile) {
      return UploadNetworkDecision.blockedMobile;
    }
  }
  final onlyOther = results.every(
    (r) =>
        r != ConnectivityResult.wifi &&
        r != ConnectivityResult.ethernet &&
        r != ConnectivityResult.mobile,
  );
  if (onlyOther) {
    return UploadNetworkDecision.blockedUnknown;
  }
  return UploadNetworkDecision.blockedUnknown;
}