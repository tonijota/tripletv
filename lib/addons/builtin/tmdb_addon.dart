import 'dart:convert';

import '../../core/json_utils.dart';
import '../addon.dart';

/// The Movie Database (themoviedb.org): synopsis in the user's language, cast,
/// backdrop, trailer and the exact IMDb id (which makes ratings and subtitle
/// searches far more accurate than matching by title).
class TmdbAddon extends Addon implements MetadataProvider, IdResolver {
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
  Future<String?> imdbFromTmdb(String tmdbId, {required bool series}) async {
    final j = await _get('/${series ? 'tv' : 'movie'}/$tmdbId/external_ids');
    final imdb = asStr(j['imdb_id']);
    return imdb != null && imdb.startsWith('tt') ? imdb : null;
  }
}
