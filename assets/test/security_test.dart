import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trolai/models/ai_provider.dart';
import 'package:trolai/services/api_service.dart';
import 'package:trolai/models/chat_message.dart';

void main() {
  test('model discovery does not follow redirects with API credentials', () async {
    final api = ApiService(client: MockClient((request) async {
      expect(request.followRedirects, isFalse);
      expect(request.maxRedirects, 0);
      expect(request.headers['Authorization'], 'Bearer secret');
      return http.Response('', 302, headers: {'location': 'https://other.example/models'});
    }));

    await expectLater(
      api.fetchModels(
        const ProviderConfig(kind: ProviderKind.openAI, baseUrl: 'https://api.example/v1', enabled: true),
        'secret',
      ),
      throwsA(isA<ApiException>()),
    );
  });

  test('model discovery parses valid model IDs and context lengths', () async {
    final api = ApiService(client: MockClient((request) async {
      expect(request.url.path, '/v1/models');
      return http.Response('{"data":[{"id":"model-b","context_length":32000},{"id":"model-a"}]}', 200);
    }));
    final models = await api.fetchModels(
      const ProviderConfig(kind: ProviderKind.openAI, baseUrl: 'https://api.example/v1', enabled: true),
      'test-key',
    );
    expect(models.map((model) => model.id).toList(), ['model-a', 'model-b']);
    expect(models.last.contextLength, 32000);
  });

  test('provider error messages redact bearer credentials', () async {
    final api = ApiService(client: MockClient((request) async => http.Response('Bearer super-secret-key invalid', 401)));
    await expectLater(
      api.fetchModels(
        const ProviderConfig(kind: ProviderKind.openAI, baseUrl: 'https://api.example/v1', enabled: true),
        'super-secret-key',
      ),
      throwsA(isA<ApiException>().having((error) => error.message, 'message', isNot(contains('super-secret-key')))),
    );
  });
  test('rejects insecure HTTP endpoints before making a request', () async {
    var sent = false;
    final api = ApiService(client: MockClient((request) async {
      sent = true;
      return http.Response('{"data":[]}', 200);
    }));

    await expectLater(
      api.fetchModels(
        const ProviderConfig(kind: ProviderKind.openAI, baseUrl: 'http://api.example/v1', enabled: true),
        'test-key',
      ),
      throwsA(isA<ApiException>()),
    );
    expect(sent, isFalse);
  });

  test('chat requests do not follow redirects carrying credentials', () async {
    final api = ApiService(client: MockClient.streaming((request, _) async {
      expect(request.url.path, '/v1/chat/completions');
      expect(request.followRedirects, isFalse);
      expect(request.maxRedirects, 0);
      expect(request.headers['Authorization'], 'Bearer test-secret');
      return http.StreamedResponse(Stream<List<int>>.empty(), 307, headers: {'location': 'https://other.example/v1/chat/completions'});
    }));

    await expectLater(
      api.streamChat(
        config: const ProviderConfig(kind: ProviderKind.openAI, baseUrl: 'https://api.example/v1', enabled: true),
        apiKey: 'test-secret',
        model: 'test-model',
        messages: [ChatMessage(role: MessageRole.user, content: 'hello')],
        systemPrompt: '',
      ).toList(),
      throwsA(isA<ApiException>()),
    );
  });

  test('provider error messages redact arbitrary configured API keys', () async {
    const secret = 'custom-token-value-987654321';
    final api = ApiService(client: MockClient((request) async =>
        http.Response('{"error":{"message":"Invalid token $secret"}}', 401)));
    addTearDown(api.close);

    await expectLater(
      api.fetchModels(
        const ProviderConfig(kind: ProviderKind.custom, baseUrl: 'https://api.example/v1', enabled: true),
        secret,
      ),
      throwsA(isA<ApiException>().having(
        (error) => error.message,
        'message',
        allOf(contains('[redacted-key]'), isNot(contains(secret))),
      )),
    );
  });

  test('OpenRouter model prices are converted from per-token to per-million rates', () async {
    final api = ApiService(client: MockClient((request) async {
      expect(request.url.path, '/api/v1/models');
      return http.Response(
        '{"data":[{"id":"vendor/model-x","context_length":64000,"pricing":{"prompt":"0.000002","completion":"0.000008"}}]}',
        200,
      );
    }));
    addTearDown(api.close);

    final models = await api.fetchModels(
      const ProviderConfig(kind: ProviderKind.openRouter, baseUrl: 'https://openrouter.ai/api/v1', enabled: true),
      'test-key',
    );

    expect(models, hasLength(1));
    expect(models.single.contextLength, 64000);
    expect(models.single.pricing?.inputUsdPerMillion, closeTo(2, 0.000001));
    expect(models.single.pricing?.outputUsdPerMillion, closeTo(8, 0.000001));
  });

  test('Anthropic model catalogue follows pagination cursors', () async {
    var calls = 0;
    final api = ApiService(client: MockClient((request) async {
      calls++;
      expect(request.headers['x-api-key'], 'anthropic-key');
      if (calls == 1) {
        expect(request.url.queryParameters['limit'], '1000');
        return http.Response('{"data":[{"id":"claude-a"}],"has_more":true,"last_id":"claude-a"}', 200);
      }
      expect(request.url.queryParameters['after_id'], 'claude-a');
      return http.Response('{"data":[{"id":"claude-b"}],"has_more":false}', 200);
    }));
    addTearDown(api.close);

    final models = await api.fetchModels(
      const ProviderConfig(kind: ProviderKind.anthropic, baseUrl: 'https://api.anthropic.com/v1', enabled: true),
      'anthropic-key',
    );
    expect(calls, 2);
    expect(models.map((model) => model.id).toList(), ['claude-a', 'claude-b']);
  });

}
