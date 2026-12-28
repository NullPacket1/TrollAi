class ModelProfile {
  const ModelProfile({
    required this.id,
    required this.name,
    required this.connectionId,
    required this.modelId,
    required this.systemPrompt,
    required this.temperature,
    required this.maxTokens,
  });

  final String id;
  final String name;
  final String connectionId;
  final String modelId;
  final String systemPrompt;
  final double temperature;
  final int maxTokens;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'connectionId': connectionId,
        'modelId': modelId,
        'systemPrompt': systemPrompt,
        'temperature': temperature,
        'maxTokens': maxTokens,
      };

  factory ModelProfile.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString();
    final name = (json['name'] ?? '').toString().trim();
    final connectionId = (json['connectionId'] ?? '').toString();
    final modelId = (json['modelId'] ?? '').toString();
    final systemPrompt = (json['systemPrompt'] ?? '').toString();
    final rawTemperature = json['temperature'];
    final rawMaxTokens = json['maxTokens'];
    if (id.isEmpty || name.isEmpty || connectionId.isEmpty || modelId.isEmpty ||
        id.length > 128 || name.length > 40 || connectionId.length > 128 ||
        modelId.length > 2048 || systemPrompt.length > 50000) {
      throw const FormatException('Invalid saved model profile.');
    }
    final temperature = rawTemperature is num ? rawTemperature.toDouble() : 0.7;
    final maxTokens = rawMaxTokens is num ? rawMaxTokens.toInt() : 2048;
    if (!temperature.isFinite) throw const FormatException('Invalid model profile temperature.');
    return ModelProfile(
      id: id,
      name: name,
      connectionId: connectionId,
      modelId: modelId,
      systemPrompt: systemPrompt,
      temperature: temperature.clamp(0.0, 2.0).toDouble(),
      maxTokens: maxTokens.clamp(256, 32768).toInt(),
    );
  }
}
