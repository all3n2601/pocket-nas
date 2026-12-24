import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/share_links_screen.dart';

import 'support/fakes.dart';

Map<String, Object?> linkJson({
  String token = 'tok1',
  String shareName = 'Media',
  String path = 'Docs/a.txt',
  String mode = 'download',
  bool hasPassword = true,
  String? expiresAt,
  int downloads = 2,
}) =>
    {
      'token': token,
      'share_id': 1,
      'share_name': shareName,
      'path': path,
      'mode': mode,
      'has_password': hasPassword,
      'expires_at': expiresAt,
      'downloads': downloads,
      'created_at': '2026-03-06T10:00:00Z',
    };

Future<void> pumpShareLinks(
  WidgetTester tester,
  Harness h, {
  Future<void> Function(String text)? copyText,
}) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester
      .pumpWidget(app(ShareLinksScreen(api: h.api, copyText: copyText)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists links and copies the public URL', (tester) async {
    final copied = <String>[];
    final h = Harness({
      'GET /api/v1/share-links': json({
        'links': [
          linkJson(),
          linkJson(
              token: 'tok2',
              path: '',
              mode: 'upload',
              hasPassword: false,
              downloads: 0,
              shareName: 'Drop'),
        ],
      }),
    });
    await pumpShareLinks(tester, h, copyText: (text) async => copied.add(text));
    expect(find.text('Media/Docs/a.txt'), findsOneWidget);
    expect(find.text('Drop/(root)'), findsOneWidget);
    expect(find.textContaining('download · password · 2 downloads'),
        findsOneWidget);
    expect(find.textContaining('upload · 0 downloads'), findsOneWidget);
    await tester.tap(find.text('Copy').first);
    await tester.pumpAndSettle();
    expect(
        copied, ['http://pocket-nas.test/api/v1/public/links/tok1/download']);
    expect(find.text('Copied link.'), findsOneWidget);
  });

  testWidgets('revoking asks first, deletes the link and removes the row',
      (tester) async {
    final h = Harness({
      'GET /api/v1/share-links': json({
        'links': [linkJson()]
      }),
      'DELETE /api/v1/share-links/tok1': json({'ok': true}),
    });
    await pumpShareLinks(tester, h);
    await tester.tap(find.byTooltip('Revoke link for Media/Docs/a.txt'));
    await tester.pumpAndSettle();
    expect(find.text('Revoke the link for “Docs/a.txt”?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Revoke'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('DELETE /api/v1/share-links/tok1'));
    expect(find.text('Media/Docs/a.txt'), findsNothing);
    expect(find.text('Revoked link.'), findsOneWidget);
    expect(find.textContaining('No share links yet'), findsOneWidget);
  });

  testWidgets('an empty list explains how to create one', (tester) async {
    final h = Harness({
      'GET /api/v1/share-links': json({'links': <Object>[]}),
    });
    await pumpShareLinks(tester, h);
    expect(find.textContaining('No share links yet'), findsOneWidget);
  });
}
