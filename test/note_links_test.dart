import 'package:flutter_test/flutter_test.dart';
import 'package:trolai/services/note_links.dart';

void main() {
  test('finds wikilinks and blocks path traversal', () {
    expect(wikiLinks('see [[API]] and [[Setup Guide]] and [[API]]'), {'API', 'Setup Guide'});
    expect(safeNoteName('../../secret'), isNot(contains('/')));
    expect(safeNoteName('..'), '');
    expect(linkedMarkdown('[[A B]]'), '[A B](wiki:A%20B)');
  });

  test('picks only matching notes', () {
    final notes = {'Database': 'sqlite schema', 'Recipes': 'soup'};
    final found = relevantNotes(notes, 'how is the database schema?');
    expect(found, contains('## Database'));
    expect(found, isNot(contains('soup')));
    expect(relevantNotes(notes, 'hi'), isEmpty);
  });
}
