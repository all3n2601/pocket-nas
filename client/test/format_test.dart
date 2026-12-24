import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/services/format.dart';

void main() {
  final now = DateTime.utc(2026, 5, 10, 12);
  String ago(Duration d) => now.subtract(d).toIso8601String();

  test('timeAgo words', () {
    expect(timeAgo(ago(const Duration(seconds: 20)), now), 'Just now');
    expect(timeAgo(ago(const Duration(minutes: 1)), now), '1 minute ago');
    expect(timeAgo(ago(const Duration(minutes: 5)), now), '5 minutes ago');
    expect(timeAgo(ago(const Duration(hours: 1)), now), '1 hour ago');
    expect(timeAgo(ago(const Duration(hours: 3)), now), '3 hours ago');
    expect(timeAgo(ago(const Duration(days: 1)), now), '1 day ago');
    expect(timeAgo(ago(const Duration(days: 2)), now), '2 days ago');
    expect(timeAgo('garbage', now), 'garbage');
    expect(timeAgo(now.add(const Duration(seconds: 5)).toIso8601String(), now), 'Just now');
  });

  test('daysLeft rounds up and never goes below zero', () {
    expect(daysLeft('2026-06-09T12:00:00Z', now), 30);
    expect(daysLeft('2026-05-10T13:00:00Z', now), 1);
    expect(daysLeft('2026-05-09T12:00:00Z', now), 0);
    expect(daysLeft('garbage', now), 0);
  });

  test('highlightParts splits on the match markers', () {
    expect(highlightParts('a \u0002b\u0003 c'), [(text: 'a ', match: false), (text: 'b', match: true), (text: ' c', match: false)]);
    expect(highlightParts('plain'), [(text: 'plain', match: false)]);
    expect(highlightParts(''), isEmpty);
    expect(highlightParts('x \u0002open'), [(text: 'x ', match: false), (text: 'open', match: true)]);
  });

  test('dateFilterToAfter gives a UTC date or null', () {
    final at = DateTime.utc(2026, 12, 16, 10);
    expect(dateFilterToAfter('any', at), isNull);
    expect(dateFilterToAfter('today', at), '2026-12-16');
    expect(dateFilterToAfter('week', at), '2026-12-09');
    expect(dateFilterToAfter('month', at), '2026-11-16');
    expect(dateFilterToAfter('year', at), '2025-12-16');
  });
}
