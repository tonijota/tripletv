import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'addon.dart';
import 'addon_manager.dart';

class _Entry {
  final double? value;
  final int? votes;
  final Map<String, double> others;
  final DateTime at;
  const _Entry(this.value, this.votes, this.at, [this.others = const {}]);

  Map<String, dynamic> toJson() => {
    'v': value,
    'n': votes,
    't': at.millisecondsSinceEpoch,
    if (others.isNotEmpty) 'o': others,
  };
  factory _Entry.fromJson(Map<String, dynamic> j) => _Entry(
    (j['v'] as num?)?.toDouble(),
    j['n'] as int?,
    DateTime.fromMillisecondsSinceEpoch(j['t'] as int),
    (j['o'] as Map?)?.map((k, v) => MapEntry(k as String, (v as num).toDouble())) ?? const {},
  );
}

/// IMDb ratings for the catalogue: asks the enabled [RatingProvider] addons in
/// the background (few at a time) and keeps the results on disk.
class RatingsService extends ChangeNotifier {
  final AddonManager addons;
  RatingsService(this.addons) {
    addons.addListener(_onAddonsChanged);
  }

  static const _found = Duration(days: 30);
  static const _missing = Duration(days: 7);
  static const _parallel = 4;

  final Map<String, _Entry> _cache = {};
  final Queue<RatingRequest> _queue = Queue();
  final Set<String> _queued = {};
  int _running = 0;
  bool _quotaHit = false;
  final Set<RatingProvider> _exhausted = {};
  String? lastError;
  File? _file;
  Timer? _saveTimer;
  Timer? _notifyTimer;

  Future<void> load() async {
    _cache.clear();
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File('${dir.path}${Platform.pathSeparator}imdb_ratings.json');
      if (await _file!.exists()) {
        final m = jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
        m.forEach((k, v) => _cache[k] = _Entry.fromJson(Map<String, dynamic>.from(v as Map)));
      }
    } catch (_) {}
  }

  void _onAddonsChanged() {
    // A new key may have been entered: try again.
    _quotaHit = false;
    _exhausted.clear();
    lastError = null;
  }

  /// MDBList first (more sources in one call), then OMDb.
  Iterable<RatingProvider> get _providers => addons.addons.where(addons.isActive).whereType<RatingProvider>();

  bool get available => _providers.isNotEmpty;

  /// Cached rating, or null. Does not fetch.
  double? cached(RatingRequest r) => _cache[r.key]?.value;

  /// Votes and other sources (Rotten Tomatoes, Metacritic...) when known.
  int? votes(RatingRequest r) => _cache[r.key]?.votes;
  Map<String, double> others(RatingRequest r) => _cache[r.key]?.others ?? const {};

  /// Cached rating; if missing or stale, queues a fetch and notifies later.
  double? get(RatingRequest r) {
    final e = _cache[r.key];
    if (e == null || DateTime.now().difference(e.at) > (e.value == null ? _missing : _found)) {
      _enqueue(r);
    }
    return e?.value;
  }

  bool isPending(RatingRequest r) => _queued.contains(r.key);

  int get pending => _queue.length + _running;

  void prefetch(Iterable<RatingRequest> rs) {
    for (final r in rs) {
      get(r);
    }
  }

  void _enqueue(RatingRequest r) {
    if (_quotaHit || !available || _queued.contains(r.key)) return;
    _queued.add(r.key);
    _queue.add(r);
    _pump();
  }

  void _pump() {
    while (_running < _parallel && _queue.isNotEmpty && !_quotaHit) {
      final r = _queue.removeFirst();
      _running++;
      _fetch(r).whenComplete(() {
        _running--;
        _queued.remove(r.key);
        _pump();
      });
    }
  }

  Future<void> _fetch(RatingRequest original) async {
    var r = original;
    if (r.imdbId == null && r.tmdbId != null) {
      final imdb = await addons.resolveImdb(r.tmdbId!, series: r.series);
      if (imdb != null) r = r.withImdb(imdb);
    }
    final providers = _providers.where((p) => !_exhausted.contains(p)).toList();
    if (providers.isEmpty) return;
    for (final p in providers) {
      try {
        final rating = await p.rating(r);
        if (rating == null) continue; // let the next provider try
        _cache[original.key] = _Entry(rating.imdb, rating.votes, DateTime.now(), rating.others);
        _changed();
        return;
      } on QuotaException catch (e) {
        // This source is done for today; the next one may still answer.
        _exhausted.add(p);
        lastError = e.message;
        if (_providers.every(_exhausted.contains)) {
          _quotaHit = true;
          _queue.clear();
          _queued.clear();
          _changed();
          return;
        }
      } catch (e) {
        lastError = e.toString();
      }
    }
    // Nobody found it: remember the miss for a while.
    _cache[original.key] = _Entry(null, null, DateTime.now());
    _changed();
  }

  void _changed() {
    _notifyTimer ??= Timer(const Duration(milliseconds: 400), () {
      _notifyTimer = null;
      notifyListeners();
    });
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 3), _save);
  }

  Future<void> _save() async {
    final f = _file;
    if (f == null) return;
    try {
      await f.writeAsString(jsonEncode(_cache.map((k, v) => MapEntry(k, v.toJson()))));
    } catch (_) {}
  }

  @override
  void dispose() {
    addons.removeListener(_onAddonsChanged);
    _save();
    super.dispose();
  }
}
