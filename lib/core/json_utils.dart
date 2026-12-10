// Helpers to read the loosely-typed JSON returned by Xtream panels, where the
// same field can arrive as a string, a number, null or an empty string.

String? asStr(dynamic v) {
  if (v == null) return null;
  final s = v is String ? v : v.toString();
  final t = s.trim();
  return t.isEmpty ? null : t;
}

int? asInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  final s = asStr(v);
  if (s == null) return null;
  return int.tryParse(s) ?? double.tryParse(s)?.toInt();
}

double? asDouble(dynamic v) {
  if (v is num) return v.toDouble();
  final s = asStr(v);
  return s == null ? null : double.tryParse(s.replaceAll(',', '.'));
}

Map<String, dynamic> asMap(dynamic v) =>
    v is Map ? v.map((k, val) => MapEntry(k.toString(), val)) : <String, dynamic>{};

List<dynamic> asList(dynamic v) {
  if (v is List) return v;
  if (v is Map) return v.values.toList();
  return const [];
}
