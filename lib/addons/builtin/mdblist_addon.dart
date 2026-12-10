import 'dart:convert';

import '../../core/json_utils.dart';
import '../addon.dart';

/// MDBList (mdblist.com): IMDb rating plus Rotten Tomatoes, Metacritic,
/// Letterboxd, Trakt... in one request. Free key: 1,000 requests a day.
class MdbListAddon extends Addon implements RatingProvider {
  @override
  String get id => 'builtin.mdblist';
  @override
  String get name => 'MDBList';
  @override
  String get description => 'Notas de IMDb, Rotten Tomatoes, Metacritic y Letterboxd';
  @override
  String get version => '1.0.0';
  @override
  bool get builtin => true;

  @override
  List<AddonSettingDef> get settingDefs => const [
    AddonSettingDef('apiKey', 'API key de MDBList', help: 'Gratis en mdblist.com > Preferences > API'),
  ];

  static const _names = {
    'tomatoes': 'Rotten Tomatoes',
    'popcorn': 'RT Audiencia',
    'metacritic': 'Metacritic',
    'letterboxd': 'Letterboxd',
    'trakt': 'Trakt',
    'tmdb': 'TMDB',
  };

  @override
  Future<Rating?> rating(RatingRequest r) async {
    final key = setting('apiKey').trim();
    if (key.isEmpty) throw AddonException('MDBList: falta la API key');
    final type = r.series ? 'show' : 'movie';
    Map<String, dynamic> j;
    if (r.imdbId != null) {
      j = await _get('/imdb/$type/${r.imdbId}', key);
    } else if (r.tmdbId != null) {
      j = await _get('/tmdb/$type/${r.tmdbId}', key);
    } else {
      final s = await _get('/search/$type', key, {'query': r.title, if (r.year != null) 'year': '${r.year}'});
      final first = asList(s['search']).map(asMap).firstOrNull;
      final imdb = first == null ? null : asStr(first['imdbid']) ?? asStr(asMap(first['ids'])['imdb']);
      if (imdb == null) return null;
      j = await _get('/imdb/$type/$imdb', key);
    }
    if (j.isEmpty) return null;

    double? imdbValue;
    int? votes;
    final others = <String, double>{};
    for (final x in asList(j['ratings']).map(asMap)) {
      final src = asStr(x['source']);
      final v = asDouble(x['value']);
      if (src == null || v == null || v <= 0) continue;
      if (src == 'imdb') {
        imdbValue = v;
        votes = asInt(x['votes']);
      } else if (_names.containsKey(src)) {
        others[_names[src]!] = v;
      }
    }
    if (imdbValue == null) return null;
    return Rating(
      imdbValue,
      votes: votes,
      imdbId: asStr(j['imdbid']) ?? asStr(asMap(j['ids'])['imdb']),
      others: others,
    );
  }

  Future<Map<String, dynamic>> _get(String path, String key, [Map<String, String> params = const {}]) async {
    final uri = Uri.https('api.mdblist.com', path, {...params, 'apikey': key});
    final res = await host.http.get(uri, headers: {'User-Agent': host.userAgent, 'Accept': 'application/json'});
    if (res.statusCode == 429) throw QuotaException('MDBList: límite diario alcanzado');
    if (res.statusCode == 401 || res.statusCode == 403) throw AddonException('MDBList: API key no válida');
    if (res.statusCode == 404) return const {};
    if (res.statusCode != 200) throw AddonException('MDBList: error ${res.statusCode}');
    return asMap(jsonDecode(utf8.decode(res.bodyBytes)));
  }
}
