import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/assistant_screen.dart';

import 'support/fakes.dart';

Map<String, Object?> settingsJson(
        {bool hasKey = false, List<int> allowed = const [1]}) =>
    {
      'provider': 'openai',
      'model': 'gpt-4o-mini',
      'base_url': '',
      'has_api_key': hasKey,
      'allowed_share_ids': allowed,
      'providers': [
        {'id': 'openai', 'label': 'OpenAI', 'default_model': 'gpt-4o-mini'},
        {
          'id': 'anthropic',
          'label': 'Anthropic',
          'default_model': 'claude-3-5-sonnet-latest',
        },
        {
          'id': 'compatible',
          'label': 'OpenAI-compatible (Ollama / LM Studio)',
          'default_model': 'llama3.2',
        },
      ],
    };

Map<String, Object?> chatJson() => {
      'reply': 'I found your tax PDF and can tidy it up.',
      'matches': [
        {
          'share_id': 1,
          'share_name': 'Media',
          'path': 'Docs/tax.pdf',
          'name': 'tax.pdf',
          'size': 10,
          'kind': 'doc',
          'is_dir': false,
        },
      ],
      'proposals': [
        {
          'op': 'rename',
          'share_id': 1,
          'path': 'Docs/tax.pdf',
          'to': 'Docs/taxes-2026.pdf',
          'reason': 'Clearer, dated name',
        },
        {'op': 'mkdir', 'share_id': 1, 'path': 'Docs/2026'},
        {'op': 'trash', 'share_id': 1, 'path': 'Docs/old-draft.txt'},
      ],
      'provider': 'openai',
    };

Harness harness({
  Map<String, FakeResponse Function(dynamic)> extra = const {},
  bool hasKey = false,
  String role = 'owner',
}) =>
    Harness({
      'GET /api/v1/shares': json([share(1, 'Media'), share(2, 'Archive')]),
      'GET /api/v1/me': json({'id': 1, 'username': 'ada', 'role': role}),
      'GET /api/v1/ai/settings': json(settingsJson(hasKey: hasKey)),
      ...extra.map((k, v) => MapEntry(k, (o) => v(o))),
    });

Future<void> pumpAssistant(WidgetTester tester, Harness h) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(AssistantScreen(api: h.api)));
  await tester.pumpAndSettle();
}

Future<void> sendPrompt(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('ai-prompt')), text);
  await tester.pump();
  await tester.tap(find.text('Ask'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('greets the user and explains shares start disabled',
      (tester) async {
    await pumpAssistant(tester, harness());
    expect(find.text('Assistant'), findsOneWidget);
    expect(find.textContaining('Every share starts disabled'), findsOneWidget);
    expect(find.byTooltip('AI settings'), findsOneWidget);
  });

  testWidgets('asking shows the reply, matches and exact proposed changes',
      (tester) async {
    final h = harness(extra: {
      'POST /api/v1/ai/chat': (_) => FakeResponse(200, chatJson()),
    });
    await pumpAssistant(tester, h);
    await sendPrompt(tester, 'find and tidy my tax pdf');
    expect(find.text('find and tidy my tax pdf'), findsOneWidget);
    expect(
        find.text('I found your tax PDF and can tidy it up.'), findsOneWidget);
    expect(find.text('Media/tax.pdf'), findsOneWidget);
    expect(find.text('Proposed changes (3)'), findsOneWidget);
    expect(find.text('Rename: Media/Docs/tax.pdf → Docs/taxes-2026.pdf'),
        findsOneWidget);
    expect(find.text('Create folder: Media/Docs/2026'), findsOneWidget);
    expect(
        find.text('Move to trash: Media/Docs/old-draft.txt'), findsOneWidget);
    expect(find.text('Clearer, dated name'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
  });

  testWidgets('approving applies the batch and offers Undo', (tester) async {
    Object? applyBody;
    final h = harness(extra: {
      'POST /api/v1/ai/chat': (_) => FakeResponse(200, chatJson()),
      'POST /api/v1/ai/batches/apply': (o) {
        applyBody = o.data;
        return const FakeResponse(200, {
          'id': 'batch1',
          'executed': [
            {
              'op': 'rename',
              'share_id': 1,
              'from': 'Docs/tax.pdf',
              'to': 'Docs/taxes-2026.pdf'
            },
          ],
          'can_undo': true,
        });
      },
      'POST /api/v1/ai/batches/batch1/undo': (_) =>
          const FakeResponse(200, {'ok': true}),
    });
    await pumpAssistant(tester, h);
    await sendPrompt(tester, 'tidy my tax pdf');
    await tester.ensureVisible(find.text('Approve'));
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(applyBody, {
      'summary': 'tidy my tax pdf',
      'ops': [
        {
          'op': 'rename',
          'share_id': 1,
          'path': 'Docs/tax.pdf',
          'to': 'Docs/taxes-2026.pdf',
          'reason': 'Clearer, dated name',
        },
        {'op': 'mkdir', 'share_id': 1, 'path': 'Docs/2026'},
        {'op': 'trash', 'share_id': 1, 'path': 'Docs/old-draft.txt'},
      ],
    });
    expect(find.text('Applied'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);

    await tester.ensureVisible(find.text('Undo'));
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('POST /api/v1/ai/batches/batch1/undo'));
    expect(find.text('Undone'), findsOneWidget);
    // (The "Batch undone." snackbar queues behind the "Applied" one.)
  });

  testWidgets('a failed chat becomes an assistant message', (tester) async {
    final h = harness(extra: {
      'POST /api/v1/ai/chat': (_) =>
          const FakeResponse(500, {'error': 'provider is down'}),
    });
    await pumpAssistant(tester, h);
    await sendPrompt(tester, 'anything');
    expect(find.text('provider is down'), findsOneWidget);
  });

  testWidgets('the Ask button stays disabled for a blank prompt',
      (tester) async {
    await pumpAssistant(tester, harness());
    final button =
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Ask'));
    expect(button.onPressed, isNull);
  });

  testWidgets('settings sheet saves provider, model and share switches',
      (tester) async {
    final bodies = <Object?>[];
    final h = harness(extra: {
      'PUT /api/v1/ai/settings': (o) {
        bodies.add(o.data);
        return const FakeResponse(200, {'ok': true});
      },
    });
    await pumpAssistant(tester, h);
    await tester.tap(find.byTooltip('AI settings'));
    await tester.pumpAndSettle();
    expect(find.text('Provider & privacy'), findsOneWidget);
    expect(find.text('OpenAI'), findsOneWidget);
    // The key field is blank: a stored key is never displayed back.
    final keyField =
        tester.widget<TextField>(find.byKey(const Key('ai-api-key')));
    expect(keyField.controller!.text, isEmpty);
    expect(keyField.obscureText, isTrue);
    expect(find.text('Remove saved API key'), findsNothing);

    // Media starts on (allowed [1]); switch Archive on too.
    expect(
        tester
            .widget<SwitchListTile>(
                find.widgetWithText(SwitchListTile, 'Archive'))
            .value,
        isFalse);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Archive'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('ai-api-key')), ' sk-new ');
    await tester.ensureVisible(find.text('Save AI settings'));
    await tester.tap(find.text('Save AI settings'));
    await tester.pumpAndSettle();
    expect(bodies, [
      {
        'provider': 'openai',
        'model': 'gpt-4o-mini',
        'base_url': '',
        'api_key': 'sk-new',
        'allowed_share_ids': [1, 2],
      },
    ]);
    expect(find.textContaining('AI settings saved.'), findsOneWidget);
    // Saving reloads the settings from the server.
    expect(
        h.adapter.requests.where((r) => r == 'GET /api/v1/ai/settings').length,
        greaterThanOrEqualTo(2));
  });

  testWidgets('with a stored key the sheet says so and can remove it',
      (tester) async {
    Object? body;
    final h = harness(hasKey: true, extra: {
      'PUT /api/v1/ai/settings': (o) {
        body = o.data;
        return const FakeResponse(200, {'ok': true});
      },
    });
    await pumpAssistant(tester, h);
    await tester.tap(find.byTooltip('AI settings'));
    await tester.pumpAndSettle();
    expect(find.text('Replace API key (leave blank to keep)'), findsOneWidget);
    final keyField =
        tester.widget<TextField>(find.byKey(const Key('ai-api-key')));
    expect(keyField.controller!.text, isEmpty);

    await tester.ensureVisible(find.text('Remove saved API key'));
    await tester.tap(find.text('Remove saved API key'));
    await tester.pumpAndSettle();
    expect(body, {
      'provider': 'openai',
      'model': 'gpt-4o-mini',
      'base_url': '',
      'allowed_share_ids': [1],
      'clear_key': true,
    });
    expect(find.text('Saved API key removed.'), findsOneWidget);
  });

  testWidgets('choosing the compatible provider reveals the base URL field',
      (tester) async {
    await pumpAssistant(tester, harness());
    await tester.tap(find.byTooltip('AI settings'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ai-base-url')), findsNothing);
    await tester.tap(find.text('OpenAI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI-compatible (Ollama / LM Studio)').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ai-base-url')), findsOneWidget);
    final model = tester.widget<TextField>(find.byKey(const Key('ai-model')));
    expect(model.controller!.text, 'llama3.2');
  });

  testWidgets('a member can chat but never sees the settings editor',
      (tester) async {
    await pumpAssistant(tester, harness(role: 'member'));
    expect(find.text('Assistant'), findsOneWidget);
    expect(find.byKey(const Key('ai-prompt')), findsOneWidget);
    expect(find.byTooltip('AI settings'), findsNothing);
  });

  testWidgets('an admin sees the settings editor', (tester) async {
    await pumpAssistant(tester, harness(role: 'admin'));
    expect(find.byTooltip('AI settings'), findsOneWidget);
  });

  testWidgets('changing provider with a stored key needs a new key first',
      (tester) async {
    final h = harness(hasKey: true, extra: {
      'PUT /api/v1/ai/settings': (_) => const FakeResponse(200, {'ok': true}),
    });
    await pumpAssistant(tester, h);
    await tester.tap(find.byTooltip('AI settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Anthropic').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save AI settings'));
    await tester.tap(find.text('Save AI settings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter a new API key'), findsOneWidget);
    expect(h.adapter.requests, isNot(contains('PUT /api/v1/ai/settings')));

    await tester.enterText(find.byKey(const Key('ai-api-key')), 'sk-ant');
    await tester.tap(find.text('Save AI settings'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('PUT /api/v1/ai/settings'));
  });

  testWidgets('a failed settings load shows the reason with Retry',
      (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/me': json({'id': 1, 'username': 'ada', 'role': 'owner'}),
      'GET /api/v1/ai/settings': json({'error': 'settings are unwell'}, 500),
    });
    await pumpAssistant(tester, h);
    expect(find.text('settings are unwell'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}
