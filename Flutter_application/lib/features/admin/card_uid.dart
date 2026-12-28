/// Card UID normalization/validation matching the backend pattern
/// `^([0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$` (uppercase hex only).
final RegExp _cardUidPattern = RegExp(r'^([0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$');

final RegExp _separators = RegExp(r'[\s:\-]');

/// Strips whitespace/colons/dashes and uppercases user input.
String normalizeCardUid(String raw) =>
    raw.replaceAll(_separators, '').toUpperCase();

bool isValidCardUid(String raw) => _cardUidPattern.hasMatch(normalizeCardUid(raw));

String? validateCardUid(String raw) {
  if (raw.trim().isEmpty) return 'Enter the card UID';
  if (!isValidCardUid(raw)) {
    return 'Card UID must be 8, 14 or 20 hex characters '
        '(as printed on the card, e.g. A1B2C3D4)';
  }
  return null;
}

/// Formats a normalized UID into pairs (e.g. "A1B2C3D4" -> "A1 B2 C3 D4").
String formatUidPairs(String uid) {
  final buf = StringBuffer();
  for (var i = 0; i < uid.length; i += 2) {
    if (i > 0) buf.write(' ');
    buf.write(uid.substring(i, i + 2 > uid.length ? uid.length : i + 2));
  }
  return buf.toString();
}
