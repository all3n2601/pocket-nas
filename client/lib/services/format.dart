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

/// Splits server snippet text on the U+0002 / U+0003 match markers.
List<({String text, bool match})> highlightParts(String snippet) {
  final parts = <({String text, bool match})>[];
  var rest = snippet;
  while (rest.isNotEmpty) {
    final open = rest.indexOf('\u0002');
    if (open < 0) {
      parts.add((text: rest, match: false));
      break;
    }
    if (open > 0) parts.add((text: rest.substring(0, open), match: false));
    rest = rest.substring(open + 1);
    final close = rest.indexOf('\u0003');
    final text = close < 0 ? rest : rest.substring(0, close);
    if (text.isNotEmpty) parts.add((text: text, match: true));
    rest = close < 0 ? '' : rest.substring(close + 1);
  }
  return parts;
}

/// The `after` date (YYYY-MM-DD, UTC) for a "modified within" filter; null for 'any'.
String? dateFilterToAfter(String filter, [DateTime? now]) {
  final at = (now ?? DateTime.now()).toUtc();
  var day = DateTime.utc(at.year, at.month, at.day);
  switch (filter) {
    case 'today':
      break;
    case 'week':
      day = day.subtract(const Duration(days: 7));
    case 'month':
      day = DateTime.utc(day.year, day.month - 1, day.day);
    case 'year':
      day = DateTime.utc(day.year - 1, day.month, day.day);
    default:
      return null;
  }
  String two(int n) => n.toString().padLeft(2, '0');
  return '${day.year}-${two(day.month)}-${two(day.day)}';
}

/// 1234 -> "1,234".
String groupDigits(int n) {
  final digits = n.toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}
