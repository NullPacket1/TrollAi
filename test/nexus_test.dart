import 'package:flutter_test/flutter_test.dart';
import 'package:trolai/services/nexus.dart';

void main() {
  test('retrieves only from the given sources', () {
    final found = retrieve({'bio': 'cells divide'}, 'how do cells divide');
    expect(found.map((p) => p.source), everyElement('bio'));
    expect(retrieve({}, 'cells'), isEmpty);
  });

  test('rejects missing or invented citations', () {
    expect(verified('Cells divide [S1]', 1), 'Cells divide [S1]');
    expect(verified('Cells divide [S4]', 1), insufficient);
    expect(verified('Cells divide', 1), insufficient);
  });
}
