import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/connect_screen.dart';

import 'support/fakes.dart';

Map<String, Object?> connectJson() => {
      'primary_url': 'http://192.168.1.20:8787',
      'port': 8787,
      'hostname': 'MacBox',
      'mdns': 'macbox.local',
      'lan_ip': '192.168.1.20',
      'tailscale': {
        'installed': true,
        'ip': '100.64.0.2',
        'url': 'http://100.64.0.2:8787',
      },
      'webdav': {'enabled': true, 'url': 'http://192.168.1.20:8787/webdav/'},
      'shares': 2,
      'urls': [
        {
          'label': 'This computer',
          'kind': 'local',
          'url': 'http://127.0.0.1:8787'
        },
        {
          'label': 'Home Wi-Fi (LAN)',
          'kind': 'lan',
          'url': 'http://192.168.1.20:8787'
        },
        {
          'label': 'Hostname (mDNS)',
          'kind': 'mdns',
          'url': 'http://macbox.local:8787'
        },
        {
          'label': 'Tailscale (Anywhere)',
          'kind': 'tailscale',
          'url': 'http://100.64.0.2:8787'
        },
      ],
    };

Map<String, Object?> systemJson() => {
      'version': '1.2.3',
      'os': 'macos',
      'arch': 'aarch64',
      'data_dir': '/nas/data',
      'db_bytes': 4096,
      'shares': 2,
      'users': 1,
      'indexed_entries': 42,
      'trash_items': 0,
    };

Future<void> pumpConnect(
  WidgetTester tester,
  Harness h, {
  Future<void> Function(String text)? copyText,
}) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(ConnectScreen(api: h.api, copyText: copyText)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the primary address and every route to this server',
      (tester) async {
    final h = Harness({
      'GET /api/v1/system/connect': json(connectJson()),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h);
    expect(find.text('http://192.168.1.20:8787'), findsWidgets);
    expect(find.text('This computer'), findsOneWidget);
    expect(find.text('Home Wi-Fi (LAN)'), findsOneWidget);
    expect(find.text('Hostname (mDNS)'), findsOneWidget);
    expect(find.text('Tailscale (Anywhere)'), findsOneWidget);
    expect(find.text('http://macbox.local:8787'), findsOneWidget);
    expect(find.textContaining('MacBox'), findsOneWidget);
    expect(find.textContaining('macbox.local'), findsWidgets);
    expect(find.textContaining('Server 1.2.3'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('http://192.168.1.20:8787/webdav/'), findsOneWidget);
  });

  testWidgets('copy buttons copy the primary and per-route addresses',
      (tester) async {
    final copied = <String>[];
    final h = Harness({
      'GET /api/v1/system/connect': json(connectJson()),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h, copyText: (t) async => copied.add(t));
    await tester.tap(find.text('Copy URL'));
    await tester.pumpAndSettle();
    expect(copied, ['http://192.168.1.20:8787']);
    expect(find.text('Copied!'), findsOneWidget);
    expect(find.text('Copied address.'), findsOneWidget);

    // The second "Copy" belongs to the first listed route (this computer).
    await tester.tap(find.text('Copy').first);
    await tester.pumpAndSettle();
    expect(copied.last, 'http://127.0.0.1:8787');
  });

  testWidgets('a failed load shows the reason and Retry reloads',
      (tester) async {
    var calls = 0;
    final h = Harness({
      'GET /api/v1/system/connect': (_) {
        calls++;
        return calls == 1
            ? const FakeResponse(500, {'error': 'server is unwell'})
            : FakeResponse(200, connectJson());
      },
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h);
    expect(find.text('server is unwell'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('server is unwell'), findsNothing);
    expect(find.text('Home Wi-Fi (LAN)'), findsOneWidget);
  });

  testWidgets('refresh reloads the addresses', (tester) async {
    final h = Harness({
      'GET /api/v1/system/connect': json(connectJson()),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h);
    int count(String route) =>
        h.adapter.requests.where((r) => r == route).length;
    final before = count('GET /api/v1/system/connect');
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(count('GET /api/v1/system/connect'), before + 1);
  });
}
