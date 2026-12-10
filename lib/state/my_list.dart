import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../xtream/models.dart';

enum ListKind { later, favorites }

/// A saved movie, series or channel. Exactly one of the three is set.
class SavedItem {
  final String id; // m:<id>, s:<id>, l:<id>
  final DateTime addedAt;
  final VodItem? movie;
  final SeriesItem? series;
  final LiveChannel? channel;

  const SavedItem(this.id, this.addedAt, {this.movie, this.series, this.channel});

  String get name => movie?.name ?? series?.name ?? channel?.name ?? '';

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': addedAt.millisecondsSinceEpoch,
    if (movie != null) 'movie': movie!.toJson(),
    if (series != null) 'series': series!.toJson(),
    if (channel != null) 'channel': channel!.toJson(),
  };

  factory SavedItem.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic>? m(String k) => j[k] == null ? null : Map<String, dynamic>.from(j[k] as Map);
    return SavedItem(
      j['id'] as String,
      DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
      movie: m('movie') == null ? null : VodItem.fromJson(m('movie')!),
      series: m('series') == null ? null : SeriesItem.fromJson(m('series')!),
      channel: m('channel') == null ? null : LiveChannel.fromJson(m('channel')!),
    );
  }
}

String movieKey(VodItem v) => 'm:${v.id}';
String seriesKey(SeriesItem s) => 's:${s.id}';
String channelKey(LiveChannel c) => 'l:${c.id}';

/// "Ver luego" and "Favoritos", per Xtream profile.
class MyList extends ChangeNotifier {
  // profile -> kind -> id -> item (insertion order = order added)
  final Map<String, Map<ListKind, Map<String, SavedItem>>> _data = {};
  String? profileId;
  File? _file;
  Timer? _saveTimer;

  Future<void> load() async {
    _data.clear();
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File('${dir.path}${Platform.pathSeparator}my_list.json');
      if (await _file!.exists()) {
        final j = jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
        j.forEach((profile, kinds) {
          (kinds as Map).forEach((kind, items) {
            final map = _bucket(profile, ListKind.values.byName(kind as String));
            for (final i in items as List) {
              final s = SavedItem.fromJson(Map<String, dynamic>.from(i as Map));
              map[s.id] = s;
            }
          });
        });
      }
    } catch (_) {}
    notifyListeners();
  }

  void setProfile(String? id) {
    if (profileId == id) return;
    profileId = id;
    notifyListeners();
  }

  Map<String, SavedItem> _bucket(String profile, ListKind kind) =>
      _data.putIfAbsent(profile, () => {}).putIfAbsent(kind, () => {});

  bool contains(ListKind kind, String id) => profileId != null && _bucket(profileId!, kind).containsKey(id);

  /// Newest first.
  List<SavedItem> items(ListKind kind) =>
      profileId == null ? const [] : (_bucket(profileId!, kind).values.toList().reversed.toList());

  List<LiveChannel> get favoriteChannels =>
      items(ListKind.favorites).map((s) => s.channel).whereType<LiveChannel>().toList().reversed.toList();

  void toggle(ListKind kind, SavedItem item) {
    final p = profileId;
    if (p == null) return;
    final b = _bucket(p, kind);
    if (b.remove(item.id) == null) b[item.id] = item;
    _changed();
  }

  void remove(ListKind kind, String id) {
    final p = profileId;
    if (p == null) return;
    if (_bucket(p, kind).remove(id) != null) _changed();
  }

  void clear(ListKind kind) {
    final p = profileId;
    if (p == null) return;
    _bucket(p, kind).clear();
    _changed();
  }

  void _changed() {
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), _save);
  }

  Future<void> _save() async {
    final f = _file;
    if (f == null) return;
    try {
      await f.writeAsString(
        jsonEncode(
          _data.map(
            (p, kinds) =>
                MapEntry(p, kinds.map((k, items) => MapEntry(k.name, items.values.map((e) => e.toJson()).toList()))),
          ),
        ),
      );
    } catch (_) {}
  }
}
