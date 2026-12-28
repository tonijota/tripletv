import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../addons/addon.dart';
import '../addons/addon_manager.dart';
import '../core/text_norm.dart';
import '../core/title_utils.dart';
import '../xtream/models.dart';
import 'app_state.dart';
import 'catalog_index.dart';

/// The release calendar against the user's list.
class ReleaseMatches {
  /// Films out lately (or about to be) that the list got lately, the most
  /// awaited first.
  final List<VodItem> movies;

  /// Series that began lately.
  final List<SeriesItem> newSeries;

  /// Series with an episode this week that the provider has just updated.
  final List<SeriesItem> episodes;

  /// Not in the list yet, soonest first.
  final List<ReleaseTitle> upcoming;

  /// Every copy of those titles, for the label on their cards.
  final Set<int> movieIds;
  final Map<int, String> seriesLabels;

  const ReleaseMatches({
    this.movies = const [],
    this.newSeries = const [],
    this.episodes = const [],
    this.upcoming = const [],
    this.movieIds = const {},
    this.seriesLabels = const {},
  });
}

/// A title the user was waiting for that is now in the list.
class Arrival {
  final ReleaseTitle title;
  final VodItem? movie;
  final SeriesItem? series;
  const Arrival(this.title, {this.movie, this.series});
}

/// "Estrenos": crosses TMDB's calendar (asked once a day) with the list, and
/// tells when a title marked with "Avísame" arrives. It looks when the app
/// starts and when the list is renewed: closed, it tells nothing.
class Releases extends ChangeNotifier {
  final SharedPreferences prefs;
  final AddonManager addons;
  final AppState app;
  final CatalogIndex index;

  Releases(this.prefs, this.addons, this.app, this.index) {
    prefs.remove('releases').ignore();
    _load();
    index.addListener(_schedule);
    addons.addListener(_onAddons);
  }

  // '.2': with each title's language ('releases', up to 1.3.0, had none).
  static const _key = 'releases.2';
  static const _followKey = 'releases.follow';
  static const _maxAge = Duration(hours: 24);

  ReleaseLists? _lists;
  DateTime? _at;
  String? _locale;
  DateTime? _failedAt;

  ReleaseMatches matches = const ReleaseMatches();

  /// Whether TMDB's calendar is in use (else Inicio goes by the year).
  bool get available => _lists != null && addons.releaseProvider != null;

  /// Shows the notice; false when now is a bad time (something is playing).
  bool Function(List<Arrival>)? onArrived;

  String? _profile;
  void setProfile(String? id) {
    if (id == _profile) return;
    _profile = id;
    matches = const ReleaseMatches();
    _arrived = const [];
    _retry?.cancel();
    notifyListeners();
  }

  // --- "Avísame" -------------------------------------------------------------

  final List<(String profile, ReleaseTitle title)> _follow = [];

  /// The titles waited for in this list, soonest first.
  List<ReleaseTitle> get followed => [
    for (final (p, t) in _follow)
      if (p == _profile) t,
  ]..sort((a, b) => (a.date ?? DateTime(9999)).compareTo(b.date ?? DateTime(9999)));

  bool isFollowed(ReleaseTitle t) => _follow.any((f) => f.$1 == _profile && f.$2.key == t.key);

  void toggleFollow(ReleaseTitle t) {
    final p = _profile;
    if (p == null) return;
    if (isFollowed(t)) {
      _follow.removeWhere((f) => f.$1 == p && f.$2.key == t.key);
    } else {
      _follow.add((p, t));
    }
    _saveFollow();
    notifyListeners();
  }

  void _saveFollow() => prefs.setString(
    _followKey,
    jsonEncode([
      for (final (p, t) in _follow) {'profile': p, 'title': t.toJson()},
    ]),
  );

  // --- loading ---------------------------------------------------------------

  void _load() {
    try {
      final j = jsonDecode(prefs.getString(_key) ?? 'null');
      if (j is Map<String, dynamic>) {
        final at = DateTime.fromMillisecondsSinceEpoch(j['at'] as int);
        _lists = ReleaseLists.fromJson(j);
        _at = at;
        _locale = j['locale'] as String?;
      }
    } catch (_) {}
    try {
      for (final f in jsonDecode(prefs.getString(_followKey) ?? '[]') as List) {
        final t = ReleaseTitle.fromJson((f as Map)['title']);
        if (t != null) _follow.add((f['profile'] as String, t));
      }
    } catch (_) {}
  }

  String? _provider;
  void _onAddons() {
    final now = addons.releaseProvider?.releasesLocale;
    if (now == _provider) return;
    _provider = now;
    _failedAt = null;
    _schedule();
  }

  Timer? _timer;
  void _schedule() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 500), () => unawaited(update()));
  }

  int _run = 0;

  /// Matches the calendar with the list; downloads it first when it is a day old.
  Future<void> update() async {
    final run = ++_run;
    final client = app.client;
    if (client == null) return;
    bool current() => run == _run && identical(app.client, client);
    try {
      final movies = await index.movies();
      final series = await index.series();
      if (!current()) return;
      _match(movies, series);
      if (await _refresh() && current()) _match(movies, series);
    } catch (_) {
      // No catalogue: Inicio already says so.
    }
  }

  /// True when new lists came.
  Future<bool> _refresh() async {
    final p = addons.releaseProvider;
    if (p == null) return false;
    final locale = _provider = p.releasesLocale;
    final now = DateTime.now();
    if (_lists != null && _locale == locale && now.difference(_at!) < _maxAge) return false;
    if (_failedAt != null && now.difference(_failedAt!) < const Duration(minutes: 30)) return false;
    try {
      final lists = await p.releases(now);
      if (lists.titles.isEmpty && lists.airing.isEmpty) return false;
      _lists = lists;
      _at = now;
      _locale = locale;
      await prefs.setString(_key, jsonEncode({...lists.toJson(), 'at': now.millisecondsSinceEpoch, 'locale': locale}));
      return true;
    } catch (_) {
      _failedAt = now;
      return false;
    }
  }

  void _match(IndexedCatalog<VodItem> movies, IndexedCatalog<SeriesItem> series) {
    final lists = _lists;
    final now = DateTime.now();
    final language = _locale ?? 'es';
    matches = lists == null || addons.releaseProvider == null
        ? const ReleaseMatches()
        : matchReleases(
            lists,
            movies,
            series,
            now,
            language: language,
            hides: (t) => index.filter.hidesLanguage(t.language),
          );
    _arrived = arrivals(followed, movies, series, now, language: language);
    notifyListeners();
    _tell();
  }

  List<Arrival> _arrived = const [];
  Timer? _retry;

  void _tell() {
    _retry?.cancel();
    // Those no longer waited for (removed meanwhile) are left out.
    _arrived = _arrived.where((a) => isFollowed(a.title)).toList();
    final show = onArrived;
    if (_arrived.isEmpty || show == null) return;
    if (!show(_arrived)) {
      _retry = Timer(const Duration(seconds: 30), _tell);
      return;
    }
    final told = {for (final a in _arrived) a.title.key};
    _follow.removeWhere((f) => f.$1 == _profile && told.contains(f.$2.key));
    _arrived = const [];
    _saveFollow();
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _retry?.cancel();
    index.removeListener(_schedule);
    addons.removeListener(_onAddons);
    super.dispose();
  }

  // --- matching --------------------------------------------------------------

  static const _recentlyAdded = 45;

  /// A name without a year may be an older work of the same title: it counts
  /// only when it was added lately.
  static bool _sure(String? tmdb, int? year, DateTime? added, DateTime now) =>
      (tmdb != null && tmdb != '0') ||
      year != null ||
      (added != null && now.difference(added).inDays <= _recentlyAdded);

  static List<String> _titles(ReleaseTitle t) => [t.title, ?t.originalTitle];

  static List<VodItem> _movieCopies(IndexedCatalog<VodItem> all, ReleaseTitle t, DateTime now) => all
      .copiesOf(t.tmdbId, _titles(t), t.date?.year, (m) => m.tmdbId)
      .where((m) => _sure(m.tmdbId, m.year, m.added, now))
      .toList();

  static List<SeriesItem> _seriesCopies(IndexedCatalog<SeriesItem> all, ReleaseTitle t, DateTime now) => all
      .copiesOf(t.tmdbId, _titles(t), t.date?.year, (s) => s.tmdbId)
      .where((s) => _sure(s.tmdbId, s.year, s.added, now))
      .toList();

  /// Of several copies ("ES - Dune", "AR-SUBS - Dune", "4K - Dune"), the one in
  /// the user's language, then one without a language, then the newest.
  static T? _best<T>(List<T> copies, String Function(T) name, DateTime? Function(T) added, String language) {
    final code = language.split('-').first.toUpperCase();
    T? out;
    (int, int)? top;
    for (final c in copies) {
      final k = (_languageRank(name(c), code), added(c)?.millisecondsSinceEpoch ?? 0);
      if (top == null || k.$1 > top.$1 || (k.$1 == top.$1 && k.$2 > top.$2)) {
        top = k;
        out = c;
      }
    }
    return out;
  }

  static VodItem? _bestMovie(List<VodItem> l, String language) => _best(l, (m) => m.name, (m) => m.added, language);
  static SeriesItem? _bestSeries(List<SeriesItem> l, String language) =>
      _best(l, (s) => s.name, (s) => s.added, language);

  /// One copy of each film, the one in [language] when there is one, in the
  /// order given; those only in other languages last.
  static List<VodItem> oneOfEach(Iterable<VodItem> movies, String language) {
    final groups = <String, List<VodItem>>{};
    for (final m in movies) {
      groups.putIfAbsent(titleKey(cleanTitle(m.name).title), () => []).add(m);
    }
    final out = [for (final g in groups.values) _bestMovie(g, language)!];
    return [...out.where((m) => _usable(m.name, language)), ...out.where((m) => !_usable(m.name, language))];
  }

  // "ES - ", "|ES| ", "4K-FR-HDR - ".
  static final _tag = RegExp(r'^\s*[\[|(]?\s*([A-Z0-9+]{1,5}(?:[- ][A-Z0-9]{1,5}){0,3})\s*(?:[\]|)]|[-:]\s)');
  static const _neutral = {
    'TOP', 'NF', '4K', 'UHD', 'FHD', 'HD', 'HDR', 'DV', 'MULTI', 'EN', 'D+', 'A+', 'P+', 'AMZ', 'MAX', 'HBO', //
  };

  /// 2: in the user's language; 1: in none in particular, or English (the
  /// original, usually with subtitles); 0: dubbed for others.
  static int _languageRank(String name, String code) {
    final tag = _tag.firstMatch(name)?.group(1);
    if (tag == null) return 1;
    final parts = tag.split(RegExp('[- ]'));
    if (parts.contains(code)) return 2;
    return parts.every(_neutral.contains) ? 1 : 0;
  }

  /// Whether a copy is for this user (not dubbed into another language).
  static bool _usable(String name, String language) => _languageRank(name, language.split('-').first.toUpperCase()) > 0;

  /// Those of [waited] that are in the list, in a copy they can follow.
  @visibleForTesting
  static List<Arrival> arrivals(
    List<ReleaseTitle> waited,
    IndexedCatalog<VodItem> movies,
    IndexedCatalog<SeriesItem> series,
    DateTime now, {
    required String language,
  }) {
    final out = <Arrival>[];
    for (final t in waited) {
      if (t.series) {
        final s = _bestSeries(_seriesCopies(series, t, now), language);
        // A copy dubbed for others is not what they are waiting for.
        if (s != null && _usable(s.name, language)) out.add(Arrival(t, series: s));
      } else {
        final m = _bestMovie(_movieCopies(movies, t, now), language);
        if (m != null && _usable(m.name, language)) out.add(Arrival(t, movie: m));
      }
    }
    return out;
  }

  @visibleForTesting
  static ReleaseMatches matchReleases(
    ReleaseLists lists,
    IndexedCatalog<VodItem> movies,
    IndexedCatalog<SeriesItem> series,
    DateTime now, {
    required String language,
    bool Function(ReleaseTitle)? hides,
  }) {
    final today = DateTime(now.year, now.month, now.day);
    // Added within [days] (its newest copy); unknown counts.
    bool lately(Iterable<DateTime?> added, int days) {
      final known = added.whereType<DateTime>();
      return known.isEmpty || known.any((d) => now.difference(d).inDays <= days);
    }

    // Titles without a synopsis in the user's language, or in another script,
    // are not coming here.
    bool comes(ReleaseTitle t) =>
        t.date!.isAfter(today) && t.poster != null && t.overview != null && titleKey(t.title).isNotEmpty;
    // Those only in other languages, after the rest.
    List<T> ownFirst<T>(List<T> l, String Function(T) name) => [
      ...l.where((x) => _usable(name(x), language)),
      ...l.where((x) => !_usable(name(x), language)),
    ];

    final films = <VodItem>[], fresh = <SeriesItem>[], episodes = <SeriesItem>[], upcoming = <ReleaseTitle>[];
    final movieIds = <int>{}, labels = <int, String>{};
    final byPopularity = [...lists.titles]..sort((a, b) => b.popularity.compareTo(a.popularity));
    for (final t in byPopularity) {
      final date = t.date;
      if (date == null || (hides?.call(t) ?? false)) continue;
      final age = today.difference(date).inDays;
      if (t.series) {
        final copies = _seriesCopies(series, t, now);
        if (!copies.any((s) => _usable(s.name, language)) && comes(t)) {
          upcoming.add(t);
        } else if (copies.isNotEmpty && age <= 60) {
          fresh.add(_bestSeries(copies, language)!);
          for (final c in copies) {
            labels[c.id] = 'Estreno';
          }
        }
      } else {
        final copies = _movieCopies(movies, t, now);
        if (!copies.any((m) => _usable(m.name, language)) && comes(t)) {
          upcoming.add(t);
        } else if (copies.isNotEmpty && age <= 120 && lately(copies.map((m) => m.added), _recentlyAdded)) {
          films.add(_bestMovie(copies, language)!);
          movieIds.addAll(copies.map((m) => m.id));
        }
      }
    }
    final airing = [...lists.airing]..sort((a, b) => b.popularity.compareTo(a.popularity));
    for (final t in airing) {
      if (hides?.call(t) ?? false) continue;
      // Copies the provider touched lately: the episode is likely there.
      final copies = _seriesCopies(series, t, now).where((s) => lately([s.added], 10)).toList();
      final pick = _bestSeries(copies, language);
      if (pick == null || copies.any((c) => labels.containsKey(c.id))) continue;
      episodes.add(pick);
      for (final c in copies) {
        labels[c.id] = 'Episodio nuevo';
      }
    }
    // The most awaited of what is coming, in order of date.
    final soon = upcoming.take(30).toList()..sort((a, b) => a.date!.compareTo(b.date!));
    return ReleaseMatches(
      movies: ownFirst(films, (m) => m.name).take(40).toList(),
      newSeries: ownFirst(fresh, (s) => s.name).take(40).toList(),
      episodes: ownFirst(episodes, (s) => s.name).take(40).toList(),
      upcoming: soon,
      movieIds: movieIds,
      seriesLabels: labels,
    );
  }
}

const _days = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
const _months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

/// "Hoy", "Mañana", "viernes 9 ene" (within a week), "24 feb".
String releaseDay(DateTime? date, DateTime now) {
  if (date == null) return 'Sin fecha';
  // By calendar day (UTC: a clock change does not make a day 23 h long).
  final days = DateTime.utc(
    date.year,
    date.month,
    date.day,
  ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  final d = '${date.day} ${_months[date.month - 1]}';
  if (days == 0) return 'Hoy';
  if (days == 1) return 'Mañana';
  if (days > 1 && days < 7) return '${_days[date.weekday - 1]} $d';
  return date.year == now.year || (days > 0 && days < 180) ? d : '$d ${date.year}';
}
