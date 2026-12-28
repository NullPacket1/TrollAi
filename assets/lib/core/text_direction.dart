import 'dart:ui' show TextDirection;

final _code = RegExp(r'```[\s\S]*?```|`[^`\n]*`');
final _rtl = RegExp(r'[\u0590-\u05FF\u0621-\u064A\u066E-\u06D3]');
final _latin = RegExp(r'[A-Za-z]');

/// Right-to-left when the prose, ignoring code, is mostly Persian or similar.
/// English technical words inside a Persian sentence do not flip it.
TextDirection textDirectionOf(String text) {
  final prose = text.replaceAll(_code, ' ');
  final rtl = _rtl.allMatches(prose).length;
  return rtl > 0 && rtl * 2 >= _latin.allMatches(prose).length ? TextDirection.rtl : TextDirection.ltr;
}
