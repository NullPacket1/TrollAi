import 'package:flutter_test/flutter_test.dart';
import 'package:trolai/models/model_profile.dart';

void main() {
  group('ModelProfile', () {
    test('round trips through JSON', () {
      const profile = ModelProfile(
        id: 'profile-1',
        name: 'Coding',
        connectionId: 'provider-1',
        modelId: 'model-x',
        systemPrompt: 'Be concise.',
        temperature: 0.4,
        maxTokens: 4096,
      );
      final restored = ModelProfile.fromJson(profile.toJson());
      expect(restored.id, profile.id);
      expect(restored.name, profile.name);
      expect(restored.connectionId, profile.connectionId);
      expect(restored.modelId, profile.modelId);
      expect(restored.systemPrompt, profile.systemPrompt);
      expect(restored.temperature, profile.temperature);
      expect(restored.maxTokens, profile.maxTokens);
    });

    test('rejects malformed or oversized identity fields', () {
      expect(
        () => ModelProfile.fromJson({'id': '', 'name': 'Invalid'}),
        throwsFormatException,
      );
    });

    test('clamps generation settings to supported ranges', () {
      final profile = ModelProfile.fromJson({
        'id': 'profile-2',
        'name': 'Safe defaults',
        'connectionId': 'provider-1',
        'modelId': 'model-x',
        'systemPrompt': '',
        'temperature': 9.0,
        'maxTokens': 100000,
      });
      expect(profile.temperature, 2.0);
      expect(profile.maxTokens, 32768);
    });
  });
}
