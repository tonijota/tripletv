import 'dart:convert';

import '../../core/json_utils.dart';
import '../addon.dart';

/// "Contenido similar": finds movies and series related to the one being
/// viewed by several criteria, using TMDB (the TMDB addon's key). The app then
/// keeps only what exists in the user's catalogue.
class SimilarAddon extends Addon implements SimilarProvider {
  @override
  String get id => 'builtin.similar';
  @override
  String get name => 'Contenido similar';
  @override
  String get description =>
      'En cada ficha, lo parecido que hay en tu lista: recomendados, director, actores, productora, estilo y nota';
  @override
  String get version => '1.0.0';
  @override
  bool get builtin => true;

  static const _tmdbAddon = 'builtin.tmdb';

  @override
  List<AddonSettingDef> get settingDefs => const [
    AddonSettingDef('recommended', 'Recomendados', type: AddonSettingType.toggle, defaultValue: 'true'),
    AddonSettingDef('director', 'Mismo director / creadores', type: AddonSettingType.toggle, defaultValue: 'true'),
    AddonSettingDef('actors', 'Mismos actores principales', type: AddonSettingType.toggle, defaultValue: 'true'),
    AddonSettingDef('actorCount', 'Cuántos actores principales', defaultValue: '3', help: 'Entre 1 y 6'),
    AddonSettingDef('company', 'Misma productora', type: AddonSettingType.toggle, defaultValue: 'true'),
    AddonSettingDef('style', 'Mismo estilo (géneros y temas)', type: AddonSettingType.toggle, defaultValue: 'true'),
    AddonSettingDef('rating', 'Nota parecida en su género', type: AddonSettingType.toggle, defaultValue: 'true'),
  ];

  bool _on(String key) => setting(key) != 'false';

  String get _key => (host.getSetting(_tmdbAddon, 'apiKey') ?? '').trim();
  String get _lang {
    final l = (host.getSetting(_tmdbAddon, 'language') ?? '').trim();
    return l.isEmpty ? 'es-ES' : l;
  }

  final Map<String, List<SimilarGroup>> _cache = {};

  Future<Map<String, dynamic>> _get(String path, [Map<String, String> params = const {}]) async {
    final key = _key;
    if (key.isEmpty) throw AddonException('Contenido similar necesita el addon TMDB con su API key');
    final bearer = key.length > 40 && key.contains('.');
    final uri = Uri.https('api.themoviedb.org', '/3$path', {...params, if (!bearer) 'api_key': key});
    final res = await host.http.get(
      uri,
      headers: {'Accept': 'application/json', 'User-Agent': host.userAgent, if (bearer) 'Authorization': 'Bearer $key'},
    );
    if (res.statusCode == 401) throw AddonException('TMDB: API key no válida');
    if (res.statusCode != 200) return const {};
    return asMap(jsonDecode(utf8.decode(res.bodyBytes)));
  }

  Future<String?> _resolveId(SimilarQuery q) async {
    if (q.tmdbId != null) return q.tmdbId;
    if (q.imdbId != null) {
      final f = await _get('/find/${q.imdbId}', {'external_source': 'imdb_id'});
      final l = asList(f[q.series ? 'tv_results' : 'movie_results']);
      if (l.isNotEmpty) return asStr(asMap(l.first)['id']);
    }
    Future<List<dynamic>> run(int? y) async => asList(
      (await _get(q.series ? '/search/tv' : '/search/movie', {
        'query': q.title,
        'language': _lang,
        if (y != null) q.series ? 'first_air_date_year' : 'year': '$y',
      }))['results'],
    );
    var r = await run(q.year);
    if (r.isEmpty && q.year != null) r = await run(null);
    return r.isEmpty ? null : asStr(asMap(r.first)['id']);
  }

  /// TMDB result (movie, tv or person credit) -> SimilarItem.
  static SimilarItem? _item(Map<String, dynamic> m, {bool? series}) {
    final mediaType = asStr(m['media_type']);
    final isTv = series ?? (mediaType == 'tv');
    if (mediaType != null && mediaType != 'tv' && mediaType != 'movie') return null;
    final title = asStr(m[isTv ? 'name' : 'title']);
    if (title == null) return null;
    final date = asStr(m[isTv ? 'first_air_date' : 'release_date']) ?? '';
    return SimilarItem(
      series: isTv,
      tmdbId: asStr(m['id']),
      title: title,
      originalTitle: asStr(m[isTv ? 'original_name' : 'original_title']),
      year: date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null,
      popularity: asDouble(m['popularity']),
    );
  }

  Future<List<SimilarItem>> _discover(bool series, Map<String, String> params, {int pages = 2}) async {
    final out = <SimilarItem>[];
    for (var p = 1; p <= pages; p++) {
      final j = await _get('/discover/${series ? 'tv' : 'movie'}', {'language': _lang, 'page': '$p', ...params});
      out.addAll(asList(j['results']).map((e) => _item(asMap(e), series: series)).whereType<SimilarItem>());
      if (p >= (asInt(j['total_pages']) ?? 1)) break;
    }
    return out;
  }

  /// Everything a person directed/created ([crew]) or acted in.
  Future<List<SimilarItem>> _personCredits(String personId, {required bool crew}) async {
    final j = await _get('/person/$personId/combined_credits', {'language': _lang});
    final list = asList(j[crew ? 'crew' : 'cast']).map(asMap).where((c) {
      if (crew) return const {'Director', 'Creator'}.contains(asStr(c['job']));
      final character = (asStr(c['character']) ?? '').toLowerCase();
      if (character.contains('self') || character.contains('himself') || character.contains('herself')) return false;
      // Skip one-off TV cameos.
      return asStr(c['media_type']) != 'tv' || (asInt(c['episode_count']) ?? 0) >= 3;
    }).toList()..sort((a, b) => (asDouble(b['popularity']) ?? 0).compareTo(asDouble(a['popularity']) ?? 0));
    return list.map(_item).whereType<SimilarItem>().toList();
  }

  @override
  Future<List<SimilarGroup>> similar(SimilarQuery q) async {
    final id = await _resolveId(q);
    if (id == null) return const [];
    final type = q.series ? 'tv' : 'movie';
    final cacheKey = '$type:$id:${settingDefs.map((d) => setting(d.key)).join(',')}';
    final hit = _cache[cacheKey];
    if (hit != null) return hit;

    final d = await _get('/$type/$id', {
      'language': _lang,
      'append_to_response': 'credits,keywords,recommendations,similar',
    });
    if (d.isEmpty) return const [];
    final credits = asMap(d['credits']);
    final genres = asList(d['genres']).map(asMap).toList();
    final keywords = asList(asMap(d['keywords'])[q.series ? 'results' : 'keywords']).map(asMap).toList();
    final rating = asDouble(d['vote_average']);

    final tasks = <Future<SimilarGroup?>>[];
    Future<SimilarGroup?> group(String criterion, String label, Future<List<SimilarItem>> Function() load) async {
      try {
        final items = (await load()).where((i) => !(i.tmdbId == id && i.series == q.series)).toList();
        return items.isEmpty ? null : SimilarGroup(criterion, label, items);
      } catch (_) {
        return null; // one criterion failing does not hide the others
      }
    }

    if (_on('recommended')) {
      tasks.add(
        group('recommended', 'Recomendados', () async {
          final seen = <String>{};
          return [
            for (final src in ['recommendations', 'similar'])
              ...asList(asMap(d[src])['results'])
                  .map((e) => _item(asMap(e), series: q.series))
                  .whereType<SimilarItem>(),
          ].where((i) => seen.add('${i.tmdbId}')).toList();
        }),
      );
    }

    if (_on('director')) {
      final people = q.series
          ? asList(d['created_by']).map(asMap).take(2).toList()
          : asList(credits['crew']).map(asMap).where((c) => asStr(c['job']) == 'Director').take(2).toList();
      for (final p in people) {
        final pid = asStr(p['id']);
        final pname = asStr(p['name']);
        if (pid == null || pname == null) continue;
        tasks.add(
          group('director', q.series ? 'De $pname' : 'Dirigidas por $pname', () => _personCredits(pid, crew: true)),
        );
      }
    }

    if (_on('actors')) {
      final n = (int.tryParse(setting('actorCount')) ?? 3).clamp(1, 6);
      for (final a in asList(credits['cast']).map(asMap).take(n)) {
        final pid = asStr(a['id']);
        final pname = asStr(a['name']);
        if (pid == null || pname == null) continue;
        tasks.add(group('actor', 'Con $pname', () => _personCredits(pid, crew: false)));
      }
    }

    if (_on('company')) {
      for (final c in asList(d['production_companies']).map(asMap).take(2)) {
        final cid = asStr(c['id']);
        final cname = asStr(c['name']);
        if (cid == null || cname == null) continue;
        tasks.add(
          group(
            'company',
            'De $cname',
            () => _discover(q.series, {'with_companies': cid, 'sort_by': 'popularity.desc'}),
          ),
        );
      }
    }

    if (_on('style') && genres.isNotEmpty) {
      final gids = genres.map((g) => asStr(g['id'])).whereType<String>().take(3).join(',');
      final kids = keywords.map((k) => asStr(k['id'])).whereType<String>().take(6).join('|');
      final names = genres.map((g) => asStr(g['name'])).whereType<String>().take(3).join(', ');
      tasks.add(
        group('style', 'Mismo estilo · $names', () async {
          // Same genres and some shared themes; if too narrow, genres only.
          var r = kids.isEmpty
              ? <SimilarItem>[]
              : await _discover(q.series, {'with_genres': gids, 'with_keywords': kids, 'sort_by': 'vote_count.desc'});
          if (r.length < 10) {
            r = [
              ...r,
              ...await _discover(q.series, {'with_genres': gids, 'sort_by': 'vote_count.desc'}),
            ];
          }
          return r;
        }),
      );
    }

    if (_on('rating') && genres.isNotEmpty && rating != null && rating > 0) {
      final g = asStr(genres.first['id'])!;
      final gname = asStr(genres.first['name']) ?? '';
      tasks.add(
        group(
          'rating',
          'Nota parecida · $gname',
          () => _discover(q.series, {
            'with_genres': g,
            'vote_average.gte': (rating - 0.5).toStringAsFixed(1),
            'vote_average.lte': (rating + 0.5).toStringAsFixed(1),
            'vote_count.gte': '300',
            'sort_by': 'popularity.desc',
          }, pages: 3),
        ),
      );
    }

    final groups = (await Future.wait(tasks)).whereType<SimilarGroup>().toList();
    _cache[cacheKey] = groups;
    return groups;
  }
}
