// Fast accent- and case-insensitive normalisation for searching large
// catalogues: works on UTF-16 code units with a lookup table instead of
// splitting strings into characters.

final Map<int, int> _fold = () {
  const from = 'áàäâãåéèëêíìïîóòöôõúùüûñçÁÀÄÂÃÅÉÈËÊÍÌÏÎÓÒÖÔÕÚÙÜÛÑÇ';
  const to = 'aaaaaaeeeeiiiiooooouuuuncaaaaaaeeeeiiiiooooouuuunc';
  return {for (var i = 0; i < from.length; i++) from.codeUnitAt(i): to.codeUnitAt(i)};
}();

/// "El Niño Ártico" -> "el nino artico".
String normalizeText(String s) {
  var ascii = true;
  for (var i = 0; i < s.length; i++) {
    if (s.codeUnitAt(i) > 127) {
      ascii = false;
      break;
    }
  }
  if (ascii) return s.toLowerCase();
  final out = List<int>.filled(s.length, 0);
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    out[i] = _fold[c] ?? c;
  }
  return String.fromCharCodes(out).toLowerCase();
}

/// Key for matching titles between sources: normalised, without punctuation
/// or articles' noise ("The Matrix:" == "the matrix").
String titleKey(String s) =>
    normalizeText(s).replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim().replaceAll(RegExp(r'\s+'), ' ');
