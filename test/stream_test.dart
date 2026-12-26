import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trolai/models/ai_provider.dart';
import 'package:trolai/models/chat_message.dart';
import 'package:trolai/services/api_service.dart';

void main() {
  test('parses OpenAI SSE deltas', () async {
    final api = ApiService(client: MockClient.streaming((request, _) async {
      expect(request.headers['Authorization'], 'Bearer test');
      expect(request.followRedirects, isFalse);
      const sse = 'data: {"choices":[{"delta":{"content":"Hi"}}]}\n\ndata: [DONE]\n\n';
      return http.StreamedResponse(Stream.value(utf8.encode(sse)), 200);
    }));
    final parts = await api.streamChat(
      config: const ProviderConfig(kind: ProviderKind.openAI, baseUrl: 'https://x.test/v1', enabled: true),
      apiKey: 'test',
      model: 'm',
      messages: [ChatMessage(role: MessageRole.user, content: 'Hello')],
      systemPrompt: '',
    ).toList();
    expect(parts, ['Hi']);
  });

  test('parses Anthropic content block deltas', () async {
    final api = ApiService(client: MockClient.streaming((request, _) async {
      expect(request.headers['x-api-key'], 'anthropic-test');
      expect(request.headers['anthropic-version'], '2023-06-01');
      const sse = 'event: content_block_delta\ndata: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hello"}}\n\n';
      return http.StreamedResponse(Stream.value(utf8.encode(sse)), 200);
    }));
    final parts = await api.streamChat(
      config: const ProviderConfig(kind: ProviderKind.anthropic, baseUrl: 'https://api.anthropic.com/v1', enabled: true),
      apiKey: 'anthropic-test',
      model: 'claude-test',
      messages: [ChatMessage(role: MessageRole.user, content: 'Hello')],
      systemPrompt: '',
    ).toList();
    expect(parts, ['Hello']);
  });

  test('rejects empty message history before making a request', () async {
    final api = ApiService(client: MockClient((_) async => http.Response('{}', 200)));
    await expectLater(
      api.streamChat(
        config: const ProviderConfig(kind: ProviderKind.openAI, baseUrl: 'https://x.test/v1', enabled: true),
        apiKey: 'test',
        model: 'm',
        messages: const [],
        systemPrompt: '',
      ).toList(),
      throwsA(isA<ApiException>()),
    );
  });
}
