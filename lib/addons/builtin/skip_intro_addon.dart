import 'dart:convert';

import '../addon.dart';

/// Skip intro / credits.
///
/// Sources, in order:
///  1. Chapters in the file named like "Intro", "Opening", "OP", "Credits"...
///  2. Intros marked by the user: mark it once in one episode and it is offered
///     in every episode of that series.
class SkipIntroAddon extends Addon implements SkipProvider {
  @override
  String get id => 'builtin.skipintro';
  @override
  String get name => 'Saltar intro';
  @override
  String get description => 'Botón para saltar intros y créditos (capítulos del archivo o marcas tuyas por serie)';
  @override
  String get version => '1.0.0';
  @override
  bool get builtin => true;

  @override
  List<AddonSettingDef> get settingDefs => const [
    AddonSettingDef(
      'auto',
      'Saltar automáticamente',
      type: AddonSettingType.toggle,
      defaultValue: 'false',
      help: 'Si está desactivado, aparece un botón "Saltar intro"',
    ),
    AddonSettingDef('chapters', 'Usar capítulos del archivo', type: AddonSettingType.toggle, defaultValue: 'true'),
    AddonSettingDef('credits', 'Ofrecer saltar créditos finales', type: AddonSettingType.toggle, defaultValue: 'true'),
  ];

  @override
  bool get autoSkip => setting('auto') == 'true';

  static final _intro = RegExp(
    r'\b(intro|opening|op|apertura|cabecera|title sequence|main titles)\b',
    caseSensitive: false,
  );
  static final _recap = RegExp(r'\b(recap|previously|resumen|anteriormente)\b', caseSensitive: false);
  static final _credits = RegExp(r'\b(credits|ending|ed|end credits|créditos|creditos)\b', caseSensitive: false);

  @override
  Future<List<SkipSegment>> segments(ContentInfo content, List<Chapter> chapters, Duration duration) async {
    final out = <SkipSegment>[];
    if (setting('chapters') != 'false') {
      for (final ch in chapters) {
        if (ch.end - ch.start < const Duration(seconds: 5)) continue;
        if (_intro.hasMatch(ch.title)) {
          out.add(SkipSegment('Saltar intro', ch.start, ch.end));
        } else if (_recap.hasMatch(ch.title)) {
          out.add(SkipSegment('Saltar resumen', ch.start, ch.end));
        } else if (_credits.hasMatch(ch.title) && setting('credits') != 'false' && ch.start > duration * 0.7) {
          out.add(
            SkipSegment(
              content.kind == ContentKind.episode ? 'Siguiente episodio' : 'Saltar créditos',
              ch.start,
              ch.end,
              toNext: content.kind == ContentKind.episode,
            ),
          );
        }
      }
    }
    if (!out.any((s) => s.label == 'Saltar intro') && content.kind == ContentKind.episode) {
      final raw = host.getSetting(id, 'mark:${content.workKey}');
      if (raw != null) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        out.add(
          SkipSegment('Saltar intro', Duration(milliseconds: m['s'] as int), Duration(milliseconds: m['e'] as int)),
        );
      }
    }
    return out;
  }

  @override
  Future<void> rememberIntro(ContentInfo content, Duration start, Duration end) =>
      host.setSetting(id, 'mark:${content.workKey}', jsonEncode({'s': start.inMilliseconds, 'e': end.inMilliseconds}));
}
