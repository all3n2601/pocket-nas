/// Seam for iOS [NSURLSession] background uploads.
///
/// Continuing backup after the app is suspended requires a background
/// `URLSession` with identifier `pocket-nas.backup`, `UIBackgroundModes` including
/// `fetch` or `processing`, and the matching background entitlement. That
/// native session is **not** wired in this build.
///
/// The in-app backup loop in [BackupRunner] performs real uploads while the
/// app is in the foreground. This class only records that a background handoff
/// is unavailable — it does not upload files.
class IosBackupBackgroundSession {
  bool _handoffUnavailableNoted = false;

  void recordBackgroundHandoffUnavailable() {
    _handoffUnavailableNoted = true;
  }

  bool get handoffUnavailableNoted => _handoffUnavailableNoted;
}