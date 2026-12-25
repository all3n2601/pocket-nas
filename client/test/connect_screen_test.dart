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

/// A connect payload with the remote-access fields; pass [includeRemote]
/// false to fake an older server that knows nothing about them.
Map<String, Object?> remoteConnectJson({
  bool includeRemote = true,
  bool tailscaleInstalled = true,
  String? tailscaleIp = '100.64.0.2',
  String? tailscaleUrl = 'http://100.64.0.2:8787',
  bool cloudflaredInstalled = false,
  String? publicUrl,
  bool trustProxy = false,
  List<String> warnings = const [],
  bool includePublicRow = false,
}) {
  final base = connectJson();
  base['tailscale'] = {
    'installed': tailscaleInstalled,
    'ip': tailscaleIp,
    'url': tailscaleUrl,
  };
  if (includePublicRow) {
    (base['urls'] as List<Object?>).add({
      'label': 'Public (HTTPS)',
      'kind': 'public',
      'url': 'https://nas.example.com',
    });
  }
  if (includeRemote) {
    base['public_url'] = publicUrl;
    base['trust_proxy'] = trustProxy;
    base['cloudflared'] = {'installed': cloudflaredInstalled};
    base['remote_warnings'] = warnings;
  }
  return base;
}

Future<void> pumpConnect(
  WidgetTester tester,
  Harness h, {
  Future<void> Function(String text)? copyText,
  double height = 800,
  bool advanced = false,
}) async {
  phoneSize(tester, height: height);
  reduceMotion(tester);
  await tester.pumpWidget(app(ConnectScreen(api: h.api, copyText: copyText)));
  await tester.pumpAndSettle();
  if (advanced) await expandSection(tester, 'Advanced');
}

Future<void> expandSection(WidgetTester tester, String title) async {
  await tester.ensureVisible(find.text(title));
  await tester.tap(find.text(title));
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

  testWidgets('remote group: Tailscale ready shows address, copy and steps',
      (tester) async {
    final copied = <String>[];
    final h = Harness({
      'GET /api/v1/system/connect': json(remoteConnectJson()),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h,
        copyText: (t) async => copied.add(t), height: 2400, advanced: true);
    expect(find.text('Reach it from anywhere'), findsOneWidget);
    expect(find.text('Tailscale'), findsOneWidget);
    expect(find.text('Recommended'), findsOneWidget);
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('Cloudflare Tunnel'), findsOneWidget);
    expect(find.text('Own reverse proxy / HTTPS'), findsOneWidget);
    expect(find.text('Other VPNs'), findsOneWidget);

    await expandSection(tester, 'Tailscale');
    expect(find.textContaining('100.64.0.2'), findsWidgets);
    expect(find.textContaining('Install Tailscale on this computer'),
        findsOneWidget);
    expect(find.textContaining('same account'), findsOneWidget);
    expect(find.textContaining('Enter the address'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('Copy Tailscale address'));
    await tester.tap(find.byTooltip('Copy Tailscale address'));
    await tester.pumpAndSettle();
    expect(copied, ['http://100.64.0.2:8787']);
  });

  testWidgets('remote group: Tailscale installed but not signed in',
      (tester) async {
    final h = Harness({
      'GET /api/v1/system/connect': json(remoteConnectJson(
        tailscaleInstalled: true,
        tailscaleIp: null,
        tailscaleUrl: null,
      )),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h, height: 2400, advanced: true);
    expect(find.text('Installed, not connected'), findsOneWidget);
    expect(find.text('Ready'), findsNothing);
  });

  testWidgets('remote group: Tailscale not installed', (tester) async {
    final h = Harness({
      'GET /api/v1/system/connect': json(remoteConnectJson(
        tailscaleInstalled: false,
        tailscaleIp: null,
        tailscaleUrl: null,
      )),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h, height: 2400, advanced: true);
    expect(find.text('Not installed'), findsWidgets);
    await expandSection(tester, 'Tailscale');
    expect(find.byTooltip('Copy Tailscale address'), findsNothing);
  });

  testWidgets(
      'remote group: Cloudflare public URL, command copy and trust-proxy note',
      (tester) async {
    final copied = <String>[];
    final h = Harness({
      'GET /api/v1/system/connect': json(remoteConnectJson(
        cloudflaredInstalled: true,
        publicUrl: 'https://nas.example.com',
        includePublicRow: true,
      )),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h,
        copyText: (t) async => copied.add(t), height: 2400, advanced: true);
    // The public kind arrives in the existing address list too.
    expect(find.text('Public (HTTPS)'), findsOneWidget);
    expect(find.text('Public URL set'), findsOneWidget);

    await expandSection(tester, 'Cloudflare Tunnel');
    expect(find.textContaining('https://nas.example.com'), findsWidgets);
    expect(find.text('cloudflared tunnel --url http://127.0.0.1:8787'),
        findsOneWidget);
    expect(find.textContaining('exposes'), findsWidgets);
    expect(find.textContaining('internet'), findsWidgets);
    expect(find.textContaining('POCKET_NAS_TRUST_PROXY=1'), findsWidgets);

    await tester.ensureVisible(find.byTooltip('Copy public URL'));
    await tester.tap(find.byTooltip('Copy public URL'));
    await tester.pumpAndSettle();
    expect(copied.last, 'https://nas.example.com');

    await tester.ensureVisible(find.byTooltip('Copy cloudflared command'));
    await tester.tap(find.byTooltip('Copy cloudflared command'));
    await tester.pumpAndSettle();
    expect(copied.last, 'cloudflared tunnel --url http://127.0.0.1:8787');
  });

  testWidgets('remote group: Cloudflare installed without a public URL',
      (tester) async {
    final h = Harness({
      'GET /api/v1/system/connect': json(remoteConnectJson(
        cloudflaredInstalled: true,
        publicUrl: null,
      )),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h, height: 2400, advanced: true);
    expect(find.text('Installed'), findsOneWidget);
    expect(find.text('Public URL set'), findsNothing);
    await expandSection(tester, 'Cloudflare Tunnel');
    expect(find.byTooltip('Copy public URL'), findsNothing);
    expect(find.text('cloudflared tunnel --url http://127.0.0.1:8787'),
        findsOneWidget);
  });

  testWidgets('remote group: Cloudflare not installed', (tester) async {
    final h = Harness({
      'GET /api/v1/system/connect': json(remoteConnectJson(
        tailscaleInstalled: false,
        tailscaleIp: null,
        tailscaleUrl: null,
        cloudflaredInstalled: false,
      )),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h, height: 2400, advanced: true);
    // Both Tailscale and Cloudflare report "Not installed".
    expect(find.text('Not installed'), findsNWidgets(2));
    await expandSection(tester, 'Cloudflare Tunnel');
    expect(find.byTooltip('Copy public URL'), findsNothing);
  });

  testWidgets('remote group: reverse proxy and other VPN guidance with copies',
      (tester) async {
    final copied = <String>[];
    final h = Harness({
      'GET /api/v1/system/connect': json(remoteConnectJson()),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h,
        copyText: (t) async => copied.add(t), height: 2800, advanced: true);

    await expandSection(tester, 'Own reverse proxy / HTTPS');
    expect(find.text('nas.example.com { reverse_proxy 127.0.0.1:8787 }'),
        findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Copy Caddy example'));
    await tester.tap(find.byTooltip('Copy Caddy example'));
    await tester.pumpAndSettle();
    expect(copied.last, 'nas.example.com { reverse_proxy 127.0.0.1:8787 }');

    await expandSection(tester, 'Other VPNs');
    expect(find.textContaining('WireGuard'), findsWidgets);
    expect(find.textContaining('ZeroTier'), findsWidgets);
    expect(find.textContaining('port 8787'), findsWidgets);
  });

  testWidgets('remote group: warnings are shown in a warning card',
      (tester) async {
    final h = Harness({
      'GET /api/v1/system/connect': json(remoteConnectJson(warnings: [
        'The login page is reachable from the internet.',
        'Set POCKET_NAS_TRUST_PROXY=1 behind a proxy.',
      ])),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h, height: 2400, advanced: true);
    expect(find.text('Remote access warnings'), findsOneWidget);
    expect(find.text('The login page is reachable from the internet.'),
        findsOneWidget);
    expect(find.text('Set POCKET_NAS_TRUST_PROXY=1 behind a proxy.'),
        findsOneWidget);
  });

  testWidgets('remote group: older server without the new fields still parses',
      (tester) async {
    final h = Harness({
      'GET /api/v1/system/connect':
          json(remoteConnectJson(includeRemote: false)),
      'GET /api/v1/system/info': json(systemJson()),
    });
    await pumpConnect(tester, h, height: 2400, advanced: true);
    expect(find.text('Reach it from anywhere'), findsOneWidget);
    // Tailscale data was already in the old payload; cloudflared defaults off.
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('Remote access warnings'), findsNothing);
    await expandSection(tester, 'Cloudflare Tunnel');
    expect(find.text('cloudflared tunnel --url http://127.0.0.1:8787'),
        findsOneWidget);
    expect(find.byTooltip('Copy public URL'), findsNothing);
  });

  testWidgets('a prominent button opens the wizard; manual tiles sit under Advanced',
      (tester) async {
    final h = Harness({
      'GET /api/v1/system/connect': json(remoteConnectJson()),
      'GET /api/v1/system/info': json(systemJson()),
      'GET /api/v1/system/tunnel': json({
        'state': 'off',
        'url': null,
        'error': null,
        'cloudflared_installed': false,
      }),
    });
    await pumpConnect(tester, h, height: 2400);
    expect(find.text('Connect from anywhere'), findsOneWidget);
    // Collapsed by default.
    expect(find.text('Advanced'), findsOneWidget);
    expect(find.text('Cloudflare Tunnel'), findsNothing);

    await tester.tap(find.text('Connect from anywhere'));
    await tester.pumpAndSettle();
    expect(find.text('How do you want to connect?'), findsOneWidget);
    expect(find.text('Private with Tailscale'), findsOneWidget);
  });
}
