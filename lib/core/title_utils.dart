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
    final m = _prefix.firstMatch(t);
    if (m == null || m.end >= t.length) break;
    t = t.substring(m.end);
  }
  int? year;
  final ym = _yearRe.allMatches(t).toList();
  if (ym.isNotEmpty) {
    year = int.tryParse(ym.last.group(1)!);
    t = t.replaceRange(ym.last.start, ym.last.end, ' ');
  }
  t = t.replaceAll(_brackets, ' ').replaceAll(_noise, ' ');
  t = t.replaceAll(RegExp(r'[_.]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  t = t.replaceAll(RegExp(r'[-|:]+$'), '').trim();
  return CleanTitle(t.isEmpty ? raw.trim() : t, year);
}
