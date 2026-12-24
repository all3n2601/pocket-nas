import 'package:dio/dio.dart' show RequestOptions;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/collections_screen.dart';

import 'support/fakes.dart';

Map<String, Object?> albumJson(int id, String name,
        {String description = '', int count = 0}) =>
    {
      'id': id,
      'name': name,
      'description': description,
      'created_at': '2026-03-06T10:00:00Z',
      'count': count,
    };

Map<String, Object?> playlistJson(int id, String name, {int count = 0}) => {
      'id': id,
      'name': name,
      'created_at': '2026-03-06T10:00:00Z',
      'count': count,
    };

Future<void> pumpCollections(WidgetTester tester, Harness h,
    {ValueChanged<CollectionTarget?>? onResult}) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () async {
            final r = await Navigator.of(context).push<CollectionTarget>(
                MaterialPageRoute<CollectionTarget>(
                    builder: (_) => CollectionsScreen(api: h.api)));
            onResult?.call(r);
          },
          child: const Text('open'),
        ),
      ),
    ),
  )));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Map<String, FakeResponse Function(RequestOptions)> baseRoutes({
  List<Object> albums = const [],
  List<Object> playlists = const [],
}) =>
    {
      'GET /api/v1/albums': json({'albums': albums}),
      'GET /api/v1/playlists': json({'playlists': playlists}),
    };

void main() {
  testWidgets('lists albums with description and counts, empty state otherwise',
      (tester) async {
    final h = Harness(baseRoutes(albums: [
      albumJson(1, 'Trip', description: 'Summer', count: 3),
      albumJson(2, 'Solo', count: 1),
    ]));
    await pumpCollections(tester, h);
    expect(find.text('Trip'), findsOneWidget);
    expect(find.text('Summer · 3 items'), findsOneWidget);
    expect(find.text('1 item'), findsOneWidget);
    expect(find.text('Albums 2'), findsOneWidget);
    expect(find.text('Playlists 0'), findsOneWidget);

    await tester.tap(find.text('Playlists 0'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No playlists yet'), findsOneWidget);
  });

  testWidgets('an empty library shows the album empty state', (tester) async {
    final h = Harness(baseRoutes());
    await pumpCollections(tester, h);
    expect(find.textContaining('No albums yet'), findsOneWidget);
  });

  testWidgets('a load failure shows the error message', (tester) async {
    final h = Harness({
      'GET /api/v1/albums': json({'error': 'database busy'}, 500),
      'GET /api/v1/playlists': json({'playlists': []}),
    });
    await pumpCollections(tester, h);
    expect(find.text('database busy'), findsOneWidget);
  });

  testWidgets('creates an album with a description', (tester) async {
    Object? body;
    final h = Harness({
      ...baseRoutes(),
      'POST /api/v1/albums': (o) {
        body = o.data;
        return FakeResponse(200, albumJson(5, 'Trip', description: 'Summer'));
      },
    });
    await pumpCollections(tester, h);
    await tester.tap(find.text('New album'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Album name'), ' Trip ');
    await tester.enterText(
        find.widgetWithText(TextField, 'Description (optional)'), 'Summer');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(body, {'name': 'Trip', 'description': 'Summer'});
    expect(find.text('Trip'), findsOneWidget);
    expect(find.text('Created album “Trip”.'), findsOneWidget);
    expect(find.text('Albums 1'), findsOneWidget);
  });

  testWidgets('a blank album name does not call the server', (tester) async {
    final h = Harness(baseRoutes());
    await pumpCollections(tester, h);
    await tester.tap(find.text('New album'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, isNot(contains('POST /api/v1/albums')));
  });

  testWidgets('creates a playlist', (tester) async {
    Object? body;
    final h = Harness({
      ...baseRoutes(),
      'POST /api/v1/playlists': (o) {
        body = o.data;
        return FakeResponse(200, playlistJson(7, 'Mix'));
      },
    });
    await pumpCollections(tester, h);
    await tester.tap(find.text('Playlists 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New playlist'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Mix');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(body, {'name': 'Mix'});
    expect(find.text('Mix'), findsOneWidget);
    expect(find.text('0 tracks'), findsOneWidget);
  });

  testWidgets('deleting an album asks first and removes the row',
      (tester) async {
    final h = Harness({
      ...baseRoutes(albums: [albumJson(1, 'Trip')]),
      'DELETE /api/v1/albums/1': json({'ok': true}),
    });
    await pumpCollections(tester, h);
    await tester.tap(find.byTooltip('Delete album Trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, isNot(contains('DELETE /api/v1/albums/1')));
    await tester.tap(find.byTooltip('Delete album Trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('DELETE /api/v1/albums/1'));
    expect(find.text('Trip'), findsNothing);
    expect(find.text('Deleted album “Trip”.'), findsOneWidget);
  });

  testWidgets('deleting a playlist removes it', (tester) async {
    final h = Harness({
      ...baseRoutes(playlists: [playlistJson(4, 'Mix', count: 2)]),
      'DELETE /api/v1/playlists/4': json({'ok': true}),
    });
    await pumpCollections(tester, h);
    await tester.tap(find.text('Playlists 1'));
    await tester.pumpAndSettle();
    expect(find.text('2 tracks'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete playlist Mix'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('DELETE /api/v1/playlists/4'));
    expect(find.text('Mix'), findsNothing);
  });

  testWidgets('opening an album lists its items and Back returns to the list',
      (tester) async {
    final h = Harness({
      ...baseRoutes(albums: [albumJson(1, 'Trip', count: 1)]),
      'GET /api/v1/albums/1/items': json({
        'items': [
          {
            'share_id': 1,
            'share_name': 'Media',
            'path': 'Trips/a.jpg',
            'name': 'a.jpg',
            'added_at': '2026-03-06T10:00:00Z',
          },
        ],
      }),
    });
    await pumpCollections(tester, h);
    await tester.tap(find.text('Trip'));
    await tester.pumpAndSettle();
    expect(find.text('a.jpg'), findsOneWidget);
    expect(find.text('Media / Trips'), findsOneWidget);
    expect(find.text('1 item'), findsOneWidget);
    await tester.tap(find.byTooltip('Back to albums'));
    await tester.pumpAndSettle();
    expect(find.text('New album'), findsOneWidget);
  });

  testWidgets('an empty playlist says so', (tester) async {
    final h = Harness({
      ...baseRoutes(playlists: [playlistJson(4, 'Mix')]),
      'GET /api/v1/playlists/4/items': json({'items': []}),
    });
    await pumpCollections(tester, h);
    await tester.tap(find.text('Playlists 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mix'));
    await tester.pumpAndSettle();
    expect(find.text('This playlist is empty.'), findsOneWidget);
  });

  testWidgets('tapping an item returns it so Files can open its folder',
      (tester) async {
    CollectionTarget? result;
    final h = Harness({
      ...baseRoutes(playlists: [playlistJson(4, 'Mix', count: 1)]),
      'GET /api/v1/playlists/4/items': json({
        'items': [
          {
            'id': 9,
            'share_id': 2,
            'share_name': 'Music',
            'path': 'Rock/b.mp3',
            'name': 'b.mp3',
            'position': 1,
          },
        ],
      }),
    });
    await pumpCollections(tester, h, onResult: (r) => result = r);
    await tester.tap(find.text('Playlists 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mix'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('b.mp3'));
    await tester.pumpAndSettle();
    expect(result?.shareId, 2);
    expect(result?.path, 'Rock/b.mp3');
  });
}
