Map<String, dynamic> asJsonMap(Object? value, {bool deepCopy = false}) {
  if (value is! Map) return <String, dynamic>{};
  return <String, dynamic>{
    for (final entry in value.entries)
      if (entry.key is String)
        entry.key as String: deepCopy
            ? cloneJsonValue(entry.value)
            : entry.value,
  };
}

List<Object?> asJsonList(Object? value) =>
    value is List ? List<Object?>.from(value) : const [];

List<String> asStringList(Object? value) =>
    asJsonList(value).map(asTrimmedString).where((s) => s.isNotEmpty).toList();

String asTrimmedString(Object? value, {String fallback = ''}) =>
    value is String && value.trim().isNotEmpty ? value.trim() : fallback;

String asNonBlankString(Object? value, {String fallback = ''}) =>
    value is String && value.trim().isNotEmpty ? value : fallback;

String? asNullableTrimmedString(Object? value) {
  final text = asTrimmedString(value);
  return text.isEmpty ? null : text;
}

/// Cleans historical UTF-8/GBK mojibake in legacy imported course titles.
/// Keep this out of generic string readers so paths, IDs and hashes stay exact.
String cleanLegacyMojibake(String value) =>
    value.replaceAll(' 鈥?', ' — ').replaceAll('鈥?', '—').replaceAll('â€”', '—');

int asInt(Object? value, {int fallback = 0}) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? fallback;

double asDouble(Object? value, {double fallback = 0}) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? fallback;

double? asOptionalDouble(Object? value) {
  if (value == null) return null;
  return value is num ? value.toDouble() : double.tryParse('$value');
}

double? asPositiveDouble(Object? raw) {
  final value = asDouble(raw);
  return value.isFinite && value > 0 ? value : null;
}

bool asBool(Object? value, {bool fallback = false}) =>
    value is bool ? value : fallback;

Map<String, dynamic> withoutKnownKeys(
  Map<String, dynamic> map,
  Set<String> knownKeys,
) => <String, dynamic>{
  for (final entry in map.entries)
    if (!knownKeys.contains(entry.key)) entry.key: cloneJsonValue(entry.value),
};

Map<String, dynamic> cloneJsonMap(Map<String, dynamic>? value) =>
    value == null ? <String, dynamic>{} : withoutKnownKeys(value, const {});

Object? cloneJsonValue(Object? value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries)
        if (entry.key is String)
          entry.key as String: cloneJsonValue(entry.value),
    };
  }
  if (value is List) return value.map(cloneJsonValue).toList();
  return value;
}
