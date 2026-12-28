import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tripletv/addons/addon.dart';
import 'package:tripletv/state/catalog_index.dart';
import 'package:tripletv/state/releases.dart';
import 'package:tripletv/xtream/models.dart';
import 'package:tripletv/xtream/xtream_client.dart';

void main() {
  final now = DateTime(2026, 12, 27, 18);
  DateTime ago(int days) => DateTime(2026, 12, 27 - days);
  ReleaseTitle film(String id, String title, DateTime date, {double pop = 1, String? original}) => ReleaseTitle(
    tmdbId: id,
    series: false,
    title: title,
    originalTitle: original,
    date: date,
    popularity: pop,
    overview: 'x',
    poster: 'x',
  );
  ReleaseTitle show(String id, String title, DateTime date, {double pop = 1}) =>
      ReleaseTitle(tmdbId: id, series: true, title: title, date: date, popularity: pop, overview: 'x', poster: 'x');

  Future<ReleaseMatches> match(ReleaseLists lists, List<VodItem> movies, [List<SeriesItem> series = const []]) async =>
      Releases.matchReleases(
        lists,
        await CatalogIndex.buildIndex(movies, (m) => m.name, (m) => m.tmdbId, (m) => m.year),
        await CatalogIndex.buildIndex(series, (s) => s.name, (s) => s.tmdbId, (s) => s.year),
        now,
        language: 'es-ES',
      );

  test('films: most awaited first, the copy in Spanish, all copies labelled', () async {
    final r = await match(
      ReleaseLists(
        titles: [
          film('1', 'Dune: Parte Tres', ago(10), pop: 50, original: 'Dune: Part Three'),
          film('2', 'La Odisea', ago(90), pop: 90, original: 'The Odyssey'),
          film('3', 'Eden', ago(20), pop: 99),
          film('4', 'Vieja en tu lista', ago(100), pop: 80),
        ],
        airing: const [],
      ),
      [
        VodItem(id: 10, name: 'AR-SUBS - Dune: Part Three (2026)', tmdbId: '1', added: ago(1)),
        VodItem(id: 11, name: 'ES - Dune: Parte Tres (2026)', added: ago(3)),
        VodItem(id: 12, name: '4K - Dune: Part Three (2026)', added: ago(2)),
        VodItem(id: 20, name: 'TOP - The Odyssey', year: 2026, added: ago(5)),
        // The same title, other works: another TMDB id, another year, and no
        // year but in the list for long.
        VodItem(id: 30, name: 'ES - Eden', tmdbId: '999', year: 2026, added: ago(1)),
        VodItem(id: 31, name: 'ES - Eden (2014)', added: ago(1)),
        VodItem(id: 32, name: 'ES - Eden', added: ago(400)),
        // Not a new inclusion.
        VodItem(id: 40, name: 'ES - Vieja en tu lista (2026)', added: ago(80)),
      ],
    );
    expect(r.movies.map((m) => m.id), [20, 11]);
    expect(r.movieIds, {20, 10, 11, 12});
    expect(r.upcoming, isEmpty);
  });

  test('what the content filters hide is not among the premieres', () async {
    ReleaseTitle t(String id, bool series, DateTime date, String language) => ReleaseTitle(
      tmdbId: id,
      series: series,
      title: 'T$id',
      date: date,
      overview: 'x',
      poster: 'x',
      language: language,
    );
    final soon = DateTime(2027, 1, 20);
    final r = Releases.matchReleases(
      ReleaseLists(
        titles: [
          t('1', false, ago(5), 'hi'),
          t('2', false, ago(5), 'en'),
          t('3', false, soon, 'ko'),
          t('4', false, soon, 'es'),
        ],
        airing: [t('5', true, ago(300), 'ko'), t('6', true, ago(300), 'en')],
      ),
      await CatalogIndex.buildIndex(
        [
          VodItem(id: 1, name: 'NF - T1', tmdbId: '1', added: ago(1)),
          VodItem(id: 2, name: 'NF - T2', tmdbId: '2', added: ago(1)),
        ],
        (m) => m.name,
        (m) => m.tmdbId,
        (m) => m.year,
      ),
      await CatalogIndex.buildIndex(
        [
          SeriesItem(id: 5, name: 'T5', tmdbId: '5', added: ago(1)),
          SeriesItem(id: 6, name: 'T6', tmdbId: '6', added: ago(1)),
        ],
        (s) => s.name,
        (s) => s.tmdbId,
        (s) => s.year,
      ),
      now,
      language: 'es-ES',
      hides: (t) => const {'hi', 'ko'}.contains(ReleaseTitle.fromJson(t.toJson())!.language),
    );
    expect(r.movies.map((m) => m.id), [2]);
    expect(r.upcoming.map((t) => t.tmdbId), ['4']);
    expect(r.episodes.map((s) => s.id), [6]);
  });

  test('coming: only what the list does not have, by date', () async {
    final r = await match(
      ReleaseLists(
        titles: [
          film('1', 'Enero', DateTime(2027, 1, 20), pop: 9),
          film('2', 'Mañana', DateTime(2026, 12, 28), pop: 1),
          film('3', 'Ya la tengo', DateTime(2027, 1, 2), pop: 5),
          film('4', 'Ya salió', ago(3)),
          show('5', 'Serie nueva', DateTime(2027, 1, 5)),
        ],
        airing: const [],
      ),
      [VodItem(id: 1, name: 'ES - Ya la tengo (2027)', added: ago(0))],
    );
    expect(r.upcoming.map((t) => t.title), ['Mañana', 'Serie nueva', 'Enero']);
    expect(r.movies.single.id, 1);
  });

  test('copies dubbed for others: last, still coming, and no notice', () async {
    final lists = ReleaseLists(
      titles: [
        film('1', 'Uno', ago(5), pop: 9),
        film('2', 'Dos', ago(5), pop: 1),
        film('3', 'Tres', DateTime(2027, 1, 9)),
        const ReleaseTitle(tmdbId: '4', series: true, title: 'カフネ', overview: 'x', poster: 'x'),
      ],
      airing: const [],
    );
    final movies = [
      VodItem(id: 1, name: '4K-FR-HDR - Uno (2026)', added: ago(1)),
      VodItem(id: 2, name: '4K-ES-HDR - Dos (2026)', added: ago(1)),
      VodItem(id: 3, name: 'IR - Tres (2027)', added: ago(1)),
    ];
    final r = await match(lists, movies);
    expect(r.movies.map((m) => m.id), [2, 1]);
    expect(r.upcoming.map((t) => t.title), ['Tres']);
    final a = Releases.arrivals(
      [lists.titles[2]],
      await CatalogIndex.buildIndex(movies, (m) => m.name, (m) => m.tmdbId, (m) => m.year),
      await CatalogIndex.buildIndex(<SeriesItem>[], (s) => s.name, (s) => s.tmdbId, (s) => s.year),
      now,
      language: 'es-ES',
    );
    expect(a, isEmpty);
  });

  test('series: new ones, and episodes only when the provider updated it', () async {
    final r = await match(
      ReleaseLists(
        titles: [show('1', 'Nueva', ago(15))],
        airing: [
          show('1', 'Nueva', ago(15)),
          show('2', 'Veterana', DateTime(2019)),
          show('3', 'Parada', DateTime(2020)),
        ],
      ),
      const [],
      [
        SeriesItem(id: 1, name: 'ES - Nueva', year: 2026, added: ago(2)),
        SeriesItem(id: 2, name: 'ES - Veterana', year: 2019, added: ago(1)),
        SeriesItem(id: 3, name: 'ES - Parada', year: 2020, added: ago(60)),
      ],
    );
    expect(r.newSeries.map((s) => s.id), [1]);
    expect(r.episodes.map((s) => s.id), [2]);
    expect(r.seriesLabels, {1: 'Estreno', 2: 'Episodio nuevo'});
  });

  test('a title waited for is told when a copy arrives', () async {
    final waited = [film('7', 'Avatar 4', DateTime(2027, 1, 9)), film('8', 'Otra', DateTime(2027, 1, 9))];
    Future<List<Arrival>> look(List<VodItem> movies) async => Releases.arrivals(
      waited,
      await CatalogIndex.buildIndex(movies, (m) => m.name, (m) => m.tmdbId, (m) => m.year),
      await CatalogIndex.buildIndex(<SeriesItem>[], (s) => s.name, (s) => s.tmdbId, (s) => s.year),
      now,
      language: 'es-ES',
    );
    expect(await look([VodItem(id: 1, name: 'ES - Avatar (2009)')]), isEmpty);
    final a = (await look([VodItem(id: 2, name: 'ES - Avatar 4 (2027)', added: ago(0))])).single;
    expect(a.title.key, 'm:7');
    expect(a.movie!.id, 2);
  });

  test('without the calendar: one copy of each film, other languages last', () {
    const movies = [
      VodItem(id: 1, name: 'AL - Kid (2026)'),
      VodItem(id: 2, name: 'GR - Dune (2026)'),
      VodItem(id: 3, name: 'ES - Dune (2026)'),
      VodItem(id: 4, name: 'EN - Dune (2026)'),
    ];
    expect(Releases.oneOfEach(movies, 'es').map((m) => m.id), [3, 1]);
  });

  test('calendar titles survive being saved', () {
    final t = film('7', 'Avatar 4', DateTime(2027, 1, 9), pop: 3.5, original: 'Avatar 4');
    final back = ReleaseLists.fromJson(
      jsonDecode(jsonEncode(ReleaseLists(titles: [t], airing: const []).toJson())) as Map<String, dynamic>,
    ).titles.single;
    expect((back.key, back.title, back.date, back.popularity), (t.key, t.title, t.date, t.popularity));
  });

  test('dates as one says them', () {
    expect(releaseDay(DateTime(2026, 12, 27), now), 'Hoy');
    expect(releaseDay(DateTime(2026, 12, 28), now), 'Mañana');
    expect(releaseDay(DateTime(2027, 1, 1), now), 'viernes 1 ene');
    expect(releaseDay(DateTime(2027, 2, 24), now), '24 feb');
    expect(releaseDay(DateTime(2025, 2, 24), now), '24 feb 2025');
  });

  test('a list renewed in the background is served the next time it is asked for', () async {
    final dir = Directory.systemTemp.createTempSync('tripletv_fresh');
    addTearDown(() => dir.deleteSync(recursive: true));
    var names = ['A'];
    final mock = MockClient(
      (_) async => http.Response(
        jsonEncode([
          for (final (i, n) in names.indexed) {'stream_id': i, 'name': n},
        ]),
        200,
      ),
    );
    const profile = XtreamProfile(id: '1', name: 'x', server: 'http://srv', username: 'u', password: 'p');
    await XtreamClient(profile, userAgent: 't', cacheDir: dir, client: mock).vodItems(null);
    for (final f in dir.listSync().whereType<File>()) {
      f.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));
    }
    names = ['A', 'B'];
    var fresh = 0;
    final c = XtreamClient(profile, userAgent: 't', cacheDir: dir, client: mock)..onFresh = () => fresh++;
    expect((await c.vodItems(null)).length, 1);
    for (var i = 0; i < 100 && fresh == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(fresh, 1);
    expect((await c.vodItems(null)).length, 2);
  });
}
