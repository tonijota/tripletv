import 'dart:convert';

import '../../core/json_utils.dart';
import '../../core/lang.dart';
import '../../state/app_state.dart' show kAppName, kAppVersion;
import '../addon.dart';

/// Built-in addon for the OpenSubtitles.com REST API (v1).
///
/// Needs an API key (free, created at opensubtitles.com > profile > API
/// consumers). Logging in with a user account raises the daily download quota.
class OpenSubtitlesAddon extends Addon implements SubtitleProvider, IdResolver {
  @override
  String get id => 'builtin.opensubtitles';
  @override
  String get name => 'OpenSubtitles';
  @override
  String get description => 'Busca y descarga subtítulos de opensubtitles.com';
  @override
  String get version => '1.0.0';
  @override
  bool get builtin => true;

  @override
  List<AddonSettingDef> get settingDefs => const [
    AddonSettingDef('apiKey', 'API key', help: 'Créala gratis en opensubtitles.com > Perfil > API consumers'),
    AddonSettingDef('username', 'Usuario (opcional)', help: 'Con cuenta tienes más descargas al día'),
    AddonSettingDef('password', 'Contraseña (opcional)', type: AddonSettingType.password),
    AddonSettingDef(
      'hearingImpaired',
      'Incluir subtítulos para sordos',
      type: AddonSettingType.toggle,
      defaultValue: 'true',
    ),
    AddonSettingDef(
      'machineTranslated',
      'Incluir traducciones automáticas',
      type: AddonSettingType.toggle,
      defaultValue: 'false',
    ),
  ];

  static const _defaultBase = 'https://api.opensubtitles.com/api/v1';
  String _base = _defaultBase;
  String? _token;
  DateTime? _tokenAt;

  @override
  void onSettingsChanged() {
    _token = null;
    _base = _defaultBase;
  }

  String get _apiKey {
    final k = setting('apiKey').trim();
    if (k.isEmpty) {
      throw AddonException('OpenSubtitles: falta la API key (Addons > OpenSubtitles > Ajustes)');
    }
    return k;
  }

  Map<String, String> _headers({bool json = false}) => {
    'Api-Key': _apiKey,
    // The API rejects anything but "AppName vVersion".
    'User-Agent': '$kAppName v$kAppVersion',
    'Accept': 'application/json',
    if (json) 'Content-Type': 'application/json',
    if (_token != null) 'Authorization': 'Bearer $_token',
  };

  Future<void> _ensureLogin() async {
    final user = setting('username').trim();
    final pass = setting('password');
    if (user.isEmpty || pass.isEmpty) return;
    if (_token != null && DateTime.now().difference(_tokenAt!) < const Duration(hours: 12)) return;
    final res = await host.http.post(
      Uri.parse('$_defaultBase/login'),
      headers: _headers(json: true),
      body: jsonEncode({'username': user, 'password': pass}),
    );
    if (res.statusCode != 200) {
      throw AddonException('OpenSubtitles: no se pudo iniciar sesión (${res.statusCode})');
    }
    final j = asMap(jsonDecode(res.body));
    _token = asStr(j['token']);
    _tokenAt = DateTime.now();
    final b = asStr(j['base_url']);
    if (b != null) _base = 'https://${b.replaceFirst(RegExp('^https?://'), '')}/api/v1';
  }

  Future<dynamic> _getJson(String path, Map<String, String> params) async {
    // The API asks for alphabetically sorted, lower-case parameters
    // (it redirects otherwise).
    final sorted = Map.fromEntries(params.entries.toList()..sort((a, b) => a.key.compareTo(b.key)));
    final uri = Uri.parse('$_base$path').replace(queryParameters: sorted);
    final res = await host.http.get(uri, headers: _headers());
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw AddonException('OpenSubtitles: API key no válida');
    }
    if (res.statusCode == 429) throw AddonException('OpenSubtitles: demasiadas peticiones, espera un poco');
    if (res.statusCode != 200) throw AddonException('OpenSubtitles: error ${res.statusCode}');
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  @override
  bool supports(ContentInfo content) => content.kind != ContentKind.live || content.title.isNotEmpty;

  String _osLang(String code) {
    final l = findLang(code);
    if (l == null) return code.toLowerCase();
    // OpenSubtitles uses "pt-pt", "pt-br", "zh-cn" and 2-letter codes otherwise.
    return l.code1.toLowerCase();
  }

  @override
  Future<List<SubtitleResult>> searchSubtitles(SubtitleQuery query) async {
    await _ensureLogin();
    final c = query.content;
    final p = <String, String>{
      'languages': (query.languages.map(_osLang).toSet().toList()..sort()).join(','),
      if (setting('hearingImpaired') != 'true') 'hearing_impaired': 'exclude',
      if (setting('machineTranslated') != 'true') 'machine_translated': 'exclude',
    };
    if (c.fileHash != null) p['moviehash'] = c.fileHash!;

    final imdbNum = c.imdbId?.replaceFirst('tt', '').replaceFirst(RegExp('^0+'), '');
    if (c.kind == ContentKind.episode) {
      if (c.tmdbId != null) {
        p['parent_tmdb_id'] = c.tmdbId!;
      } else if (imdbNum != null) {
        p['parent_imdb_id'] = imdbNum;
      } else {
        p['query'] = c.title.toLowerCase();
      }
      if (c.season != null) p['season_number'] = '${c.season}';
      if (c.episode != null) p['episode_number'] = '${c.episode}';
    } else {
      if (c.tmdbId != null) {
        p['tmdb_id'] = c.tmdbId!;
      } else if (imdbNum != null) {
        p['imdb_id'] = imdbNum;
      } else {
        p['query'] = c.title.toLowerCase();
        if (c.year != null) p['year'] = '${c.year}';
      }
    }

    var data = asList(asMap(await _getJson('/subtitles', p))['data']);
    // A wrong TMDB id from the panel gives nothing: retry by title.
    if (data.isEmpty && !p.containsKey('query') && c.title.isNotEmpty) {
      p
        ..remove('tmdb_id')
        ..remove('imdb_id')
        ..remove('parent_tmdb_id')
        ..remove('parent_imdb_id')
        ..['query'] = c.title.toLowerCase();
      if (c.kind == ContentKind.movie && c.year != null) p['year'] = '${c.year}';
      data = asList(asMap(await _getJson('/subtitles', p))['data']);
    }

    final out = <SubtitleResult>[];
    for (final item in data) {
      final a = asMap(asMap(item)['attributes']);
      final files = asList(a['files']);
      if (files.isEmpty) continue;
      final f = asMap(files.first);
      final fileId = asStr(f['file_id']);
      if (fileId == null) continue;
      final lang = asStr(a['language']) ?? '';
      out.add(
        SubtitleResult(
          addonId: id,
          addonName: name,
          ref: fileId,
          language: findLang(lang)?.code1 ?? lang,
          name: asStr(a['release']) ?? asStr(f['file_name']) ?? 'Subtítulo',
          downloads: asInt(a['download_count']),
          hashMatch: a['moviehash_match'] == true,
          hearingImpaired: a['hearing_impaired'] == true,
        ),
      );
    }
    return out;
  }

  @override
  Future<SubtitleFile> downloadSubtitle(SubtitleResult result) async {
    await _ensureLogin();
    final res = await host.http.post(
      Uri.parse('$_base/download'),
      headers: _headers(json: true),
      body: jsonEncode({'file_id': int.tryParse(result.ref) ?? result.ref}),
    );
    if (res.statusCode == 406 || res.statusCode == 429) {
      throw AddonException('OpenSubtitles: has alcanzado el límite de descargas de hoy');
    }
    if (res.statusCode != 200) throw AddonException('OpenSubtitles: error de descarga ${res.statusCode}');
    final j = asMap(jsonDecode(res.body));
    final link = asStr(j['link']);
    if (link == null) throw AddonException('OpenSubtitles: respuesta sin enlace');
    final file = await host.http.get(Uri.parse(link), headers: {'User-Agent': '$kAppName v$kAppVersion'});
    if (file.statusCode != 200) throw AddonException('OpenSubtitles: error ${file.statusCode}');
    return SubtitleFile(file.bodyBytes, asStr(j['file_name']) ?? '${result.ref}.srt');
  }

  @override
  Future<String?> imdbFromTmdb(String tmdbId, {required bool series}) async {
    final j = await _getJson('/features', {'tmdb_id': tmdbId, 'type': series ? 'tvshow' : 'movie'});
    for (final item in asList(asMap(j)['data'])) {
      final a = asMap(asMap(item)['attributes']);
      final imdb = asInt(a['imdb_id']);
      if (imdb != null && imdb > 0) return 'tt${imdb.toString().padLeft(7, '0')}';
    }
    return null;
  }
}
