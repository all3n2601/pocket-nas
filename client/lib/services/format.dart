/// "3 hours ago", "Just now", "2 days ago". Unparseable input is returned as is.
String timeAgo(String iso, [DateTime? now]) {
  final then = DateTime.tryParse(iso);
  if (then == null) return iso;
  final seconds = (now ?? DateTime.now()).difference(then).inSeconds;
  String unit(int n, String word) => '$n $word${n == 1 ? '' : 's'} ago';
  if (seconds < 60) return 'Just now';
  if (seconds < 3600) return unit(seconds ~/ 60, 'minute');
  if (seconds < 86400) return unit(seconds ~/ 3600, 'hour');
  return unit(seconds ~/ 86400, 'day');
}

/// Whole days until [expiresIso], rounded up, never below zero.
int daysLeft(String expiresIso, [DateTime? now]) {
  final end = DateTime.tryParse(expiresIso);
  if (end == null) return 0;
  final seconds = end.difference(now ?? DateTime.now()).inSeconds;
  if (seconds <= 0) return 0;
  return (seconds / 86400).ceil();
}
