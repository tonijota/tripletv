import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tripletv/state/catalog_refresh.dart';
import 'package:tripletv/xtream/models.dart';
import 'package:tripletv/xtream/xtream_client.dart';

void main() {
  const profile = XtreamProfile(id: '1', name: 'x', server: 'http://srv', username: 'u', password: 'p');
  late Directory dir;
  late Map<String, Object> panel;
  late List<String> asked;
  late bool online;

  Map<String, Object> film(int id) => {'stream_id': id, 'name': 'Film $id', 'category_id': '1'};
  Map<String, Object> show(int id, int modified) => {
    'series_id': id,
    'name': 'Show $id',
    'category_id': '2',
    'last_modified': '$modified',
  };

  XtreamClient connect() => XtreamClient(
    profile,
    userAgent: 't',
    cacheDir: dir,
    client: MockClient((r) async {
      if (!online) throw const SocketException('offline');
      final action = r.url.queryParameters['action']!;
      asked.add(action);
      return http.Response(jsonEncode(panel[action] ?? []), 200);
    }),
  );

  void age(Duration d) {
    for (final f in dir.listSync().whereType<File>()) {
      f.setLastModifiedSync(DateTime.now().subtract(d));
    }
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ttv');
    online = true;
    asked = [];
    panel = {
      'get_vod_streams': [film(1), film(2)],
      'get_series': [show(1, 1700000000), show(2, 1700000000)],
      'get_vod_categories': [
        {'category_id': '1', 'category_name': 'Cine'},
      ],
      'get_series_categories': [
        {'category_id': '2', 'category_name': 'Series'},
      ],
      'get_series_info': {
        'episodes': {
          '1': [
            {'id': '10', 'episode_num': 1, 'title': 'E1'},
          ],
        },
      },
    };
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('asked for: new titles, categories and episodes, and the count', () async {
    final c = connect();
    await c.vodItems(null);
    const s1 = SeriesItem(id: 1, name: 'Show 1');
    await c.seriesItems(null);
    await c.vodCategories();
    expect((await c.seriesInfo(s1)).seasons.values.expand((e) => e).length, 1);
    var told = 0;
    c.onFresh = () => told++;

    panel['get_vod_streams'] = [film(2), film(3), film(4)];
    // As long as before: only the date changes.
    panel['get_series'] = [show(1, 1800000000), show(2, 1700000000)];
    panel['get_vod_categories'] = [
      {'category_id': '9', 'category_name': 'Nueva'},
    ];
    panel['get_series_info'] = {
      'episodes': {
        '1': [
          {'id': '10', 'episode_num': 1, 'title': 'E1'},
          {'id': '11', 'episode_num': 2, 'title': 'E2'},
        ],
      },
    };
    final n = await c.renewCatalog(whole: true);
    expect((n.movies, n.series, n.updatedSeries), (2, 0, 1));
    expect((await c.vodItems(null)).map((m) => m.id), [2, 3, 4]);
    expect((await c.vodCategories()).single.name, 'Nueva');
    expect(told, 1);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect((await c.seriesInfo(s1)).seasons.values.expand((e) => e).length, 2);
    // And it is what the next start reads.
    online = false;
    expect((await connect().vodItems(null)).length, 3);
  });

  test('a recent copy is left alone; channels are not touched if not in use', () async {
    final c = connect();
    await c.vodItems(null);
    await c.seriesItems(null);
    asked.clear();
    await c.renewCatalog(olderThan: const Duration(hours: 1));
    expect(asked, isEmpty);
    age(const Duration(hours: 2));
    await c.renewCatalog(olderThan: const Duration(hours: 1));
    expect(asked, ['get_vod_categories', 'get_series_categories', 'get_vod_streams', 'get_series']);
  });

  test('no connection or an empty answer: told, and the list stays', () async {
    panel['get_vod_streams'] = [for (var i = 0; i < 50; i++) film(i)];
    final c = connect();
    await c.vodItems(null);
    await c.seriesItems(null);
    online = false;
    await expectLater(c.renewCatalog(), throwsA(isA<XtreamException>()));
    online = true;
    panel['get_vod_streams'] = [];
    await expectLater(c.renewCatalog(), throwsA(isA<XtreamException>()));
    expect((await c.vodItems(null)).length, 50);
    expect((await connect().vodItems(null)).length, 50);
  });

  testWidgets('by itself: on starting, not while playing, every few hours', (t) async {
    await t.runAsync(() async {
      final c = connect();
      await c.vodItems(null);
      await c.seriesItems(null);
      age(const Duration(hours: 2));
      asked.clear();
      XtreamClient? current;
      var playing = true;
      final app = ValueNotifier(0);
      final r = CatalogRefresh(client: () => current, busy: () => playing, startDelay: Duration.zero)..start(app);
      Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 300));
      current = c;
      app.value++;
      await settle();
      expect(asked, isEmpty); // playing
      playing = false;
      await r.check();
      expect(asked, contains('get_vod_streams'));
      // Open: the hour no longer counts, six do.
      asked.clear();
      age(const Duration(hours: 2));
      await r.check();
      expect(asked, isEmpty);
      age(const Duration(hours: 7));
      await r.check();
      expect(asked, contains('get_series'));
      // Coming back to the front counts as a start.
      asked.clear();
      age(const Duration(hours: 2));
      r.didChangeAppLifecycleState(AppLifecycleState.paused);
      await r.check();
      expect(asked, isEmpty);
      r.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle();
      expect(asked, contains('get_series'));
      // Asked for twice at once: one download.
      asked.clear();
      age(const Duration(hours: 2));
      await Future.wait([r.now(), r.now()]);
      expect(asked.where((a) => a == 'get_series').length, 1);
      r.dispose();
    });
  });

  test('what is told', () {
    expect(describeNews(const CatalogNews()), 'Ya está todo al día');
    expect(describeNews(const CatalogNews(movies: 1)), 'Actualizado: 1 película nueva');
    expect(
      describeNews(const CatalogNews(movies: 12, series: 1, updatedSeries: 5)),
      'Actualizado: 12 películas y 1 serie nuevas, 5 series con cambios',
    );
    expect(describeNews(const CatalogNews(updatedSeries: 1)), 'Actualizado: 1 serie con cambios');
  });
}
