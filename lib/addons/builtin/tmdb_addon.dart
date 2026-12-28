import 'dart:convert';

import '../../core/json_utils.dart';
import '../addon.dart';

/// The Movie Database (themoviedb.org): synopsis in the user's language, cast,
/// backdrop, trailer and the exact IMDb id (which makes ratings and subtitle
/// searches far more accurate than matching by title).
class TmdbAddon extends Addon implements MetadataProvider, IdResolver, ReleaseProvider {
  @override
  String get id => 'builtin.tmdb';
  @override
  String get name => 'TMDB';
  @override
  String get description => 'Fichas completas (sinopsis, reparto, tráiler) e identificadores exactos de IMDb';
  @override
  String get version => '1.0.0';
  @override
  bool get builtin => true;

  @override
  List<AddonSettingDef> get settingDefs => const [
    AddonSettingDef('apiKey', 'API key (v3) o token de lectura (v4)', help: 'Gratis en themoviedb.org > Ajustes > API'),
    AddonSettingDef('language', 'Idioma de las fichas', defaultValue: 'es-ES', help: 'Por ejemplo es-ES, es-MX, en-US'),
  ];

  static const _img = 'https://image.tmdb.org/t/p';

  Future<Map<String, dynamic>> _get(String path, [Map<String, String> params = const {}]) async {
    final key = setting('apiKey').trim();
    if (key.isEmpty) throw AddonException('TMDB: falta la API key');
    // v4 read tokens are JWTs (long, with dots); v3 keys are 32 hex chars.
    final bearer = key.length > 40 && key.contains('.');
    final uri = Uri.https('api.themoviedb.org', '/3$path', {...params, if (!bearer) 'api_key': key});
    final res = await host.http.get(
      uri,
      headers: {'Accept': 'application/json', 'User-Agent': host.userAgent, if (bearer) 'Authorization': 'Bearer $key'},
    );
    if (res.statusCode == 401) throw AddonException('TMDB: API key no válida');
    if (res.statusCode == 404) return const {};
    if (res.statusCode != 200) throw AddonException('TMDB: error ${res.statusCode}');
    return asMap(jsonDecode(utf8.decode(res.bodyBytes)));
  }

  String get _lang => setting('language').trim().isEmpty ? 'es-ES' : setting('language').trim();

  Future<String?> _search(bool series, String title, int? year) async {
    Future<List<dynamic>> run(int? y) async => asList(
      (await _get(series ? '/search/tv' : '/search/movie', {
        'query': title,
        'language': _lang,
        if (y != null) series ? 'first_air_date_year' : 'year': '$y',
      }))['results'],
    );
    var results = await run(year);
    if (results.isEmpty && year != null) results = await run(null);
    return results.isEmpty ? null : asStr(asMap(results.first)['id']);
  }

  @override
  Future<MediaDetails?> details({
    required bool series,
    required String title,
    int? year,
    String? tmdbId,
    String? imdbId,
  }) async {
    var id = tmdbId;
    if (id == null && imdbId != null) {
      final found = await _get('/find/$imdbId', {'external_source': 'imdb_id'});
      final list = asList(found[series ? 'tv_results' : 'movie_results']);
      if (list.isNotEmpty) id = asStr(asMap(list.first)['id']);
    }
    id ??= await _search(series, title, year);
    if (id == null) return null;

    final j = await _get('/${series ? 'tv' : 'movie'}/$id', {
      'language': _lang,
      'append_to_response': 'external_ids,credits,videos',
      'include_video_language': '${_lang.split('-').first},en,null',
    });
    if (j.isEmpty) return null;
    final credits = asMap(j['credits']);
    final videos = asList(asMap(j['videos'])['results'])
        .map(asMap)
        .where((v) => asStr(v['site']) == 'YouTube' && (asStr(v['type']) == 'Trailer' || asStr(v['type']) == 'Teaser'));
    final trailer = videos.isEmpty ? null : asStr(videos.first['key']);
    final date = asStr(j[series ? 'first_air_date' : 'release_date']) ?? '';
    final runtime = series ? asInt(asList(j['episode_run_time']).firstOrNull) : asInt(j['runtime']);
    String? img(String field, String size) {
      final p = asStr(j[field]);
      return p == null ? null : '$_img/$size$p';
    }

    return MediaDetails(
      tmdbId: id,
      imdbId: asStr(asMap(j['external_ids'])['imdb_id']) ?? asStr(j['imdb_id']),
      title: asStr(j[series ? 'name' : 'title']),
      overview: asStr(j['overview']),
      poster: img('poster_path', 'w500'),
      backdrop: img('backdrop_path', 'w1280'),
      genres: asList(j['genres']).map((g) => asStr(asMap(g)['name'])).whereType<String>().toList(),
      cast: asList(credits['cast']).take(8).map((c) => asStr(asMap(c)['name'])).whereType<String>().toList(),
      director: asList(credits['crew'])
          .map(asMap)
          .where((c) => asStr(c['job']) == 'Director')
          .map((c) => asStr(c['name']))
          .whereType<String>()
          .firstOrNull,
      year: int.tryParse(date.length >= 4 ? date.substring(0, 4) : ''),
      runtimeMinutes: runtime,
      tmdbRating: asDouble(j['vote_average']),
      trailerUrl: trailer == null ? null : 'https://www.youtube.com/watch?v=$trailer',
    );
  }

  @override
  bool get releasesReady => setting('apiKey').trim().isNotEmpty;

  @override
  String get releasesLocale => _lang;

  // News, soaps and talk shows are on every day: not what one waits for.
  static const _dailyTv = {10763, 10766, 10767};

  /// Films out in the last 120 days (they reach the lists weeks after the
  /// cinema), series begun in the last 60, what comes in the next 60 days and
  /// the series with an episode this week: 11 requests.
  @override
  Future<ReleaseLists> releases(DateTime now) async {
    String day(int offset) => DateTime.utc(now.year, now.month, now.day + offset).toIso8601String().substring(0, 10);
    final parts = _lang.split('-');
    final region = parts.length > 1 ? parts.last.toUpperCase() : null;

    Future<List<ReleaseTitle>> discover(bool series, int pages, Map<String, String> params) async {
      final out = <ReleaseTitle>[];
      for (var page = 1; page <= pages; page++) {
        final j = await _get('/discover/${series ? 'tv' : 'movie'}', {
          'language': _lang,
          'sort_by': 'popularity.desc',
          'include_adult': 'false',
          'page': '$page',
          ...params,
        });
        for (final r in asList(j['results']).map(asMap)) {
          if (series && asList(r['genre_ids']).any((g) => _dailyTv.contains(asInt(g)))) continue;
          final t = releaseTitle(r, series: series);
          if (t != null) out.add(t);
        }
        if (page >= (asInt(j['total_pages']) ?? 1)) break;
      }
      return out;
    }

    Future<List<ReleaseTitle>> films(int from, int to, int pages) => discover(false, pages, {
      // Dates of the user's country: cinema, digital, disc.
      'region': ?region,
      'with_release_type': '2|3|4|5',
      'release_date.gte': day(from),
      'release_date.lte': day(to),
      // Not an old film back in cinemas.
      'primary_release_date.gte': day(-365),
    });
    Future<List<ReleaseTitle>> newSeries(int from, int to, int pages) =>
        discover(true, pages, {'first_air_date.gte': day(from), 'first_air_date.lte': day(to)});

    final all = await Future.wait([
      films(-120, 0, 3),
      films(1, 60, 2),
      newSeries(-60, 0, 2),
      newSeries(1, 60, 1),
      discover(true, 3, {'air_date.gte': day(-6), 'air_date.lte': day(0)}),
    ]);
    final seen = <String>{};
    return ReleaseLists(
      titles: [
        for (final l in all.take(4))
          for (final t in l)
            if (t.date != null && seen.add(t.key)) t,
      ],
      airing: all.last,
    );
  }

  /// A result of a TMDB list.
  static ReleaseTitle? releaseTitle(Map<String, dynamic> r, {required bool series}) {
    final id = asStr(r['id']);
    final title = asStr(r[series ? 'name' : 'title']);
    if (id == null || title == null) return null;
    String? img(String field, String size) {
      final p = asStr(r[field]);
      return p == null ? null : '$_img/$size$p';
    }

    return ReleaseTitle(
      tmdbId: id,
      series: series,
      title: title,
      originalTitle: asStr(r[series ? 'original_name' : 'original_title']),
      overview: asStr(r['overview']),
      poster: img('poster_path', 'w342'),
      backdrop: img('backdrop_path', 'w1280'),
      date: DateTime.tryParse(asStr(r[series ? 'first_air_date' : 'release_date']) ?? ''),
      popularity: asDouble(r['popularity']) ?? 0,
      language: asStr(r['original_language']),
    );
  }

  @override
  Future<String?> imdbFromTmdb(String tmdbId, {required bool series}) async {
    final j = await _get('/${series ? 'tv' : 'movie'}/$tmdbId/external_ids');
    final imdb = asStr(j['imdb_id']);
    return imdb != null && imdb.startsWith('tt') ? imdb : null;
  }
}
