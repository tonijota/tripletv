import 'dart:convert';

import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../xtream/models.dart';

enum CatalogKind { live, movies, series }

/// Writing systems that can be hidden automatically.
class Script {
  final String id;
  final String name;
  final RegExp re;
  const Script._(this.id, this.name, this.re);
}

final kScripts = [
  Script._('arabic', 'Árabe / persa / urdu', RegExp(r'[؀-ۿݐ-ݿࢠ-ࣿﭐ-﷿ﹰ-﻿]')),
  Script._('cyrillic', 'Cirílico (ruso, ucraniano, búlgaro…)', RegExp(r'[Ѐ-ӿ]')),
  Script._('cjk', 'Chino / japonés / coreano', RegExp(r'[぀-ヿ㐀-䶿一-鿿가-힯]')),
  Script._('hebrew', 'Hebreo', RegExp(r'[֐-׿]')),
  Script._('indic', 'Indio (hindi, bengalí, tamil…)', RegExp(r'[ऀ-෿]')),
  Script._('thai', 'Tailandés / lao / jemer', RegExp(r'[฀-໿ក-៿]')),
  Script._('greek', 'Griego', RegExp(r'[Ͱ-Ͽ]')),
  Script._('georgian', 'Georgiano / armenio', RegExp(r'[Ⴀ-ჿ԰-֏]')),
];

/// Country/language tag at the start of a name: "AR | ", "|TR|", "[FR]", "DE: ", "UK - ".
final _prefixRe = RegExp(r'^\s*[\[|(]?\s*([A-Z]{2,3}(?:[-+][A-Z]{2,3})?)\s*[\]|)]?\s*[-:|•]?\s+');

String? countryPrefix(String name) {
  final m = _prefixRe.firstMatch(name);
  if (m == null) return null;
  final raw = m.group(0)!;
  // A bare word ("HBO Max") is not a tag: needs brackets or a separator.
  if (!RegExp(r'[\[|(\]):\-•]').hasMatch(raw)) return null;
  return m.group(1);
}

/// Tags with several parts: "4K-DE - ", "IN-KD: ", "[BE-NL]", "AR-SUBS - ".
/// Joined by hyphens only: spaces would take titles in capitals for tags.
final _compoundRe = RegExp(r'^\s*[\[|(]?\s*([A-Z0-9]{2,6}(?:[-+][A-Z0-9]{1,6}){1,3})\s*(?:[\]|)]|[-:|•]\s)');
const _quality = {'4K', '8K', 'UHD', 'FHD', 'HD', 'SD', 'HDR', 'DV', 'HEVC'};

/// The country in a tag of several parts: the first one that is not a quality
/// ("4K-FR-HDR" is FR, "AR-SUBS" is AR).
String? compoundPrefix(String name) =>
    _compoundRe.firstMatch(name)?.group(1)!.split(RegExp('[-+]')).where((p) => !_quality.contains(p)).firstOrNull;

const _indic = {'hi', 'ta', 'te', 'ml', 'kn', 'bn', 'mr', 'pa', 'gu', 'or', 'as', 'ne', 'si'};

/// Languages (TMDB's codes) of the productions behind each writing system.
const _scriptLanguages = {
  'arabic': {'ar', 'fa', 'ur', 'ps', 'ku'},
  'cyrillic': {'ru', 'uk', 'bg', 'sr', 'mk', 'be', 'kk'},
  'cjk': {'ko', 'ja', 'zh', 'cn'},
  'hebrew': {'he'},
  'indic': _indic,
  'thai': {'th'},
  'greek': {'el'},
  'georgian': {'ka', 'hy'},
};

/// The same for country prefixes. Western European ones are left out on
/// purpose: hiding "FR" is about copies dubbed into French, whatever the film,
/// and French films do come dubbed into the user's language.
const _prefixLanguages = {
  'IN': _indic,
  'BN': {'bn'},
  'PK': {'ur', 'pa'},
  'KR': {'ko'},
  'KO': {'ko'},
  'JP': {'ja'},
  'CN': {'zh', 'cn'},
  'TH': {'th'},
  'ID': {'id'},
  'PH': {'tl'},
  'VN': {'vi'},
  'TR': {'tr'},
  'IR': {'fa'},
  'IL': {'he'},
  'AR': {'ar'},
  'RU': {'ru'},
};

/// Simple pattern: "*" is any text, case-insensitive, matched against the whole
/// name ("AR*" = starts with AR). Between slashes it is a regular expression.
RegExp? compilePattern(String p) {
  final t = p.trim();
  if (t.isEmpty) return null;
  try {
    if (t.length > 2 && t.startsWith('/') && t.endsWith('/')) {
      return RegExp(t.substring(1, t.length - 1), caseSensitive: false);
    }
    final body = t.split('*').map(RegExp.escape).join('.*');
    return RegExp('^$body\$', caseSensitive: false);
  } catch (_) {
    return null;
  }
}

class FilterConfig {
  final Set<String> scripts;
  final Set<String> prefixes;
  final List<String> patterns;
  final Map<CatalogKind, Set<String>> hiddenCategories;

  /// Apply scripts/prefixes/patterns to channel and title names too, not only to categories.
  final bool applyToItems;

  const FilterConfig({
    this.scripts = const {},
    this.prefixes = const {},
    this.patterns = const [],
    this.hiddenCategories = const {},
    this.applyToItems = true,
  });

  FilterConfig copyWith({
    Set<String>? scripts,
    Set<String>? prefixes,
    List<String>? patterns,
    Map<CatalogKind, Set<String>>? hiddenCategories,
    bool? applyToItems,
  }) => FilterConfig(
    scripts: scripts ?? this.scripts,
    prefixes: prefixes ?? this.prefixes,
    patterns: patterns ?? this.patterns,
    hiddenCategories: hiddenCategories ?? this.hiddenCategories,
    applyToItems: applyToItems ?? this.applyToItems,
  );

  Map<String, dynamic> toJson() => {
    'scripts': scripts.toList(),
    'prefixes': prefixes.toList(),
    'patterns': patterns,
    'hidden': hiddenCategories.map((k, v) => MapEntry(k.name, v.toList())),
    'items': applyToItems,
  };

  factory FilterConfig.fromJson(Map<String, dynamic> j) {
    Set<String> s(dynamic v) => (v as List? ?? const []).map((e) => '$e').toSet();
    return FilterConfig(
      scripts: s(j['scripts']),
      prefixes: s(j['prefixes']),
      patterns: (j['patterns'] as List? ?? const []).map((e) => '$e').toList(),
      hiddenCategories: (j['hidden'] as Map? ?? const {}).map(
        (k, v) => MapEntry(CatalogKind.values.byName(k as String), s(v)),
      ),
      applyToItems: j['items'] as bool? ?? true,
    );
  }

  bool get isEmpty =>
      scripts.isEmpty && prefixes.isEmpty && patterns.isEmpty && hiddenCategories.values.every((v) => v.isEmpty);
}

/// Hides categories and titles by hand, by pattern, by writing system or by
/// country prefix. Stored per Xtream profile.
class ContentFilter extends ChangeNotifier {
  final SharedPreferences prefs;
  ContentFilter(this.prefs);

  String? _profile;
  FilterConfig config = const FilterConfig();
  List<RegExp> _patterns = [];
  List<RegExp> _scripts = [];

  /// Changes on every edit: lists keyed with it reload.
  int version = 0;

  /// Re-reads the stored filters (after restoring a backup).
  void reload() {
    final p = _profile;
    _profile = null;
    setProfile(p);
  }

  void setProfile(String? id) {
    if (_profile == id) return;
    _profile = id;
    final raw = id == null ? null : prefs.getString('filters.$id');
    config = raw == null ? const FilterConfig() : FilterConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    _compile();
    version++;
    notifyListeners();
  }

  Future<void> update(FilterConfig c) async {
    config = c;
    _compile();
    version++;
    notifyListeners();
    if (_profile != null) await prefs.setString('filters.$_profile', jsonEncode(c.toJson()));
  }

  void _compile() {
    _patterns = config.patterns.map(compilePattern).whereType<RegExp>().toList();
    _scripts = kScripts.where((s) => config.scripts.contains(s.id)).map((s) => s.re).toList();
  }

  /// Hidden by script, country prefix or pattern (not by the manual list).
  bool hidesName(String name) {
    if (_scripts.any((r) => r.hasMatch(name))) return true;
    final p = countryPrefix(name);
    if (p != null && config.prefixes.contains(p)) return true;
    if (config.prefixes.isNotEmpty) {
      final c = compoundPrefix(name);
      if (c != null && config.prefixes.contains(c)) return true;
    }
    return _patterns.any((r) => r.hasMatch(name));
  }

  /// Productions in [language] (TMDB's original language) are of a kind the
  /// user hides: for the release calendar, whose titles carry no prefix.
  bool hidesLanguage(String? language) =>
      language != null &&
      (config.scripts.any((s) => _scriptLanguages[s]?.contains(language) ?? false) ||
          config.prefixes.any((p) => _prefixLanguages[p]?.contains(language) ?? false));

  bool isCategoryHidden(CatalogKind kind, Category c) =>
      (config.hiddenCategories[kind]?.contains(c.id) ?? false) || hidesName(c.name);

  List<Category> categories(CatalogKind kind, List<Category> all) =>
      all.where((c) => !isCategoryHidden(kind, c)).toList();

  /// Items of a category. In "Todos" (or a search) items from hidden
  /// categories are left out too: those hidden by hand and, given the list's
  /// [categories], those hidden by their name.
  List<T> items<T>(
    CatalogKind kind,
    List<T> all,
    String Function(T) name,
    String? Function(T) categoryId, {
    List<Category> categories = const [],
  }) => _items(all, name, categoryId, _hiddenIds(kind, categories));

  Set<String> _hiddenIds(CatalogKind kind, List<Category> categories) => {
    ...?config.hiddenCategories[kind],
    for (final c in categories)
      if (hidesName(c.name)) c.id,
  };

  List<T> _items<T>(List<T> all, String Function(T) name, String? Function(T) categoryId, Set<String> hidden) {
    return all.where((e) {
      final cat = categoryId(e);
      if (cat != null && hidden.contains(cat)) return false;
      return !config.applyToItems || !hidesName(name(e));
    }).toList();
  }

  /// [items] for big lists (a whole catalogue, "Todos"): the same, in slices
  /// that let the app breathe. In one go, checking every name of tens of
  /// thousands of titles kept the UI from answering the remote for seconds.
  Future<List<T>> itemsAsync<T>(
    CatalogKind kind,
    List<T> all,
    String Function(T) name,
    String? Function(T) categoryId, {
    List<Category> categories = const [],
  }) async {
    final hidden = _hiddenIds(kind, categories);
    if (all.length < 3000) return _items(all, name, categoryId, hidden);
    final out = <T>[];
    for (var start = 0; start < all.length; start += 2000) {
      final end = start + 2000 < all.length ? start + 2000 : all.length;
      out.addAll(_items(all.sublist(start, end), name, categoryId, hidden));
      await Future<void>.delayed(Duration.zero);
    }
    return out;
  }

  Future<void> toggleCategory(CatalogKind kind, String id, bool hide) {
    final map = {
      for (final e in config.hiddenCategories.entries) e.key: {...e.value},
    };
    final set = map.putIfAbsent(kind, () => {});
    hide ? set.add(id) : set.remove(id);
    return update(config.copyWith(hiddenCategories: map));
  }

  /// Country prefixes found in category names, with how many categories use them.
  static Map<String, int> detectPrefixes(Iterable<String> names) {
    final counts = <String, int>{};
    for (final n in names) {
      final p = countryPrefix(n);
      if (p != null) counts[p] = (counts[p] ?? 0) + 1;
    }
    return Map.fromEntries(
      counts.entries.where((e) => e.value >= 2).toList()..sort((a, b) => b.value.compareTo(a.value)),
    );
  }

  /// Writing systems present in the names, with counts.
  static Map<Script, int> detectScripts(Iterable<String> names) {
    final counts = <Script, int>{};
    for (final n in names) {
      for (final s in kScripts) {
        if (s.re.hasMatch(n)) counts[s] = (counts[s] ?? 0) + 1;
      }
    }
    return counts;
  }
}
