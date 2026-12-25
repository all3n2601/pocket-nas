import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/connect_wizard_screen.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'connect_screen_test.dart' show connectJson;
import 'support/fakes.dart';

/// A mutable fake server so a test can change what the next poll sees.
class FakeServer {
  bool tailscaleInstalled = false;
  String? tailscaleIp;
  bool cloudflaredInstalled = false;

  /// Null means "an older server": the tunnel endpoints answer 404.
  Map<String, Object?>? tunnel = {
    'state': 'off',
    'url': null,
    'error': null,
    'cloudflared_installed': false,
  };

  /// What the next POST .../tunnel/start does. Null applies [startResult].
  int startStatus = 200;
  Map<String, Object?> startResult = {
    'state': 'starting',
    'url': null,
    'error': null,
    'cloudflared_installed': true,
  };

  Map<String, Object?> connect() {
    final base = connectJson();
    base['tailscale'] = {
      'installed': tailscaleInstalled,
      'ip': tailscaleIp,
      'url': tailscaleIp == null ? null : 'http://$tailscaleIp:8787',
    };
    base['cloudflared'] = {'installed': cloudflaredInstalled};
    return base;
  }

  Harness harness() => Harness({
        'GET /api/v1/system/connect': (_) => FakeResponse(200, connect()),
        'GET /api/v1/system/tunnel': (_) => tunnel == null
            ? const FakeResponse(404, {'error': 'not found'})
            : FakeResponse(200, tunnel),
        'POST /api/v1/system/tunnel/start': (_) {
          if (startStatus != 200) {
            return FakeResponse(startStatus, {
              'error': startStatus == 403 ? 'forbidden' : 'boom',
            });
          }
          tunnel = startResult;
          return FakeResponse(200, tunnel);
        },
        'POST /api/v1/system/tunnel/stop': (_) {
          tunnel = {
            'state': 'off',
            'url': null,
            'error': null,
            'cloudflared_installed': true,
          };
          return FakeResponse(200, tunnel);
        },
      });
}

int count(Harness h, String route) =>
    h.adapter.requests.where((r) => r == route).length;

Future<void> pumpWizard(
  WidgetTester tester,
  Harness h, {
  List<String>? copied,
  bool reduced = true,
}) async {
  phoneSize(tester, height: 1600);
  if (reduced) reduceMotion(tester);
  await tester.pumpWidget(app(ConnectWizardScreen(
    api: h.api,
    copyText: copied == null ? null : (t) async => copied.add(t),
  )));
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key('option-$key')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Continue'));
  await tester.pumpAndSettle();
}

/// Lets one 2-second poll fire and finish.
Future<void> poll(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();
}

Finder stepMark(int i, bool done) =>
    find.byKey(Key('step-$i-${done ? 'done' : 'pending'}'));

void main() {
  group('step 1: option cards', () {
    testWidgets('shows three cards, a Recommended badge and no selection',
        (tester) async {
      final h = FakeServer().harness();
      await pumpWizard(tester, h);
      expect(find.text('Private with Tailscale'), findsOneWidget);
      expect(find.text('One-click public link'), findsOneWidget);
      expect(find.text('Just on my Wi-Fi'), findsOneWidget);
      expect(find.text('Recommended'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
      final next = tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'));
      expect(next.onPressed, isNull);
    });

    testWidgets('selecting a card marks only it and enables Continue',
        (tester) async {
      final h = FakeServer().harness();
      await pumpWizard(tester, h);
      await tester.tap(find.byKey(const Key('option-tunnel')));
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: find.byKey(const Key('option-tunnel')),
              matching: find.byIcon(Icons.check_circle_rounded)),
          findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

      await tester.tap(find.byKey(const Key('option-wifi')));
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: find.byKey(const Key('option-wifi')),
              matching: find.byIcon(Icons.check_circle_rounded)),
          findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      final next = tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'));
      expect(next.onPressed, isNotNull);
    });

    testWidgets('a server without tunnel endpoints disables the public link',
        (tester) async {
      final server = FakeServer()..tunnel = null;
      final h = server.harness();
      await pumpWizard(tester, h);
      expect(find.text('Update the server to use this'), findsOneWidget);
      await tester.tap(find.byKey(const Key('option-tunnel')));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
      // The other two still work.
      await tester.tap(find.byKey(const Key('option-tailscale')));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    });

    testWidgets('Back from step 2 returns to the cards', (tester) async {
      final h = FakeServer().harness();
      await pumpWizard(tester, h);
      await choose(tester, 'tailscale');
      expect(find.text('How do you want to connect?'), findsNothing);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('How do you want to connect?'), findsOneWidget);
      expect(find.text('Just on my Wi-Fi'), findsOneWidget);
    });
  });

  group('Tailscale checklist', () {
    testWidgets('advances as the polled data changes, then shows the address',
        (tester) async {
      final copied = <String>[];
      final server = FakeServer();
      final h = server.harness();
      await pumpWizard(tester, h, copied: copied);
      await choose(tester, 'tailscale');

      expect(stepMark(0, false), findsOneWidget);
      expect(stepMark(1, false), findsOneWidget);
      expect(stepMark(2, false), findsOneWidget);
      expect(find.text('brew install --cask tailscale'), findsOneWidget);
      expect(find.text('winget install Tailscale.Tailscale'), findsOneWidget);
      expect(find.text('curl -fsSL https://tailscale.com/install.sh | sh'),
          findsOneWidget);
      await tester.tap(find.byTooltip('Copy macOS command'));
      await tester.pumpAndSettle();
      expect(copied, ['brew install --cask tailscale']);

      server.tailscaleInstalled = true;
      await poll(tester);
      expect(stepMark(0, true), findsOneWidget);
      expect(stepMark(1, false), findsOneWidget);
      expect(find.text('tailscale up'), findsOneWidget);
      expect(find.text('brew install --cask tailscale'), findsNothing);

      server.tailscaleIp = '100.64.0.2';
      await poll(tester);
      expect(stepMark(1, true), findsOneWidget);
      expect(stepMark(2, false), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);

      await tester.tap(find.text("I've done this"));
      await tester.pumpAndSettle();
      expect(stepMark(2, true), findsOneWidget);
      expect(find.text('http://100.64.0.2:8787'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.tap(find.byTooltip('Copy address'));
      await tester.pumpAndSettle();
      expect(copied.last, 'http://100.64.0.2:8787');
    });
  });

  group('public link', () {
    Future<void> tick(WidgetTester tester) => poll(tester);

    testWidgets('needs the warning acknowledged and cloudflared installed',
        (tester) async {
      final server = FakeServer();
      final h = server.harness();
      await pumpWizard(tester, h);
      await choose(tester, 'tunnel');

      expect(find.textContaining('exposes'), findsWidgets);
      expect(find.textContaining('strong password'), findsWidgets);
      expect(find.text('Turn on public link'), findsNothing);
      expect(stepMark(0, false), findsOneWidget);

      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(stepMark(0, true), findsOneWidget);
      expect(find.text('brew install cloudflared'), findsOneWidget);
      expect(
          find.text('winget install Cloudflare.cloudflared'), findsOneWidget);
      expect(find.text('Turn on public link'), findsNothing);

      server.cloudflaredInstalled = true;
      await tick(tester);
      expect(stepMark(1, true), findsOneWidget);
      final button = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Turn on public link'));
      expect(button.onPressed, isNotNull);
    });

    testWidgets('start, poll while starting, show the link, then turn off',
        (tester) async {
      final copied = <String>[];
      final server = FakeServer()..cloudflaredInstalled = true;
      final h = server.harness();
      await pumpWizard(tester, h, copied: copied);
      await choose(tester, 'tunnel');
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Turn on public link'));
      await tester.pumpAndSettle();
      expect(count(h, 'POST /api/v1/system/tunnel/start'), 1);
      expect(find.text('Starting the public link…'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);

      server.tunnel = {
        'state': 'on',
        'url': 'https://quiet-fox.trycloudflare.com',
        'error': null,
        'cloudflared_installed': true,
      };
      await tick(tester);
      expect(find.text('https://quiet-fox.trycloudflare.com'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.tap(find.byTooltip('Copy address'));
      await tester.pumpAndSettle();
      expect(copied.last, 'https://quiet-fox.trycloudflare.com');

      await tester.tap(find.text('Turn off'));
      await tester.pumpAndSettle();
      expect(count(h, 'POST /api/v1/system/tunnel/stop'), 1);
      expect(find.byType(QrImageView), findsNothing);
      expect(find.text('Turn on public link'), findsOneWidget);
    });

    testWidgets('an already running link opens straight on the address',
        (tester) async {
      final server = FakeServer()
        ..cloudflaredInstalled = true
        ..tunnel = {
          'state': 'on',
          'url': 'https://already.trycloudflare.com',
          'error': null,
          'cloudflared_installed': true,
        };
      final h = server.harness();
      await pumpWizard(tester, h);
      await choose(tester, 'tunnel');
      expect(find.text('https://already.trycloudflare.com'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
    });

    testWidgets('a tunnel error shows the reason and Retry starts again',
        (tester) async {
      final server = FakeServer()..cloudflaredInstalled = true;
      final h = server.harness();
      await pumpWizard(tester, h);
      await choose(tester, 'tunnel');
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn on public link'));
      await tester.pumpAndSettle();

      server.tunnel = {
        'state': 'error',
        'url': null,
        'error': 'cloudflared exited',
        'cloudflared_installed': true,
      };
      await tick(tester);
      expect(find.text('cloudflared exited'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(count(h, 'POST /api/v1/system/tunnel/start'), 2);
    });

    testWidgets('a request failure shows its message with Retry',
        (tester) async {
      final server = FakeServer()
        ..cloudflaredInstalled = true
        ..startStatus = 500;
      final h = server.harness();
      await pumpWizard(tester, h);
      await choose(tester, 'tunnel');
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn on public link'));
      await tester.pumpAndSettle();
      expect(find.text('boom'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('a 403 says only an admin can turn it on', (tester) async {
      final server = FakeServer()
        ..cloudflaredInstalled = true
        ..startStatus = 403;
      final h = server.harness();
      await pumpWizard(tester, h);
      await choose(tester, 'tunnel');
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn on public link'));
      await tester.pumpAndSettle();
      expect(find.text('Only an admin can turn this on.'), findsOneWidget);
      expect(find.text('forbidden'), findsNothing);
    });
  });

  group('Wi-Fi', () {
    testWidgets('shows the LAN and .local addresses with a QR code',
        (tester) async {
      final copied = <String>[];
      final h = FakeServer().harness();
      await pumpWizard(tester, h, copied: copied);
      await choose(tester, 'wifi');
      expect(find.text('http://192.168.1.20:8787'), findsWidgets);
      expect(find.text('http://macbox.local:8787'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.tap(find.byTooltip('Copy address'));
      await tester.pumpAndSettle();
      expect(copied.last, 'http://192.168.1.20:8787');
    });
  });

  group('polling and motion', () {
    testWidgets('polls every two seconds and stops when closed',
        (tester) async {
      final h = FakeServer().harness();
      await pumpWizard(tester, h);
      final start = count(h, 'GET /api/v1/system/connect');
      await poll(tester);
      await poll(tester);
      expect(count(h, 'GET /api/v1/system/connect'), start + 2);

      await tester.pumpWidget(const SizedBox());
      final after = count(h, 'GET /api/v1/system/connect');
      await tester.pump(const Duration(seconds: 10));
      expect(count(h, 'GET /api/v1/system/connect'), after);
    });

    testWidgets('reduced motion: no running animations, instant ring',
        (tester) async {
      final h = FakeServer().harness();
      await pumpWizard(tester, h);
      final ring = tester.widget<AnimatedContainer>(
          find.byKey(const Key('option-tailscale-ring')));
      expect(ring.duration, Duration.zero);
      await choose(tester, 'tailscale');
      // The pending dot must not pulse: nothing keeps animating.
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('with motion on the ring animates and the pending dot pulses',
        (tester) async {
      final h = FakeServer().harness();
      await pumpWizard(tester, h, reduced: false);
      await tester.pump(const Duration(seconds: 2));
      final ring = tester.widget<AnimatedContainer>(
          find.byKey(const Key('option-tailscale-ring')));
      expect(ring.duration, isNot(Duration.zero));
      await tester.tap(find.byKey(const Key('option-tailscale')));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Continue'));
      await tester.pump(const Duration(seconds: 1));
      expect(stepMark(0, false), findsOneWidget);
      expect(tester.hasRunningAnimations, isTrue);
    });
  });
}
