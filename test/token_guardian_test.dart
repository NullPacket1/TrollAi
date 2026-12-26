import 'package:flutter_test/flutter_test.dart';
import 'package:trolai/models/chat_message.dart';
import 'package:trolai/services/token_guardian.dart';

void main() {
  ChatMessage file(String text) => ChatMessage(
      role: MessageRole.user,
      content: 'read',
      attachments: [ChatAttachment(name: 'a.txt', mimeType: 'text/plain', extractedText: text)]);
  List<ChatMessage> longChat(String last) => [
        ChatMessage(role: MessageRole.assistant, content: 'x' * 3000),
        for (var i = 0; i < 8; i++) ChatMessage(role: MessageRole.user, content: 'ok'),
        ChatMessage(role: MessageRole.user, content: last),
      ];

  test('keeps only the latest copy of a repeated file', () {
    final text = 'y' * 1000;
    final input = [file(text), file(text)];
    final out = TokenGuardian().optimize(input);
    expect(out.last.attachments.single.extractedText, text);
    expect(out.first.attachments.single.extractedText, isNot(text));
    expect(input.first.attachments.single.extractedText, text);
  });

  test('aggressive mode respects Quality Lock', () {
    final guardian = TokenGuardian()..aggressive = true;
    expect(guardian.optimize(longChat('next')).first.content.length, lessThan(3000));
    expect(guardian.optimize(longChat('as you said above')).first.content.length, 3000);
  });

  test('disabled guardian changes nothing', () {
    final input = longChat('next');
    expect((TokenGuardian()..enabled = false).optimize(input), same(input));
  });
}
