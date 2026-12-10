import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../xtream/models.dart';
import 'content_filter.dart' show CatalogKind;

/// Categories pinned to the top of each catalogue, per Xtream profile, in the
/// order they were pinned.
class CategoryPins extends ChangeNotifier {
  final SharedPreferences prefs;
  CategoryPins(this.prefs);

  String? profileId;

  void setProfile(String? id) {
    if (profileId == id) return;
    profileId = id;
    notifyListeners();
  }

  String _key(CatalogKind kind) => 'pins.$profileId.${kind.name}';

  List<String> pinned(CatalogKind kind) => profileId == null ? const [] : (prefs.getStringList(_key(kind)) ?? const []);

  bool isPinned(CatalogKind kind, String id) => pinned(kind).contains(id);

  Future<void> toggle(CatalogKind kind, String id) async {
    if (profileId == null) return;
    final l = [...pinned(kind)];
    l.contains(id) ? l.remove(id) : l.add(id);
    await prefs.setStringList(_key(kind), l);
    notifyListeners();
  }

  /// Pinned categories first (in pin order), then the rest as the panel sends them.
  List<Category> order(CatalogKind kind, List<Category> cats) {
    final p = pinned(kind);
    if (p.isEmpty) return cats;
    final byId = {for (final c in cats) c.id: c};
    return [
      for (final id in p)
        if (byId[id] != null) byId[id]!,
      for (final c in cats)
        if (!p.contains(c.id)) c,
    ];
  }
}
