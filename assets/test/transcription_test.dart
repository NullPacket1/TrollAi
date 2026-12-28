import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trolai/models/ai_provider.dart';
import 'package:trolai/services/api_service.dart';

void main() {
  test('audio transcription uses authenticated multipart HTTPS without redirects', () async {
    final client = MockClient((request) async {
      expect(request.url.toString(), 'https://api.openai.com/v1/audio/transcriptions');
      expect(request.followRedirects, isFalse);
      expect(request.maxRedirects, 0);
      expect(request.headers['Authorization'], 'Bearer test-secret');
      expect(request, isA<http.MultipartRequest>());
      final multipart = request as http.MultipartRequest;
      expect(multipart.fields['model'], 'gpt-4o-mini-transcribe');
      expect(multipart.files.single.filename, 'sample.wav');
      return http.Response('{"text":"hello from audio"}', 200);
    });
    final service = ApiService();
    final text = await service.transcribeAudio(
      config: const ProviderConfig(
        kind: ProviderKind.openAI,
        baseUrl: 'https://api.openai.com/v1',
        enabled: true,
      ),
      apiKey: 'test-secret',
      bytes: Uint8List.fromList([1, 2, 3]),
      fileName: 'sample.wav',
      client: client,
    );
    expect(text, 'hello from audio');
    client.close();
    service.close();
  });

  test('audio transcription rejects non-OpenAI providers before sending', () async {
    final service = ApiService();
    await expectLater(
      service.transcribeAudio(
        config: const ProviderConfig(
          kind: ProviderKind.anthropic,
          baseUrl: 'https://api.anthropic.com/v1',
          enabled: true,
        ),
        apiKey: 'test-secret',
        bytes: Uint8List.fromList([1]),
        fileName: 'sample.wav',
      ),
      throwsA(isA<ApiException>()),
    );
    service.close();
  });
}
