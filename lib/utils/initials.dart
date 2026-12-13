/// What stands in for a user without a picture: the first letters of the first
/// two words of their name, or the first two letters if it is a single word.
String initialsOf(String name) {
  final words = name
      .split(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true))
      .where((word) => word.isNotEmpty)
      .toList();
  final Iterable<int> letters = switch (words.length) {
    // Nothing but symbols or emoji: show the first one
    0 => name.trim().runes.take(1),
    1 => words.first.runes.take(2),
    _ => [words[0].runes.first, words[1].runes.first],
  };
  if (letters.isEmpty) return '?';
  return String.fromCharCodes(letters).toUpperCase();
}
