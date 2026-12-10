import 'dart:convert';

import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../xtream/models.dart';

/// "Mis números": channels assigned by the user to numbers (1-9999), so that
/// typing the number (or picking it from the list) goes straight to them.
/// Stored per Xtream profile.
class ChannelNumbers extends ChangeNotifier {
  final SharedPreferences prefs;
  ChannelNumbers(this.prefs);

  String? _profile;
  Map<int, LiveChannel> _map = {};

  void setProfile(String? id) {
    if (_profile == id) return;
    _profile = id;
    _load();
    notifyListeners();
  }

  void reload() {
    _load();
    notifyListeners();
  }

  void _load() {
    _map = {};
    final raw = _profile == null ? null : prefs.getString('numbers.$_profile');
    if (raw == null) return;
    try {
      (jsonDecode(raw) as Map<String, dynamic>).forEach((k, v) {
        final n = int.tryParse(k);
        if (n != null) _map[n] = LiveChannel.fromJson(Map<String, dynamic>.from(v as Map));
      });
    } catch (_) {}
  }

  Future<void> _save() async {
    if (_profile == null) return;
    await prefs.setString('numbers.$_profile', jsonEncode(_map.map((k, v) => MapEntry('$k', v.toJson()))));
    notifyListeners();
  }

  /// Number assigned to a channel, if any.
  int? numberOf(LiveChannel c) {
    for (final e in _map.entries) {
      if (e.value.id == c.id) return e.key;
    }
    return null;
  }

  LiveChannel? channelFor(int n) => _map[n];

  /// Sorted by number.
  List<MapEntry<int, LiveChannel>> get entries => _map.entries.toList()..sort((a, b) => a.key.compareTo(b.key));

  List<LiveChannel> get channels => [for (final e in entries) e.value];

  int get firstFree {
    var n = 1;
    while (_map.containsKey(n)) {
      n++;
    }
    return n;
  }

  /// Gives [n] to [c] (a channel has a single number; [n] is taken from whoever had it).
  Future<void> assign(int n, LiveChannel c) async {
    _map.removeWhere((_, v) => v.id == c.id);
    _map[n] = c;
    await _save();
  }

  Future<void> removeChannel(LiveChannel c) async {
    _map.removeWhere((_, v) => v.id == c.id);
    await _save();
  }
}
