import 'dart:convert';

import '../../core/json_utils.dart';
import '../../core/lang.dart';
import '../addon.dart';

/// SubDL (subdl.com): large catalogue, good for Spanish series subtitles.
/// Downloads are zip files; [AddonManager.download] extracts them.
class SubDlAddon extends Addon implements SubtitleProvider {
  @override
  String get id => 'builtin.subdl';
  @override
  String get name => 'SubDL';
  @override
  String get description => 'Subtítulos de subdl.com';
  @override
  String get version => '1.0.0';
  @override
  bool get builtin => true;

  @override
  List<AddonSettingDef> get settingDefs => const [
    AddonSettingDef('apiKey', 'API key de SubDL', help: 'Gratis en subdl.com > Panel > API'),
  ];

  /// SubDL language codes.
  static String _code(String lang) {
    final l = findLang(lang)?.code1 ?? lang;
    return switch (l) {
      'pt-BR' => 'BR_PT',
      'pt-PT' => 'PT',
      'zh-CN' => 'ZH',
      _ => l.split('-').first.toUpperCase(),
    };
  }

  static String _fromCode(String code) => switch (code.toUpperCase()) {
    'BR_PT' => 'pt-BR',
    'PT' => 'pt-PT',
    'ZH' || 'ZH_BG' => 'zh-CN',
    _ => findLang(code.toLowerCase())?.code1 ?? code.toLowerCase(),
  };

  @override
  bool supports(ContentInfo content) => content.kind != ContentKind.live;

  @override
  Future<List<SubtitleResult>> searchSubtitles(SubtitleQuery q) async {
    final key = setting('apiKey').trim();
    if (key.isEmpty) throw AddonException('SubDL: falta la API key');
    final c = q.content;
    final params = <String, String>{
      'api_key': key,
      'type': c.kind == ContentKind.episode ? 'tv' : 'movie',
      'languages': q.languages.map(_code).toSet().join(','),
      'subs_per_page': '30',
      if (c.imdbId != null)
        'imdb_id': c.imdbId!
      else if (c.tmdbId != null)
        'tmdb_id': c.tmdbId!
      else
        'film_name': c.title,
      if (c.imdbId == null && c.tmdbId == null && c.year != null) 'year': '${c.year}',
      if (c.kind == ContentKind.episode && c.season != null) 'season_number': '${c.season}',
      if (c.kind == ContentKind.episode && c.episode != null) 'episode_number': '${c.episode}',
      if (c.fileName != null) 'file_name': c.fileName!,
    };
    final res = await host.http.get(
      Uri.https('api.subdl.com', '/api/v1/subtitles', params),
      headers: {'User-Agent': host.userAgent},
    );
    if (res.statusCode == 429) throw AddonException('SubDL: demasiadas peticiones');
    if (res.statusCode != 200) throw AddonException('SubDL: error ${res.statusCode}');
    final j = asMap(jsonDecode(utf8.decode(res.bodyBytes)));
    if (j['status'] == false) {
      final err = asStr(j['error']) ?? '';
      if (err.toLowerCase().contains('api')) throw AddonException('SubDL: $err');
      return const [];
    }
    return [
      for (final s in asList(j['subtitles']).map(asMap))
        if (asStr(s['url']) != null)
          SubtitleResult(
            addonId: id,
            addonName: name,
            ref: asStr(s['url'])!,
            language: _fromCode(asStr(s['language']) ?? asStr(s['lang']) ?? ''),
            name: asStr(s['release_name']) ?? asStr(s['name']) ?? 'SubDL',
            hearingImpaired: s['hi'] == true,
          ),
    ];
  }

  @override
  Future<SubtitleFile> downloadSubtitle(SubtitleResult r) async {
    final url = r.ref.startsWith('http') ? r.ref : 'https://dl.subdl.com${r.ref.startsWith('/') ? '' : '/'}${r.ref}';
    final res = await host.http.get(Uri.parse(url), headers: {'User-Agent': host.userAgent});
    if (res.statusCode != 200) throw AddonException('SubDL: error de descarga ${res.statusCode}');
    return SubtitleFile(res.bodyBytes, Uri.parse(url).pathSegments.lastOrNull ?? 'subdl.zip');
  }
}
