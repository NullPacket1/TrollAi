enum ProviderKind { openAI, anthropic, openRouter, custom }

extension ProviderKindX on ProviderKind {
  String get label => switch (this) {
        ProviderKind.openAI => 'OpenAI',
        ProviderKind.anthropic => 'Anthropic',
        ProviderKind.openRouter => 'OpenRouter',
        ProviderKind.custom => 'Custom API',
      };

  String get defaultBaseUrl => switch (this) {
        ProviderKind.openAI => 'https://api.openai.com/v1',
        ProviderKind.anthropic => 'https://api.anthropic.com/v1',
        ProviderKind.openRouter => 'https://openrouter.ai/api/v1',
        ProviderKind.custom => 'https://your-endpoint.example/v1',
      };

  String get keyName => name;
}

class ProviderConfig {
  const ProviderConfig({
    required this.kind,
    required this.baseUrl,
    required this.enabled,
    this.label,
  });

  final ProviderKind kind;
  final String baseUrl;
  final bool enabled;
  final String? label;

  String get displayName => label?.trim().isNotEmpty == true ? label!.trim() : kind.label;

  ProviderConfig copyWith({String? baseUrl, bool? enabled, String? label}) => ProviderConfig(
        kind: kind,
        baseUrl: baseUrl ?? this.baseUrl,
        enabled: enabled ?? this.enabled,
        label: label ?? this.label,
      );
}

class ProviderConnection {
  const ProviderConnection({
    required this.id,
    required this.kind,
    required this.name,
    required this.baseUrl,
    required this.enabled,
  });

  final String id;
  final ProviderKind kind;
  final String name;
  final String baseUrl;
  final bool enabled;

  ProviderConfig get config => ProviderConfig(kind: kind, baseUrl: baseUrl, enabled: enabled, label: name);

  ProviderConnection copyWith({String? name, String? baseUrl, bool? enabled}) => ProviderConnection(
        id: id,
        kind: kind,
        name: name ?? this.name,
        baseUrl: baseUrl ?? this.baseUrl,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'name': name,
        'baseUrl': baseUrl,
        'enabled': enabled,
      };

  factory ProviderConnection.fromJson(Map<String, dynamic> json) {
    final kind = ProviderKind.values.firstWhere(
      (value) => value.name == json['kind'],
      orElse: () => ProviderKind.custom,
    );
    final url = (json['baseUrl'] ?? kind.defaultBaseUrl).toString();
    return ProviderConnection(
      id: (json['id'] ?? '').toString(),
      kind: kind,
      name: (json['name'] ?? kind.label).toString(),
      baseUrl: url,
      enabled: json['enabled'] == true,
    );
  }
}

class ModelInfo {
  const ModelInfo({required this.id, required this.provider, this.name, this.contextLength, this.pricing});
  final String id;
  final ProviderKind provider;
  final String? name;
  final int? contextLength;
  final ModelPrice? pricing;

  String get title => name?.isNotEmpty == true ? name! : id;
}

class ModelPrice {
  const ModelPrice({this.inputUsdPerMillion = 0, this.outputUsdPerMillion = 0});
  final double inputUsdPerMillion;
  final double outputUsdPerMillion;

  Map<String, dynamic> toJson() => {
        'inputUsdPerMillion': inputUsdPerMillion,
        'outputUsdPerMillion': outputUsdPerMillion,
      };

  factory ModelPrice.fromJson(Map<String, dynamic> json) => ModelPrice(
        inputUsdPerMillion: (json['inputUsdPerMillion'] as num?)?.toDouble() ?? 0,
        outputUsdPerMillion: (json['outputUsdPerMillion'] as num?)?.toDouble() ?? 0,
      );
}

class UsageEntry {
  const UsageEntry({
    required this.id,
    required this.connectionName,
    required this.connectionId,
    required this.modelId,
    required this.inputTokens,
    required this.outputTokens,
    required this.costUsd,
    required this.estimated,
    required this.createdAt,
  });

  final String id;
  final String connectionName;
  final String connectionId;
  final String modelId;
  final int inputTokens;
  final int outputTokens;
  final double costUsd;
  final bool estimated;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'connectionName': connectionName,
        'connectionId': connectionId,
        'modelId': modelId,
        'inputTokens': inputTokens,
        'outputTokens': outputTokens,
        'costUsd': costUsd,
        'estimated': estimated,
        'createdAt': createdAt.toIso8601String(),
      };

  factory UsageEntry.fromJson(Map<String, dynamic> json) => UsageEntry(
        id: (json['id'] ?? '').toString(),
        connectionName: (json['connectionName'] ?? 'Provider').toString(),
        connectionId: (json['connectionId'] ?? '').toString(),
        modelId: (json['modelId'] ?? '').toString(),
        inputTokens: (json['inputTokens'] as num?)?.toInt() ?? 0,
        outputTokens: (json['outputTokens'] as num?)?.toInt() ?? 0,
        costUsd: (json['costUsd'] as num?)?.toDouble() ?? 0,
        estimated: json['estimated'] == true,
        createdAt: DateTime.tryParse((json['createdAt'] ?? '').toString()) ?? DateTime.now(),
      );
}
