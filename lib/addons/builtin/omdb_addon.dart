import 'dart:convert';

import '../../core/json_utils.dart';
import '../addon.dart';

/// IMDb ratings through the OMDb API (omdbapi.com). Free key: 1,000 requests
/// a day; results are cached by [RatingsService], so each title is asked once.
class OmdbAddon extends Addon implements RatingProvider {
  @override
  String get id => 'builtin.omdb';
  @override
  String get name => 'Valoraciones IMDb (OMDb)';
  @override
  String get description => 'Muestra la nota de IMDb en las portadas y permite ordenar por ella';
  @override
  String get version => '1.0.0';
  @override
  bool get builtin => true;

  @override
  List<AddonSettingDef> get settingDefs => const [
    AddonSettingDef(
      'apiKey',
      'API key de OMDb',
      help: 'Gratis en omdbapi.com/apikey.aspx (1.000 consultas al día; se guardan en caché)',
    ),
  ];

  @override
  Future<Rating?> rating(RatingRequest r) async {
    final key = setting('apiKey').trim();
    if (key.isEmpty) throw AddonException('OMDb: falta la API key');
    final params = <String, String>{'apikey': key};
    if (r.imdbId != null) {
      params['i'] = r.imdbId!;
    } else {
      params['t'] = r.title;
      params['type'] = r.series ? 'series' : 'movie';
      if (r.year != null) params['y'] = '${r.year}';
    }
    var j = await _get(params);
    // Panels often get the year off by one: retry without it.
    if (j['Response'] == 'False' && params.containsKey('y')) {
      params.remove('y');
      j = await _get(params);
    }
    if (j['Response'] == 'False') return null;
    final value = asDouble(j['imdbRating']);
    if (value == null) return null;
    return Rating(value, votes: asInt(asStr(j['imdbVotes'])?.replaceAll(',', '')), imdbId: asStr(j['imdbID']));
  }

  Future<Map<String, dynamic>> _get(Map<String, String> params) async {
    final uri = Uri.https('www.omdbapi.com', '/', params);
    final res = await host.http.get(uri, headers: {'User-Agent': host.userAgent});
    if (res.statusCode == 401) {
      final j = asMap(jsonDecode(res.body));
      final err = asStr(j['Error']) ?? '';
      if (err.toLowerCase().contains('limit')) throw QuotaException('OMDb: límite diario alcanzado');
      throw AddonException('OMDb: API key no válida');
    }
    if (res.statusCode != 200) throw AddonException('OMDb: error ${res.statusCode}');
    final j = asMap(jsonDecode(utf8.decode(res.bodyBytes)));
    final err = asStr(j['Error']) ?? '';
    if (err.toLowerCase().contains('limit')) throw QuotaException('OMDb: límite diario alcanzado');
    return j;
  }
}
