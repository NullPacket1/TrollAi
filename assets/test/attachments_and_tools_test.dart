import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trolai/models/ai_provider.dart';
import 'package:trolai/models/chat_message.dart';
import 'package:trolai/services/api_service.dart';

void main() {
  const config = ProviderConfig(
    kind: ProviderKind.openAI,
    baseUrl: 'https://api.example.test/v1',
    enabled: true,
  );

  test('image and text attachments survive serialization', () {
    final message = ChatMessage(
      role: MessageRole.user,
      content: 'Describe this',
      attachments: [
        ChatAttachment(
          name: 'photo.png',
          mimeType: 'image/png',
          base64Data: base64Encode([1, 2, 3]),
        ),
        ChatAttachment(
          name: 'notes.txt',
          mimeType: 'text/plain',
          extractedText: 'A few notes',
        ),
      ],
    );

    final restored = ChatMessage.fromJson(message.toJson());
    expect(restored.attachments, hasLength(2));
    expect(restored.attachments.first.isImage, isTrue);
    expect(restored.attachments.first.byteLength, 3);
    expect(restored.attachments.last.extractedText, 'A few notes');
  });

  test('invalid image data in a backup is rejected', () {
    expect(
      () => ChatAttachment.fromJson({
        'name': 'bad.png',
        'mimeType': 'image/png',
        'base64Data': 'not-valid-base64!',
      }),
      throwsFormatException,
    );
  });

  test('OpenAI-compatible request contains an image data URL and extracted text', () async {
    final api = ApiService(client: MockClient.streaming((request, _) async {
      final body = jsonDecode((request as http.Request).body) as Map<String, dynamic>;
      final messages = body['messages'] as List<dynamic>;
      final user = messages.last as Map<String, dynamic>;
      final content = user['content'] as List<dynamic>;
      expect(content.any((part) =>
          part is Map &&
          part['type'] == 'image_url' &&
          (part['image_url'] as Map)['url'] == 'data:image/png;base64,AQID'), isTrue);
      expect(content.any((part) => part is Map && (part['text']?.toString().contains('searchable words') ?? false)), isTrue);
      const sse = 'data: {"choices":[{"delta":{"content":"Seen"}}]}\n\ndata: [DONE]\n\n';
      return http.StreamedResponse(Stream.value(utf8.encode(sse)), 200);
    }));
    addTearDown(api.close);

    final output = await api.streamChat(
      config: config,
      apiKey: 'key',
      model: 'vision-model',
      messages: [
        ChatMessage(
          role: MessageRole.user,
          content: 'Look at this',
          attachments: [
            ChatAttachment(name: 'photo.png', mimeType: 'image/png', base64Data: base64Encode([1, 2, 3])),
            ChatAttachment(name: 'notes.txt', mimeType: 'text/plain', extractedText: 'searchable words'),
          ],
        ),
      ],
      systemPrompt: '',
      toolsEnabled: false,
    ).toList();

    expect(output.join(), 'Seen');
  });

  test('OpenAI-compatible local calculator tool call is resolved safely', () async {
    var requestCount = 0;
    final api = ApiService(client: MockClient.streaming((request, _) async {
      final body = jsonDecode((request as http.Request).body) as Map<String, dynamic>;
      requestCount++;
      if (requestCount == 1) {
        expect(body['tools'], isA<List>());
        const toolEvent = 'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","type":"function","function":{"name":"calculate","arguments":"{\\"expression\\":\\"6*7\\"}"}}]}}]}\n\ndata: [DONE]\n\n';
        return http.StreamedResponse(Stream.value(utf8.encode(toolEvent)), 200);
      }

      final messages = body['messages'] as List<dynamic>;
      final toolMessage = messages.last as Map<String, dynamic>;
      expect(toolMessage['role'], 'tool');
      expect(toolMessage['tool_call_id'], 'call_1');
      expect(toolMessage['content'].toString(), contains('42.0'));
      const finalEvent = 'data: {"choices":[{"delta":{"content":"The result is 42."}}]}\n\ndata: [DONE]\n\n';
      return http.StreamedResponse(Stream.value(utf8.encode(finalEvent)), 200);
    }));
    addTearDown(api.close);

    final output = await api.streamChat(
      config: config,
      apiKey: 'key',
      model: 'tool-model',
      messages: [ChatMessage(role: MessageRole.user, content: 'Calculate 6 times 7')],
      systemPrompt: '',
      toolsEnabled: true,
    ).toList();

    expect(requestCount, 2);
    expect(output.join(), 'The result is 42.');
  });
}
