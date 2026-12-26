import 'package:flutter/material.dart';

import '../../services/format.dart' show groupDigits;
import '../../theme/pocket_nas_theme.dart';
import '../home_screen.dart' show formatBytes;

export '../../services/format.dart' show groupDigits;

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec'
];

/// "Mar 5, 2026". Unparseable input is returned as is, empty input as an empty string.
String shortDate(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  return d == null ? iso : '${_months[d.month - 1]} ${d.day}, ${d.year}';
}

/// "1 file", "1,204 files".
String countOf(int n, String word) =>
    '${groupDigits(n)} $word${n == 1 ? '' : 's'}';

/// A byte count that counts up to its value (and re-counts when the value changes). Shows the
/// final value at once when the platform asks for reduced motion. The number and its unit can
/// have different styles, and the whole thing starts at the left.
class CountUpBytes extends StatelessWidget {
  const CountUpBytes(
      {super.key,
      required this.bytes,
      required this.style,
      required this.unitStyle,
      this.duration = const Duration(milliseconds: 900),
      this.prefix = ''});

  final int bytes;
  final TextStyle style;
  final TextStyle unitStyle;
  final Duration duration;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    final reduced = PocketNasMotion.reduced(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: bytes.toDouble()),
      duration: reduced ? Duration.zero : duration,
      curve: Curves.easeOutCubic,
      builder: (context, v, _) {
        final text = formatBytes(v.round());
        final space = text.indexOf(' ');
        return Text.rich(
          TextSpan(children: [
            if (prefix.isNotEmpty) TextSpan(text: prefix, style: style),
            TextSpan(text: text.substring(0, space), style: style),
            TextSpan(text: ' ${text.substring(space + 1)}', style: unitStyle),
          ]),
          maxLines: 1,
        );
      },
    );
  }
}
