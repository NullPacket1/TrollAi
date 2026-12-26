import 'package:flutter_test/flutter_test.dart';
import 'package:trolai/models/ai_provider.dart';

void main() {
  test('model pricing serializes with decimal precision', () {
    const price = ModelPrice(inputUsdPerMillion: 0.25, outputUsdPerMillion: 1.5);
    final restored = ModelPrice.fromJson(price.toJson());
    expect(restored.inputUsdPerMillion, 0.25);
    expect(restored.outputUsdPerMillion, 1.5);
  });

  test('usage record round trips provider, model and token counts', () {
    final createdAt = DateTime.utc(2026, 12, 23, 12);
    final entry = UsageEntry(
      id: 'usage-1',
      connectionName: 'Work key',
      connectionId: 'connection-1',
      modelId: 'model-x',
      inputTokens: 120,
      outputTokens: 80,
      costUsd: 0.00015,
      estimated: false,
      createdAt: createdAt,
    );
    final restored = UsageEntry.fromJson(entry.toJson());
    expect(restored.connectionName, 'Work key');
    expect(restored.connectionId, 'connection-1');
    expect(restored.modelId, 'model-x');
    expect(restored.inputTokens, 120);
    expect(restored.outputTokens, 80);
    expect(restored.costUsd, closeTo(0.00015, 0.000000001));
    expect(restored.createdAt, createdAt);
  });
}
