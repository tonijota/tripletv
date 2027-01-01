import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../core/json_utils.dart';
import '../core/vpn.dart';
import 'catalog_store.dart';
import 'epg.dart';
import 'models.dart';

/// What a renewed catalogue has that the previous one had not.
class CatalogNews {
  final int movies;
  final int series;

  /// Series the panel has touched since (usually, new episodes).
  final int updatedSeries;
  const CatalogNews({this.movies = 0, this.series = 0, this.updatedSeries = 0});

  CatalogNews operator +(CatalogNews o) =>
      CatalogNews(movies: movies + o.movies, series: series + o.series, updatedSeries: updatedSeries + o.updatedSeries);
}

class XtreamException implements Exception {
  final String message;

  /// The server could not be reached, or refused this address (as opposed to
  /// an error about the request): another route may work.
  final bool network;
  XtreamException(this.message, {this.network = false});
  @override
  String toString() => message;
}

/// Client for the Xtream Codes `player_api.php` API.
///
/// Catalogue responses (categories, channels, movies, series, details) are
/// kept in memory for the session and on disk in [cacheDir]: a copy younger
/// than [diskFresh] is used without asking the server, and an older one is
/// still used when the server cannot be reached.
class XtreamClient {
  final XtreamProfile profile;
  final String userAgent;
  final Directory? cacheDir;
  final http.Client _http;
  final Map<String, Object> _cache = {};

  static const diskFresh = Duration(hours: 12);

  /// The address in use: the profile's main one or one of its alternatives
  /// (see [findRoute]). Stream URLs are built on it too.
  String get base => _base;
  late String _base;

  /// Called when a different route (address and VPN) starts working, to
  /// remember it for the next start.
  void Function()? onRoute;

  XtreamClient(this.profile, {required this.userAgent, this.cacheDir, http.Client? client, String? initialBase})
    : _http =
          client ??
          // A blocked server never answers the connection: give up on it in
          // seconds (big catalogue downloads keep the long request timeout).
          IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 8)) {
    _base = profile.bases.contains(initialBase) ? initialBase! : profile.base;
  }

  void dispose() => _http.close();

  /// When the server cannot be reached (or refuses this address), another
  /// route is looked for (see [findRoute]) and the request repeated on it.
  Future<List<int>> _fetch(Map<String, String> params) => _onSomeRoute(() => _fetchOnce(params));

  Future<X> _onSomeRoute<X>(Future<X> Function() request) async {
    try {
      return await request();
    } on XtreamException catch (e) {
      if (!e.network) rethrow;
      if (!await findRoute()) throw XtreamException('${e.message}. $lastRouteSummary', network: true);
      return request();
    }
  }

  /// What the last failed route search tried, for the error message.
  String lastRouteSummary = '';

  Future<bool>? _searching;

  /// Looks for a way to reach the list: first its other addresses as things
  /// are, then, if the VPN may be used, every saved VPN with every address
  /// (providers often accept a VPN only on their "VPN" address, and block
  /// some VPNs but not others). The first pair whose login answers stays in
  /// use. Concurrent callers share one search.
  Future<bool> findRoute() => _searching ??= _findRoute().whenComplete(() => _searching = null);

  Future<bool> _findRoute() async {
    final vpn = Vpn.instance;
    final bases = [_base, ...profile.bases.where((b) => b != _base)];
    // 1. Same connection, the other addresses.
    final other = await _firstAnswering(bases.skip(1).toList());
    if (other != null) return _use(other);
    if (!vpn.mayUse) {
      final n = bases.length;
      lastRouteSummary = 'Probadas ${n == 1 ? 'la dirección' : 'sus $n direcciones'}; la VPN está desactivada.';
      return false;
    }
    // 2. Each VPN (the one in use first) with each address.
    final wasActive = vpn.active;
    final first = vpn.current;
    final order = [?first, ...vpn.configs.where((c) => c.id != first?.id)];
    for (final c in order) {
      // The one already up was just tried with every address in step 1.
      if (wasActive && c.id == first?.id) continue;
      if (!await vpn.startOnly(c.id)) continue;
      final b = await _firstAnswering(bases);
      if (b != null) return _use(b);
    }
    // Nothing works: leave the VPN as it was.
    final n = bases.length;
    final tried = vpn.mayUse ? vpn.configs.length : 0;
    lastRouteSummary =
        'Probadas ${n == 1 ? 'la dirección' : 'sus $n direcciones'}'
        '${tried == 0 ? ' sin VPN' : ' sin VPN y con ${tried == 1 ? 'la VPN' : 'las $tried VPN'} guardada${tried == 1 ? '' : 's'}'}.';
    if (first != null && wasActive) {
      await vpn.startOnly(first.id);
    } else {
      await vpn.stop();
    }
    return false;
  }

  /// The first of [bases] (in their order) whose login answers; all are
  /// asked at once so blocked ones cost one timeout, not one each.
  Future<String?> _firstAnswering(List<String> bases) async {
    if (bases.isEmpty) return null;
    final ok = await Future.wait(bases.map(_probe));
    for (var i = 0; i < bases.length; i++) {
      if (ok[i]) return bases[i];
    }
    return null;
  }

  /// Whether the list answers on the address and connection in use.
  Future<bool> routeWorks() => _probe(_base);

  bool _use(String b) {
    _base = b;
    onRoute?.call();
    return true;
  }

  /// Whether the login answers on [b] through the current connection.
  Future<bool> _probe(String b) async {
    final uri = Uri.parse('$b/player_api.php')
        .replace(queryParameters: {'username': profile.username, 'password': profile.password});
    try {
      final res = await _http.get(uri, headers: {'User-Agent': userAgent}).timeout(const Duration(seconds: 12));
      return res.statusCode == 200 && utf8.decode(res.bodyBytes, allowMalformed: true).contains('user_info');
    } catch (_) {
      return false;
    }
  }

  Future<List<int>> _fetchOnce(Map<String, String> params, {String? base}) async {
    final uri = Uri.parse('${base ?? _base}/player_api.php')
        .replace(queryParameters: {'username': profile.username, 'password': profile.password, ...params});
    final http.Response res;
    try {
      res = await _http.get(uri, headers: {'User-Agent': userAgent}).timeout(const Duration(seconds: 40));
    } on TimeoutException {
      throw XtreamException('El servidor no responde', network: true);
    } catch (e) {
      throw XtreamException(describeNetworkError(e), network: true);
    }
    _checkStatus(res.statusCode);
    return res.bodyBytes;
  }

  static void _checkStatus(int status) {
    if (status == 200) return;
    // 403/451: what a provider answers to addresses it blocks (VPN ranges,
    // countries); 502/504: the tunnel could not reach it.
    throw XtreamException(
      status == 403 ? 'Error HTTP 403: el servidor rechaza esta conexión' : 'Error HTTP $status',
      network: const {403, 451, 502, 504}.contains(status),
    );
  }

  /// A big answer straight to [file], never whole in memory. It may take as
  /// long as it needs while data keeps coming.
  Future<void> _fetchToFile(Map<String, String> params, File file) async {
    const patience = Duration(seconds: 40);
    final uri = Uri.parse('$_base/player_api.php')
        .replace(queryParameters: {'username': profile.username, 'password': profile.password, ...params});
    try {
      final res = await _http.send(http.Request('GET', uri)..headers['User-Agent'] = userAgent).timeout(patience);
      if (res.statusCode != 200) {
        res.stream.listen((_) {}).cancel().ignore();
        _checkStatus(res.statusCode);
      }
      await file.parent.create(recursive: true);
      await res.stream.timeout(patience).pipe(file.openWrite());
    } on XtreamException {
      rethrow;
    } on TimeoutException {
      throw XtreamException('El servidor no responde', network: true);
    } on FileSystemException {
      rethrow; // no room for it
    } catch (e) {
      throw XtreamException(describeNetworkError(e), network: true);
    }
  }

  File? _diskFile(Map<String, String> params, {String extension = 'json'}) {
    final dir = cacheDir;
    if (dir == null) return null;
    final name = (params.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
        .map((e) => '${e.key}-${e.value}')
        .join('_')
        .replaceAll(RegExp(r'[^\w\-]'), '_');
    return File('${dir.path}${Platform.pathSeparator}${name.isEmpty ? 'root' : name}.$extension');
  }

  /// Network with a disk copy. A fresh copy is used as it is; an older one is
  /// used too, at once, while a new one downloads in the background for next
  /// time (waiting for tens of MB on every start felt slow); with no copy,
  /// the network.
  Future<List<int>> _fetchCached(Map<String, String> params) async {
    final file = _diskFile(params);
    if (file != null && await file.exists()) {
      try {
        final age = DateTime.now().difference(await file.lastModified());
        final bytes = await file.readAsBytes();
        if (age >= diskFresh) unawaited(_renew(params, file, bytes.length));
        return bytes;
      } catch (_) {}
    }
    return _download(params, file);
  }

  /// Categories and details: the new copy is for the next time it is asked for
  /// (films' details, for the next session: they hardly change).
  Future<void> _renew(Map<String, String> params, File file, int oldLength) async {
    try {
      final bytes = await _download(params, file);
      final action = params['action'];
      if (bytes.length == oldLength || action == null) return;
      final key = action == 'get_series_info'
          ? 'seriesinfo:${params['series_id']}'
          : action.endsWith('_categories')
          ? action
          : null;
      if (key == null) return;
      // The old copy may still be being read: let it finish, then drop it.
      try {
        await _loading[key];
      } catch (_) {}
      await Future<void>.delayed(Duration.zero);
      _cache.remove(key);
    } catch (_) {}
  }

  // --- the full lists (see catalog_store.dart) ------------------------------

  /// Called when a full list renewed in the background differs from the saved
  /// one in use: asking for it again gives the new one.
  void Function()? onFresh;

  /// Renewals wait for each other: three lists at once were too much for
  /// small devices, while the app is being used.
  Future<void> _renewals = Future.value();
  int _renewing = 0;

  /// How long the panel's answer was for each list in use, by action.
  final Map<String, int> _lengths = {};
  bool _renewed = false;

  /// A whole list: the saved copy at once (renewed behind when it is old), or
  /// the panel's.
  Future<List<T>> _fullList<T extends Object>(String kind, String action, ListCodec<T> codec) async {
    final params = {'action': action};
    final file = _diskFile(params, extension: 'bin');
    if (file == null) {
      final bytes = await _fetch(params);
      try {
        return await parseList(Uint8List.fromList(bytes), codec);
      } catch (_) {
        throw XtreamException('Respuesta no válida del servidor');
      }
    }
    await _adoptOldCopy(_diskFile(params)!, file, codec);
    try {
      if (await file.exists()) {
        final age = DateTime.now().difference(await file.lastModified());
        final saved = await readList(file.path, codec);
        _lengths[action] = saved.sourceLength;
        // No connection: the saved copy goes on.
        if (age >= diskFresh) _renewList(kind, params, file, codec, known: saved.sourceLength).ignore();
        return saved.items;
      }
    } catch (_) {
      // Damaged or from another version: download it again.
    }
    return (await _downloadList(params, file, codec))!;
  }

  /// Up to 1.2.0 the panel's answer was saved as it came: turned into the
  /// compact copy once, instead of downloading everything again.
  Future<void> _adoptOldCopy<T>(File old, File file, ListCodec<T> codec) async {
    try {
      if (!await old.exists()) return;
      if (await file.exists()) {
        await old.delete();
      } else {
        await importList(old.path, file.path, codec, date: await old.lastModified());
      }
    } catch (_) {
      await old.delete().then((_) {}, onError: (_) {});
    }
  }

  /// Null when the answer is as long as [known], the one in use: a title added
  /// or gone changes the length, and comparing tens of MB does not pay.
  Future<List<T>?> _downloadList<T>(Map<String, String> params, File file, ListCodec<T> codec, {int? known}) async {
    // Its own name: "Recargar listas" can start one while another goes on.
    final raw = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.raw');
    try {
      await _dropLeftovers(file.parent);
      await _onSomeRoute(() => _fetchToFile(params, raw));
      final action = params['action']!;
      final length = await raw.length();
      // Overloaded panels answer "[]" at times: not worth losing the list.
      if (length < (_lengths[action] ?? 0) ~/ 10) throw XtreamException('El servidor ha enviado la lista casi vacía');
      final items = await importList(raw.path, file.path, codec, known: known);
      _lengths[action] = length;
      return items;
    } on XtreamException {
      rethrow;
    } on FileSystemException {
      // The device is full: the list works this session, without a copy.
      if (known != null) return null;
      final bytes = await _fetch(params);
      try {
        return await parseList(Uint8List.fromList(bytes), codec);
      } catch (_) {
        throw XtreamException('Respuesta no válida del servidor');
      }
    } catch (_) {
      throw XtreamException('Respuesta no válida del servidor');
    } finally {
      if (await raw.exists()) await raw.delete().then((_) {}, onError: (_) {});
    }
  }

  /// Answers left half downloaded when the app was closed.
  Future<void> _dropLeftovers(Directory dir) async {
    if (!await dir.exists()) return;
    await for (final f in dir.list()) {
      if (f is! File || !(f.path.endsWith('.raw') || f.path.endsWith('.part'))) continue;
      try {
        if (DateTime.now().difference(await f.lastModified()).inHours >= 1) await f.delete();
      } catch (_) {}
    }
  }

  /// Resolves to what the new copy brings.
  Future<CatalogNews> _renewList<T extends Object>(
    String kind,
    Map<String, String> params,
    File file,
    ListCodec<T> codec, {
    int? known,
  }) {
    _renewing++;
    final run = _renewals.then((_) async {
      try {
        final items = await _downloadList(params, file, codec, known: known);
        if (items == null) return const CatalogNews();
        // The old copy may still be on its way to memory: after it.
        try {
          await _loading['$kind:null'];
        } catch (_) {}
        await Future<void>.delayed(Duration.zero);
        _renewed = true;
        return _adopt(kind, items);
      } finally {
        // Told once, when all are in: the search indexes are built again then.
        if (--_renewing == 0 && _renewed) {
          _renewed = false;
          onFresh?.call();
        }
      }
    });
    _renewals = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Puts a renewed list in use, and tells what it has that the old one had
  /// not.
  CatalogNews _adopt(String kind, List<Object> items) {
    final old = _cache['$kind:null'];
    _cache.removeWhere((k, _) => k.startsWith('$kind:'));
    _cache['$kind:null'] = items;
    if (items is List<VodItem> && old is List<VodItem>) {
      final had = {for (final m in old) m.id};
      return CatalogNews(movies: items.where((m) => !had.contains(m.id)).length);
    }
    if (items is List<SeriesItem> && old is List<SeriesItem>) {
      final had = {for (final s in old) s.id: s.added};
      var fresh = 0;
      final changed = <int>[];
      for (final s in items) {
        if (!had.containsKey(s.id)) {
          fresh++;
        } else if (s.added != had[s.id]) {
          changed.add(s.id);
        }
      }
      _forgetSeriesInfo(changed).ignore();
      return CatalogNews(series: fresh, updatedSeries: changed.length);
    }
    return const CatalogNews();
  }

  /// The panel has touched these series (new episodes): their saved episode
  /// lists are out of date.
  Future<void> _forgetSeriesInfo(List<int> ids) async {
    for (final id in ids) {
      _cache.remove('seriesinfo:$id');
    }
    for (final id in ids) {
      await _diskFile(_seriesInfoParams(id))?.delete().then((_) {}, onError: (_) {});
    }
  }

  /// Renews films and series (and their categories) when their copy is older
  /// than [olderThan]; the channels, if in use, at their usual pace. Only
  /// one at a time goes on in the background: the lists in use stay until the
  /// new ones are whole. With [whole], an answer as long as the one in use is
  /// taken as new too.
  Future<CatalogNews> renewCatalog({Duration olderThan = Duration.zero, bool whole = false}) async {
    // The saved lists first: they tell what is new.
    await Future.wait([vodItems(null), seriesItems(null)]);
    await _renewals; // loading an old copy renews it
    final vod = await _olderThan('get_vod_streams', olderThan);
    final series = await _olderThan('get_series', olderThan);
    if (vod == null && series == null) return const CatalogNews();
    // Before the lists: the filters need the names of new categories.
    if (vod != null) await _renewCategories('get_vod_categories');
    if (series != null) await _renewCategories('get_series_categories');

    Future<CatalogNews> renew<T extends Object>(String kind, String action, File file, ListCodec<T> codec) =>
        _renewList(kind, {'action': action}, file, codec, known: whole ? null : _lengths[action]);
    final live = _cache.containsKey('live:null') ? await _olderThan('get_live_streams', diskFresh) : null;
    // All asked for at once, so that [onFresh] is called once.
    if (live != null) renew('live', 'get_live_streams', live, liveCodec).ignore();
    final news = await Future.wait([
      if (vod != null) renew('vod', 'get_vod_streams', vod, vodCodec),
      if (series != null) renew('series', 'get_series', series, seriesCodec),
    ]);
    return news.fold<CatalogNews>(const CatalogNews(), (a, b) => a + b);
  }

  /// The saved copy of a whole list, when it is that old.
  Future<File?> _olderThan(String action, Duration age) async {
    final file = _diskFile({'action': action}, extension: 'bin');
    if (file == null || !await file.exists()) return null;
    return DateTime.now().difference(await file.lastModified()) >= age ? file : null;
  }

  Future<void> _renewCategories(String action) async {
    final params = {'action': action};
    final bytes = await _fetch(params);
    final List<Category> cats;
    try {
      cats = _decodeItems(bytes, Category.fromJson);
    } catch (_) {
      throw XtreamException('Respuesta no válida del servidor');
    }
    if (cats.isEmpty) return; // a hiccup of the panel: the known ones go on
    await _save(bytes, _diskFile(params));
    _cache[action] = cats;
  }

  Future<List<int>> _download(Map<String, String> params, File? file) async {
    final bytes = await _fetch(params);
    await _save(bytes, file);
    return bytes;
  }

  static Future<void> _save(List<int> bytes, File? file) async {
    if (file != null) {
      try {
        await file.parent.create(recursive: true);
        // Whole or nothing: a half-written copy must never be read.
        final tmp = File('${file.path}.part');
        await tmp.writeAsBytes(bytes, flush: true);
        await tmp.rename(file.path);
      } catch (_) {}
    }
  }

  dynamic _decode(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      throw XtreamException('Respuesta no válida del servidor');
    }
  }

  Future<dynamic> _get(Map<String, String> params, {bool cache = false}) async =>
      _decode(cache ? await _fetchCached(params) : await _fetch(params));

  Future<List<T>> _getList<T>(Map<String, String> params, T Function(Map<String, dynamic>) parse) async {
    final bytes = await _fetchCached(params);
    try {
      return _decodeItems(bytes, parse);
    } catch (_) {
      throw XtreamException('Respuesta no válida del servidor');
    }
  }

  static List<T> _decodeItems<T>(List<int> bytes, T Function(Map<String, dynamic>) parse) =>
      asList(jsonDecode(utf8.decode(bytes, allowMalformed: true))).map((e) => parse(asMap(e))).toList();

  /// One category, asked for on its own while the full list is not loaded.
  Future<List<T>> _categoryList<T>(Map<String, String> params, ListCodec<T> codec) async {
    final bytes = await _fetchCached(params);
    try {
      // Big ones in the background, so the UI does not freeze.
      return bytes.length < 64 * 1024
          ? _decodeItems(bytes, codec.parse)
          : await parseList(Uint8List.fromList(bytes), codec);
    } catch (_) {
      throw XtreamException('Respuesta no válida del servidor');
    }
  }

  /// Loads in progress: asked for twice at once (the home rows, the search
  /// index and the guide all want the full lists at start), it downloads once.
  final Map<String, Future<Object>> _loading = {};

  Future<T> _cached<T extends Object>(String key, Future<T> Function() load) async {
    final hit = _cache[key];
    if (hit is T) return hit;
    final pending = _loading[key];
    if (pending != null) return await pending as T;
    final future = load();
    _loading[key] = future;
    try {
      final v = await future;
      _cache[key] = v;
      return v;
    } finally {
      _loading.remove(key);
    }
  }

  /// One category's items, out of the full list when it is already loaded
  /// (the search index loads it): no request, and the grid fills at once.
  Future<List<X>> _inCategory<X extends Object>(
    String kind,
    String? categoryId,
    String? Function(X) categoryOf,
    Future<List<X>> Function() load,
  ) {
    final all = _cache['$kind:null'];
    if (categoryId != null && all is List<X>) {
      return _cached(
        '$kind:$categoryId',
        () async => [
          for (final x in all)
            if (categoryOf(x) == categoryId) x,
        ],
      );
    }
    return _cached('$kind:$categoryId', load);
  }

  /// Forgets the catalogue (memory and disk): the next requests go to the server.
  Future<void> clearCache() async {
    _cache.clear();
    _lengths.clear();
    final dir = cacheDir;
    if (dir != null && await dir.exists()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// When the saved films and series were downloaded, the older of both (null
  /// if never).
  Future<DateTime?> catalogDate() async {
    DateTime? oldest;
    for (final action in const ['get_vod_streams', 'get_series']) {
      final f = _diskFile({'action': action}, extension: 'bin');
      if (f == null || !await f.exists()) continue;
      final d = await f.lastModified();
      if (oldest == null || d.isBefore(oldest)) oldest = d;
    }
    return oldest;
  }

  /// Validates the credentials. Returns `user_info`.
  Future<Map<String, dynamic>> authenticate() async {
    final j = asMap(await _get({}));
    final user = asMap(j['user_info']);
    // The login answer has the server clock: no separate request for the
    // guide's time zone (that one failed on some mirrors and blocked the guide).
    final offset = utcOffsetOf(asMap(j['server_info']));
    if (offset != null) _offset = Future.value(offset);
    if (asInt(user['auth']) != 1) {
      throw XtreamException('Usuario o contraseña incorrectos');
    }
    final status = asStr(user['status']);
    if (status != null && status.toLowerCase() != 'active') {
      throw XtreamException('Cuenta no activa ($status)');
    }
    return user;
  }

  Future<List<Category>> _categories(String action) =>
      _cached(action, () => _getList({'action': action}, Category.fromJson));

  Future<List<Category>> liveCategories() => _categories('get_live_categories');
  Future<List<Category>> vodCategories() => _categories('get_vod_categories');
  Future<List<Category>> seriesCategories() => _categories('get_series_categories');

  Map<String, String> _cat(String action, String categoryId) => {'action': action, 'category_id': categoryId};

  Future<List<LiveChannel>> liveChannels(String? categoryId) => _inCategory(
    'live',
    categoryId,
    (LiveChannel c) => c.categoryId,
    () => categoryId == null
        ? _fullList('live', 'get_live_streams', liveCodec)
        : _categoryList(_cat('get_live_streams', categoryId), liveCodec),
  );

  Future<List<VodItem>> vodItems(String? categoryId) => _inCategory(
    'vod',
    categoryId,
    (VodItem m) => m.categoryId,
    () => categoryId == null
        ? _fullList('vod', 'get_vod_streams', vodCodec)
        : _categoryList(_cat('get_vod_streams', categoryId), vodCodec),
  );

  Future<List<SeriesItem>> seriesItems(String? categoryId) => _inCategory(
    'series',
    categoryId,
    (SeriesItem s) => s.categoryId,
    () => categoryId == null
        ? _fullList('series', 'get_series', seriesCodec)
        : _categoryList(_cat('get_series', categoryId), seriesCodec),
  );

  Future<VodInfo> vodInfo(VodItem item) => _cached('vodinfo:${item.id}', () async {
    final j = await _get({'action': 'get_vod_info', 'vod_id': '${item.id}'}, cache: true);
    return VodInfo.fromJson(asMap(j), item);
  });

  static Map<String, String> _seriesInfoParams(int id) => {'action': 'get_series_info', 'series_id': '$id'};

  Future<SeriesInfo> seriesInfo(SeriesItem item) => _cached('seriesinfo:${item.id}', () async {
    final j = await _get(_seriesInfoParams(item.id), cache: true);
    return SeriesInfo.fromJson(asMap(j), item);
  });

  // --- EPG (never cached on disk: it changes all the time) -------------------

  /// Current and next programmes of a channel.
  Future<List<EpgProgram>> shortEpg(int streamId, {int limit = 4}) async {
    // Both at once: the clock (usually known already) never delays the listing.
    final (offset, j) = await (
      serverUtcOffset(),
      _getGuide({'action': 'get_short_epg', 'stream_id': '$streamId', 'limit': '$limit'}),
    ).wait;
    return EpgProgram.listFrom(asMap(j)['epg_listings'], serverOffset: offset);
  }

  /// The whole programme listing the panel has for a channel (usually a few days).
  Future<List<EpgProgram>> fullEpg(int streamId) async {
    final (offset, j) = await (
      serverUtcOffset(),
      _getGuide({'action': 'get_simple_data_table', 'stream_id': '$streamId'}),
    ).wait;
    return EpgProgram.listFrom(asMap(j)['epg_listings'], serverOffset: offset);
  }

  /// The address that answers the guide, when the one in use does not.
  String? _guideBase;
  Future<String?>? _guideSearch;
  DateTime? _guideSearchFailed;

  /// Guide requests: some mirrors serve the lists and the streams but answer
  /// the guide with an error (HTTP 500), so every channel showed no guide.
  /// Then the panel's other addresses are asked and the first that answers
  /// the guide is kept for it.
  Future<dynamic> _getGuide(Map<String, String> params) async {
    final known = _guideBase;
    if (known != null) {
      try {
        return _decode(await _fetchOnce(params, base: known));
      } on XtreamException {
        _guideBase = null;
      }
    }
    try {
      return _decode(await _fetchOnce(params));
    } on XtreamException {
      final failedAt = _guideSearchFailed;
      if (profile.bases.length < 2 || (failedAt != null && DateTime.now().difference(failedAt).inMinutes < 10)) {
        rethrow;
      }
      final other = await (_guideSearch ??= _findGuideBase(params).whenComplete(() => _guideSearch = null));
      if (other == null) rethrow;
      return _decode(await _fetchOnce(params, base: other));
    }
  }

  Future<String?> _findGuideBase(Map<String, String> params) async {
    for (final b in profile.bases.where((b) => b != _base)) {
      try {
        final j = _decode(await _fetchOnce(params, base: b));
        if (j is Map && j.containsKey('epg_listings')) return _guideBase = b;
      } catch (_) {}
    }
    // None answers: not asked again on every channel for a while.
    _guideSearchFailed = DateTime.now();
    return null;
  }

  Future<Duration?>? _offset;

  /// The server clock's offset from UTC (its `time_now` against its
  /// `timestamp_now`). Guide times are written in the server's time zone;
  /// some panels get the unix timestamps next to them wrong by that offset.
  Future<Duration?> serverUtcOffset() => _offset ??= () async {
    // Some mirrors answer every action but the bare login (HTTP 404): ask
    // the others of the same panel, which share its clock.
    for (final b in [_base, ...profile.bases.where((b) => b != _base)]) {
      try {
        final uri = Uri.parse('$b/player_api.php')
            .replace(queryParameters: {'username': profile.username, 'password': profile.password});
        final res = await _http.get(uri, headers: {'User-Agent': userAgent}).timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) continue;
        final o = utcOffsetOf(asMap(asMap(jsonDecode(utf8.decode(res.bodyBytes)))['server_info']));
        if (o != null) return o;
      } catch (_) {}
    }
    // Unknown: the guide uses the listings' timestamps. Asked again in ten
    // minutes, not on every listing (each one waited for every mirror).
    Timer(const Duration(minutes: 10), () => _offset = null);
    return null;
  }();

  /// From a `server_info` map; null when it lacks the clock fields.
  static Duration? utcOffsetOf(Map<String, dynamic> info) {
    final local = DateTime.tryParse('${asStr(info['time_now'])?.replaceFirst(' ', 'T')}Z');
    final ts = asInt(info['timestamp_now']);
    if (local == null || ts == null || ts <= 0) return null;
    final minutes = local.difference(DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true)).inMinutes;
    // Clocks drift a little: round to the quarter hour.
    final q = (minutes / 15).round() * 15;
    return q.abs() > 14 * 60 ? null : Duration(minutes: q);
  }

  String get _auth => '${Uri.encodeComponent(profile.username)}/${Uri.encodeComponent(profile.password)}';

  /// HTTP status of a stream of this list, asking for its first byte only
  /// (null if it does not answer). Says why mpv could not open it.
  Future<int?> streamStatus(String url) async {
    try {
      final req = http.Request('GET', Uri.parse(url))
        ..headers.addAll({'User-Agent': userAgent, 'Range': 'bytes=0-0'})
        ..followRedirects = true;
      final res = await _http.send(req).timeout(const Duration(seconds: 8));
      res.stream.listen((_) {}).cancel();
      return res.statusCode;
    } catch (_) {
      return null;
    }
  }

  /// Statuses panels give when the account's simultaneous connections are in
  /// use (another device watching).
  static bool isConnectionLimit(int? status) => const {429, 456, 458, 460}.contains(status);

  static final _ownUrl = RegExp(r'^https?://[^/]+/(live|movie|series)/[^/]+/[^/]+/(([^/?.]+)\.[^/?]+)$');

  /// A stream address saved earlier (history) for the item [itemId], with the
  /// server, user and password of now: they change when a subscription is
  /// renewed as another account. Anything else is left as it is.
  String currentUrl(String itemId, String url) {
    final m = _ownUrl.firstMatch(url);
    if (m == null || itemId.length < 3 || itemId.substring(2) != m[3]) return url;
    return '$_base/${m[1]}/$_auth/${m[2]}';
  }

  String liveUrl(LiveChannel c, {String format = 'ts'}) => '$_base/live/$_auth/${c.id}.$format';

  String movieUrl(int streamId, String ext) => '$_base/movie/$_auth/$streamId.$ext';

  String episodeUrl(Episode e) => '$_base/series/$_auth/${e.id}.${e.extension}';
}

/// A connection error in words, without the URL: it carries the username and
/// password, and the message is shown on screen.
String describeNetworkError(Object e) {
  final t = '$e';
  if (t.contains('timed out') || e is TimeoutException) return 'El servidor no responde (¿lo bloquea tu operador?)';
  if (t.contains('Failed host lookup') || t.contains('No address associated'))
    return 'No se encuentra el servidor (DNS)';
  if (t.contains('Connection refused')) return 'El servidor rechaza la conexión';
  if (t.contains('Connection reset') || t.contains('Connection closed')) return 'El servidor cortó la conexión';
  if (t.contains('Network is unreachable')) return 'Sin conexión a internet';
  if (t.contains('Handshake') || t.contains('CERTIFICATE')) return 'Error de seguridad (certificado) con el servidor';
  return 'No se pudo conectar con el servidor';
}
