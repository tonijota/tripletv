import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// What the user had for subtitles on each film / episode, so playing it again
/// needs no new search (OpenSubtitles counts every download against a small
/// daily quota).
class SubtitleChoice {
  /// A file kept in the app's folder, or null.
  final String? path;
  final String? title;
  final String? language;

  /// The user turned subtitles off for this item: no automatic search.
  final bool off;
  final double delay;

  const SubtitleChoice({this.path, this.title, this.language, this.off = false, this.delay = 0});

  SubtitleChoice copyWith({double? delay}) =>
      SubtitleChoice(path: path, title: title, language: language, off: off, delay: delay ?? this.delay);

  Map<String, dynamic> toJson() => {
    if (path != null) 'path': path,
    if (title != null) 'title': title,
    if (language != null) 'language': language,
    if (off) 'off': true,
    if (delay != 0) 'delay': delay,
  };

  factory SubtitleChoice.fromJson(Map<String, dynamic> j) => SubtitleChoice(
    path: j['path'] as String?,
    title: j['title'] as String?,
    language: j['language'] as String?,
    off: j['off'] as bool? ?? false,
    delay: (j['delay'] as num?)?.toDouble() ?? 0,
  );
}

class SubtitleMemory {
  SubtitleMemory._();
  static final instance = SubtitleMemory._();

  /// Oldest choices are dropped past this many (files included).
  static const maxItems = 400;

  Directory? _dir;
  Map<String, SubtitleChoice>? _map;

  Future<Directory> _folder() async {
    return _dir ??= await Directory(
      '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}subtitles',
    ).create(recursive: true);
  }

  Future<File> _index() async => File('${(await _folder()).path}${Platform.pathSeparator}index.json');

  Future<Map<String, SubtitleChoice>> _load() async {
    if (_map != null) return _map!;
    final m = <String, SubtitleChoice>{};
    try {
      final j = jsonDecode(await (await _index()).readAsString()) as Map<String, dynamic>;
      for (final e in j.entries) {
        m[e.key] = SubtitleChoice.fromJson(e.value as Map<String, dynamic>);
      }
    } catch (_) {}
    return _map = m;
  }

  Future<void> _save() async {
    final m = _map!;
    while (m.length > maxItems) {
      final old = m.remove(m.keys.first);
      final p = old?.path;
      if (p != null && !m.values.any((c) => c.path == p)) {
        try {
          await File(p).delete();
        } catch (_) {}
      }
    }
    await (await _index()).writeAsString(jsonEncode(m.map((k, v) => MapEntry(k, v.toJson()))));
  }

  /// The saved choice, if its file (when it has one) still exists.
  Future<SubtitleChoice?> get(String itemId) async {
    final c = (await _load())[itemId];
    if (c == null) return null;
    if (c.path != null && !File(c.path!).existsSync()) return c.off ? c : null;
    return c;
  }

  /// Keeps a copy of [file] for [itemId] (the original may be a temp file).
  Future<String> rememberFile(String itemId, File file, {String? title, String? language}) async {
    final m = await _load();
    final dir = await _folder();
    final bytes = await file.readAsBytes();
    final name = file.path.split(RegExp(r'[\\/]')).last;
    final ext = name.contains('.') ? name.substring(name.lastIndexOf('.') + 1) : 'srt';
    final digest = sha1.convert(bytes).toString().substring(0, 16);
    final dest = File('${dir.path}${Platform.pathSeparator}$digest.$ext');
    if (!dest.existsSync()) await dest.writeAsBytes(bytes);
    final delay = m[itemId]?.delay ?? 0;
    m.remove(itemId); // re-insert last: most recent
    m[itemId] = SubtitleChoice(path: dest.path, title: title, language: language, delay: delay);
    await _save();
    return dest.path;
  }

  Future<void> rememberOff(String itemId) async {
    final m = await _load();
    m.remove(itemId);
    m[itemId] = const SubtitleChoice(off: true);
    await _save();
  }

  /// An embedded track was chosen: nothing to remember (mpv picks it again).
  Future<void> forget(String itemId) async {
    final m = await _load();
    if (m.remove(itemId) != null) await _save();
  }

  Future<void> rememberDelay(String itemId, double delay) async {
    final m = await _load();
    final c = m[itemId];
    if (c != null && c.off) return;
    m[itemId] = (c ?? const SubtitleChoice()).copyWith(delay: delay);
    await _save();
  }
}
