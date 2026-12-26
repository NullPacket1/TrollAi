import 'package:flutter_test/flutter_test.dart';
import 'package:trolai/models/ai_provider.dart';
import 'package:trolai/models/chat_message.dart';

void main() {
  test('provider defaults point to official HTTPS API roots', () {
    expect(ProviderKind.openAI.defaultBaseUrl, 'https://api.openai.com/v1');
    expect(ProviderKind.anthropic.defaultBaseUrl, 'https://api.anthropic.com/v1');
    expect(ProviderKind.openRouter.defaultBaseUrl, 'https://openrouter.ai/api/v1');
    for (final provider in ProviderKind.values) {
      expect(Uri.parse(provider.defaultBaseUrl).scheme, 'https');
    }
  });

  test('chat message survives JSON round trip', () {
    final message = ChatMessage(role: MessageRole.user, content: 'hello');
    final restored = ChatMessage.fromJson(message.toJson());
    expect(restored.id, message.id);
    expect(restored.role, MessageRole.user);
    expect(restored.content, 'hello');
    expect(restored.createdAt, message.createdAt);
  });

  test('chat thread survives JSON round trip with multiple roles', () {
    final thread = ChatThread(
      title: 'Test thread',
      modelId: 'example-model',
      provider: ProviderKind.openRouter.name,
      messages: [
        ChatMessage(role: MessageRole.user, content: 'Question'),
        ChatMessage(role: MessageRole.assistant, content: 'Answer'),
      ],
    );
    final restored = ChatThread.fromJson(thread.toJson());
    expect(restored.id, thread.id);
    expect(restored.title, thread.title);
    expect(restored.provider, thread.provider);
    expect(restored.messages.map((message) => message.role).toList(), [MessageRole.user, MessageRole.assistant]);
  });
}
