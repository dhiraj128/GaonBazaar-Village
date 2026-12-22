/// Shared barcode normalization and pack-size formatting helpers.
/// Matches backend `app/services/barcode_service.py` rules identically.
const List<String> kQuickPackSizeChips = <String>[
  '1 pack',
  '20 g',
  '50 g',
  '100 g',
  '250 g',
  '500 g',
  '1 kg',
  '1 L',
];

String normalizeBarcode(String? raw) {
  if (raw == null) return '';
  return raw.trim().replaceAll(RegExp(r'\D+'), '');
}

String formatPackSizeLabel(String? rawUnit) {
  final s = (rawUnit ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
  if (s.isEmpty || s.toLowerCase() == '1 unit' || s.toLowerCase() == 'unit') {
    return '1 pack';
  }
  final lower = s.toLowerCase();
  if (lower == '1 pack' || lower == 'pack' || lower == '1 pkt' || lower == '1 packet') {
    return '1 pack';
  }
  if (RegExp(r'^1\s*pack\s*\(.+\)$', caseSensitive: false).hasMatch(s)) {
    return s;
  }
  final m = RegExp(
    r'^(\d+(?:\.\d+)?)\s*(kg|g|gm|gms|grams?|mg|ml|l|ltr|litre|liters?|pcs?|pieces?|pack|packets?)$',
    caseSensitive: false,
  ).firstMatch(s);
  if (m != null) {
    final numStr = m.group(1)!;
    final u = m.group(2)!.toLowerCase();
    if (u == 'g' || u == 'gm' || u == 'gms' || u.startsWith('gram')) {
      return '1 pack ($numStr g)';
    }
    if (u == 'kg') {
      return numStr == '1' ? '1 kg' : '1 pack ($numStr kg)';
    }
    if (u == 'mg') {
      return '1 pack ($numStr mg)';
    }
    if (u == 'ml') {
      return '1 pack ($numStr ml)';
    }
    if (u == 'l' || u == 'ltr' || u.startsWith('lit')) {
      return numStr == '1' ? '1 L' : '1 pack ($numStr L)';
    }
    if (u.startsWith('pc') || u.startsWith('piece')) {
      return numStr == '1' ? '1 pc' : '$numStr pcs';
    }
    return numStr == '1' ? '1 pack' : '$numStr packs';
  }
  return s;
}
