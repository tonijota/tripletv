// IPTV titles usually carry noise: "ES - Matrix (1999) [4K]", "|ES| Matrix HD".
// These helpers extract a clean title and the year for subtitle searches.

class CleanTitle {
  final String title;
  final int? year;
  const CleanTitle(this.title, this.year);
}

// "[ES]", "|ES|", "(es)" or an upper-case tag followed by a separator: "ES - ", "4K-ES: ".
final _prefix = RegExp(
  r'^\s*(?:[\[|(]\s*[A-Za-z0-9]{2,4}(?:[-+][A-Za-z0-9]{2,4})?\s*[\]|)]|[A-Z0-9]{2,4}(?:[-+][A-Z]{2,4})?\s*[-:|])\s*',
);
final _yearRe = RegExp(r'[\(\[]\s*((?:19|20)\d{2})\s*[\)\]]');
final _brackets = RegExp(r'[\[\(\{][^\]\)\}]*[\]\)\}]');
final _noise = RegExp(
  r'\b(4K|UHD|FHD|HD|SD|HDR|HEVC|H\.?26[45]|x26[45]|1080p|720p|2160p|MULTI|DUAL|VOSE|VOS|SUB|CAST|LAT|LATINO|ESP|ENG)\b',
  caseSensitive: false,
);

CleanTitle cleanTitle(String raw) {
  var t = raw;
  // Strip one or two leading language/country tags.
  for (var i = 0; i < 2; i++) {
    final m = _mayHavePrefix(t) ? _prefix.firstMatch(t) : null;
    if (m == null || m.end >= t.length) break;
    t = t.substring(m.end);
  }
  int? year;
  // The regular expressions only where they can match: the search index does
  // this with every title of the list on each start.
  if (t.contains('(') || t.contains('[') || t.contains('{')) {
    final ym = _yearRe.allMatches(t).toList();
    if (ym.isNotEmpty) {
      year = int.tryParse(ym.last.group(1)!);
      t = t.replaceRange(ym.last.start, ym.last.end, ' ');
    }
    t = t.replaceAll(_brackets, ' ');
  }
  t = _tidy(_mayHaveNoise(t) ? t.replaceAll(_noise, ' ') : t);
  if (t.endsWith('-') || t.endsWith('|') || t.endsWith(':')) t = t.replaceAll(_tail, '').trim();
  return CleanTitle(t.isEmpty ? raw.trim() : t, year);
}

/// Whether [_prefix] can match: a bracket, or two capitals or digits first.
bool _mayHavePrefix(String t) {
  bool tag(int c) => c >= 0x41 && c <= 0x5A || c >= 0x30 && c <= 0x39;
  for (var i = 0; i + 1 < t.length; i++) {
    final c = t.codeUnitAt(i);
    if (c == 0x20) continue;
    return c == 0x5B || c == 0x7C || c == 0x28 || c < 0x20 || c > 0x7F || tag(c) && tag(t.codeUnitAt(i + 1));
  }
  return false;
}

final _separators = RegExp(r'[_.\s]+');
final _tail = RegExp(r'[-|:]+$');

const _noiseWords = {
  '4K', 'UHD', 'FHD', 'HD', 'SD', 'HDR', 'HEVC', '1080P', '720P', '2160P', 'MULTI', 'DUAL', 'VOSE', 'VOS', 'SUB', //
  'CAST', 'LAT', 'LATINO', 'ESP', 'ENG',
};

/// Whether [_noise] can match: one of its words whole, or "26" (H.264, x265).
bool _mayHaveNoise(String t) {
  var start = 0;
  for (var i = 0; i <= t.length; i++) {
    final c = i < t.length ? t.codeUnitAt(i) : 0;
    if (c == 0x32 && i + 1 < t.length && t.codeUnitAt(i + 1) == 0x36) return true;
    final word = c >= 0x61 && c <= 0x7A || c >= 0x41 && c <= 0x5A || c >= 0x30 && c <= 0x39 || c == 0x5F;
    if (word) continue;
    final n = i - start;
    if (n >= 2 && n <= 6 && _noiseWords.contains(t.substring(start, i).toUpperCase())) return true;
    start = i + 1;
  }
  return false;
}

/// Runs of spaces, dots and underscores as one space, none at the ends.
String _tidy(String t) {
  var clean = true;
  for (var i = 0; i < t.length && clean; i++) {
    final c = t.codeUnitAt(i);
    clean = c > 0x20 && c < 0x7F && c != 0x2E && c != 0x5F || c == 0x20 && i > 0 && t.codeUnitAt(i - 1) != 0x20;
  }
  if (clean) return t.trimRight();
  return t.replaceAll(_separators, ' ').trim();
}
