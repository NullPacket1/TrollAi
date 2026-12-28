import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:trolai/core/text_direction.dart';

void main() {
  test('detects Persian, English and code', () {
    expect(textDirectionOf('سلام، Flutter چیه؟'), TextDirection.rtl);
    expect(textDirectionOf('Hello'), TextDirection.ltr);
    expect(textDirectionOf('این کد:\n```\nfinal value = longFunctionName();\n```'), TextDirection.rtl);
    expect(textDirectionOf(''), TextDirection.ltr);
  });
}
