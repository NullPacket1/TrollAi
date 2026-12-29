final _wikiLink = RegExp(r'\[\[([^\[\]\n|]+)\]\]');

/// Note names referenced as [[Name]].
Set<String> wikiLinks(String text) => {for (final m in _wikiLink.allMatches(text)) safeNoteName(m.group(1)!)}..remove('');

/// Removes characters that are unsafe in file names, including path separators.
String safeNoteName(String name) =>
    name.replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), ' ').trim().replaceFirst(RegExp(r'^\.+'), '').trim();

/// Turns [[Name]] into a Markdown link for the preview.
String linkedMarkdown(String text) => text.replaceAllMapped(
    _wikiLink, (m) => '[${m.group(1)}](wiki:${Uri.encodeComponent(safeNoteName(m.group(1)!))})');

/// Up to three notes that share words with the question, trimmed to save tokens.
String relevantNotes(Map<String, String> notes, String question) {
  final words = RegExp(r'[\p{L}\p{N}_]{3,}', unicode: true)
      .allMatches(question.toLowerCase())
      .map((m) => m.group(0)!)
      .toSet();
  final scores = <String, int>{};
  notes.forEach((name, body) {
    final title = name.toLowerCase();
    final text = body.toLowerCase();
    var score = 0;
    for (final word in words) {
      if (title.contains(word)) {
        score += 3;
      } else if (text.contains(word)) {
        score += 1;
      }
    }
    if (score >= 2) scores[name] = score;
  });
  final best = scores.keys.toList()..sort((a, b) => scores[b]!.compareTo(scores[a]!));
  return best.take(3).map((name) {
    final body = notes[name]!;
    return '## $name\n${body.length > 2000 ? '${body.substring(0, 2000)}\n[note shortened]' : body}';
  }).join('\n\n');
}
