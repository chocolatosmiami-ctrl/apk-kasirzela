/// Explicit wrapping avoids thermal-printer auto-wrap and split columns.
List<String> kitchenLines(String value, int width) {
  if (width < 1) throw ArgumentError.value(width, 'width');
  final words = value
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
      .trim()
      .split(RegExp(r'\s+'));
  final lines = <String>[];
  var line = '';
  for (var word in words) {
    if (word.isEmpty) continue;
    if (line.isNotEmpty && line.length + word.length + 1 > width) {
      lines.add(line);
      line = '';
    }
    while (word.length > width) {
      lines.add(word.substring(0, width));
      word = word.substring(width);
    }
    if (word.isNotEmpty) line = line.isEmpty ? word : '$line $word';
  }
  if (line.isNotEmpty) lines.add(line);
  return lines.isEmpty ? [''] : lines;
}

String kitchenTableLabel(String value) {
  final name = value.trim();
  return RegExp(r'^meja\b', caseSensitive: false).hasMatch(name)
      ? name
      : 'Meja $name';
}
