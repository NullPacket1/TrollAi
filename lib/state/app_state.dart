import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/ai_provider.dart';
import '../models/chat_message.dart';
import '../models/model_profile.dart';
import '../services/api_service.dart';
import '../services/chat_database.dart';
import '../services/provider_endpoint.dart';

class AppState extends ChangeNotifier {
  AppState(this.api, {ChatDatabase? database})
      : database = database ?? ChatDatabase();

  final ApiService api;
  final ChatDatabase database;
  static const FlutterSecureStorage _secure = FlutterSecureStorage();
  static const _uuid = Uuid();

  SharedPreferences? _prefs;
  final List<ProviderConnection> _connections = [];
  final Map<String, String> _profileKeys = {};
  final Map<String, List<ModelInfo>> _models = {};
  final Map<String, String> _selectedModels = {};
  final List<ChatThread> _threads = [];
  final Map<String, ModelPrice> _prices = {};
  final List<UsageEntry> _usage = [];
  final Set<String> _favoriteModels = {};
  final List<ModelProfile> _modelProfiles = [];
  Future<void> _threadWriteQueue = Future<void>.value();

  String? selectedConnectionId;
  String systemPrompt = 'You are a helpful, clear, and thoughtful assistant.';
  double temperature = 0.7;
  int maxTokens = 2048;
  bool isReady = false;
  bool isDarkTheme = true;
  bool voiceEnabled = true;
  bool toolsEnabled = true;
  String? lastStorageError;

  List<ProviderConnection> get connections => List.unmodifiable(_connections);
  List<ChatThread> get threads => List.unmodifiable(_threads);
  List<UsageEntry> get usage => List.unmodifiable(_usage);
  List<ModelProfile> get modelProfiles => List.unmodifiable(_modelProfiles);
  List<ModelInfo> get models => List.unmodifiable(_models[selectedConnectionId] ?? const []);
  List<ModelInfo> modelsForConnection(String id) => List.unmodifiable(_models[id] ?? const []);
  ProviderConnection? get selectedConnection => connectionById(selectedConnectionId);
  ProviderKind get selectedProvider => selectedConnection?.kind ?? ProviderKind.openAI;
  String get selectedModel => _selectedModels[selectedConnectionId] ?? '';
  bool get hasSelectedKey => selectedConnectionId != null && hasKey(selectedConnectionId!);

  ProviderConnection? connectionById(String? id) {
    if (id == null) return null;
    for (final connection in _connections) {
      if (connection.id == id) return connection;
    }
    return null;
  }

  List<ProviderConnection> connectionsFor(ProviderKind kind) =>
      List.unmodifiable(_connections.where((connection) => connection.kind == kind));

  bool hasKey(String connectionId) => (_profileKeys[connectionId] ?? '').isNotEmpty;
  String keyFor(String connectionId) => _profileKeys[connectionId] ?? '';
  ProviderConfig configForConnection(String id) =>
      connectionById(id)?.config ?? (throw StateError('Provider profile was deleted.'));

  ModelPrice priceFor(String connectionId, String modelId) =>
      _prices[_priceKey(connectionId, modelId)] ?? const ModelPrice();

  double get totalCostUsd => _usage.fold(0, (sum, entry) => sum + entry.costUsd);
  bool isFavoriteModel(String connectionId, String modelId) => _favoriteModels.contains(_favoriteKey(connectionId, modelId));
  int get totalInputTokens => _usage.fold(0, (sum, entry) => sum + entry.inputTokens);
  int get totalOutputTokens => _usage.fold(0, (sum, entry) => sum + entry.outputTokens);

  Future<void> initialize() async {
    _prefs = await SharedPreferences.getInstance();
    api.guardian.attach(_prefs!);
    isDarkTheme = _prefs!.getBool('ui.darkTheme') ?? true;
    voiceEnabled = _prefs!.getBool('voice.enabled') ?? true;
    toolsEnabled = _prefs!.getBool('tools.enabled') ?? true;
    systemPrompt = _prefs!.getString('system.prompt') ?? systemPrompt;
    temperature = (_prefs!.getDouble('chat.temperature') ?? 0.7).clamp(0.0, 2.0).toDouble();
    maxTokens = (_prefs!.getInt('chat.maxTokens') ?? 2048).clamp(256, 32768).toInt();

    await _loadConnections();
    await _loadModelCatalogs();
    await _loadPricesAndUsage();
    await _loadFavorites();
    await _loadModelProfiles();
    await _loadChatsAndMigrateLegacy();

    final storedSelected = _prefs!.getString('selected.connection');
    final storedConnection = connectionById(storedSelected);
    selectedConnectionId = storedConnection != null && storedConnection.enabled && hasKey(storedConnection.id)
        ? storedConnection.id
        : _connections.where((c) => c.enabled && hasKey(c.id)).firstOrNull?.id;
    if (selectedConnectionId != null && (_selectedModels[selectedConnectionId] ?? '').isEmpty) {
      final available = _models[selectedConnectionId] ?? const <ModelInfo>[];
      if (available.isNotEmpty) _selectedModels[selectedConnectionId!] = available.first.id;
    }
    isReady = true;
    notifyListeners();
  }

  Future<void> _loadConnections() async {
    final stored = _prefs!.getString('provider.connections');
    if (stored != null) {
      try {
        final values = jsonDecode(stored) as List<dynamic>;
        for (final value in values.whereType<Map>()) {
          final connection = ProviderConnection.fromJson(Map<String, dynamic>.from(value));
          if (connection.id.isNotEmpty && !_connections.any((item) => item.id == connection.id)) {
            _connections.add(connection);
          }
        }
      } catch (_) {
        await _prefs!.remove('provider.connections');
      }
    }

    // Migrate the original one-key-per-provider format without exposing or exporting secrets.
    if (_connections.isEmpty) {
      for (final kind in ProviderKind.values) {
        final baseUrl = _prefs!.getString('provider.${kind.keyName}.base') ?? kind.defaultBaseUrl;
        final enabled = _prefs!.getBool('provider.${kind.keyName}.enabled') ?? false;
        final legacyLabel = _prefs!.getString('provider.${kind.keyName}.label');
        String? legacyKey;
        try {
          legacyKey = await _secure.read(key: 'api.${kind.keyName}');
        } catch (error) {
          lastStorageError = 'Secure storage could not be opened: $error';
        }
        if ((legacyKey ?? '').isNotEmpty || enabled || kind != ProviderKind.custom) {
          final id = 'legacy_${kind.keyName}';
          final connection = ProviderConnection(
            id: id,
            kind: kind,
            name: legacyLabel?.trim().isNotEmpty == true ? legacyLabel!.trim() : kind.label,
            baseUrl: baseUrl,
            enabled: enabled && (legacyKey ?? '').isNotEmpty,
          );
          _connections.add(connection);
          final oldModels = _prefs!.getString('models.${kind.keyName}');
          if (oldModels != null) await _prefs!.setString('models.$id', oldModels);
          final oldSelectedProvider = _prefs!.getString('selected.provider');
          if (oldSelectedProvider == kind.name) {
            final oldSelectedModel = _prefs!.getString('selected.model');
            if (oldSelectedModel != null) await _prefs!.setString('selected.model.$id', oldSelectedModel);
          }
          if ((legacyKey ?? '').isNotEmpty) {
            _profileKeys[id] = legacyKey!;
            await _secure.write(key: 'profile.key.$id', value: legacyKey);
            await _secure.delete(key: 'api.${kind.keyName}');
          }
        }
      }
      await _persistConnections();
    } else {
      for (final connection in _connections) {
        try {
          final key = await _secure.read(key: 'profile.key.${connection.id}');
          if (key != null && key.isNotEmpty) _profileKeys[connection.id] = key;
        } catch (error) {
          lastStorageError = 'Secure storage could not be opened: $error';
        }
      }
    }
  }

  Future<void> _loadModelCatalogs() async {
    for (final connection in _connections) {
      final raw = _prefs!.getString('models.${connection.id}');
      if (raw != null) {
        try {
          final list = jsonDecode(raw) as List<dynamic>;
          _models[connection.id] = list.whereType<Map>().map((item) => ModelInfo(
                id: (item['id'] ?? '').toString(),
                name: item['name']?.toString(),
                provider: connection.kind,
                contextLength: item['contextLength'] is num ? (item['contextLength'] as num).toInt() : null,
              )).where((model) => model.id.isNotEmpty).toList();
        } catch (_) {
          await _prefs!.remove('models.${connection.id}');
        }
      }
      final selected = _prefs!.getString('selected.model.${connection.id}');
      if (selected != null) _selectedModels[connection.id] = selected;
    }
  }

  Future<void> _loadPricesAndUsage() async {
    final rawPrices = _prefs!.getString('usage.prices');
    if (rawPrices != null) {
      try {
        final decoded = jsonDecode(rawPrices) as Map<String, dynamic>;
        for (final entry in decoded.entries) {
          _prices[entry.key] = ModelPrice.fromJson(Map<String, dynamic>.from(entry.value as Map));
        }
      } catch (_) {
        await _prefs!.remove('usage.prices');
      }
    }
    final rawUsage = _prefs!.getString('usage.entries');
    if (rawUsage != null) {
      try {
        final decoded = jsonDecode(rawUsage) as List<dynamic>;
        _usage.addAll(decoded.whereType<Map>().map((item) => UsageEntry.fromJson(Map<String, dynamic>.from(item))));
      } catch (_) {
        await _prefs!.remove('usage.entries');
      }
    }
  }

  Future<void> _loadFavorites() async {
    final raw = _prefs!.getString('models.favorites');
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _favoriteModels.addAll(decoded.whereType<String>().where((value) => value.length <= 512));
      }
    } catch (_) {
      await _prefs!.remove('models.favorites');
    }
  }

  Future<void> toggleFavoriteModel(String connectionId, String modelId) async {
    final key = _favoriteKey(connectionId, modelId);
    if (!_favoriteModels.add(key)) _favoriteModels.remove(key);
    await _prefs!.setString('models.favorites', jsonEncode(_favoriteModels.toList()));
    notifyListeners();
  }

  Future<void> _loadModelProfiles() async {
    final raw = _prefs!.getString('model.profiles');
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) throw const FormatException('Model profiles must be a list.');
      final loadedIds = <String>{};
      final loadedNames = <String>{};
      for (final item in decoded.whereType<Map>().take(100)) {
        try {
          final profile = ModelProfile.fromJson(Map<String, dynamic>.from(item));
          final normalizedName = profile.name.toLowerCase();
          if (connectionById(profile.connectionId) == null ||
              !loadedIds.add(profile.id) ||
              !loadedNames.add(normalizedName)) {
            continue;
          }
          _modelProfiles.add(profile);
        } on FormatException {
          // Skip one damaged profile without discarding the other valid presets.
        }
      }
      if (_modelProfiles.length != decoded.length) {
        if (_modelProfiles.isEmpty) {
          await _prefs!.remove('model.profiles');
        } else {
          await _persistModelProfiles();
        }
      }
    } catch (_) {
      _modelProfiles.clear();
      await _prefs!.remove('model.profiles');
    }
  }

  Future<void> _persistModelProfiles() async {
    await _prefs!.setString(
      'model.profiles',
      jsonEncode(_modelProfiles.map((profile) => profile.toJson()).toList()),
    );
  }

  Future<void> saveModelProfile({
    String? id,
    required String name,
    required String connectionId,
    required String modelId,
    required String systemPrompt,
    required double temperature,
    required int maxTokens,
  }) async {
    final cleanName = name.trim();
    final cleanModel = modelId.trim();
    if (cleanName.isEmpty || cleanName.length > 40) {
      throw ArgumentError('Profile name must contain 1 to 40 characters.');
    }
    if (connectionById(connectionId) == null) {
      throw ArgumentError('The selected provider profile no longer exists.');
    }
    if (cleanModel.isEmpty || cleanModel.length > 2048 ||
        cleanModel.contains(RegExp(r'[\r\n\u0000]'))) {
      throw ArgumentError('Enter a valid model ID.');
    }
    if (systemPrompt.length > 50000 || !temperature.isFinite) {
      throw ArgumentError('The saved instructions or temperature are invalid.');
    }
    if (_modelProfiles.any((item) => item.id != id && item.name.toLowerCase() == cleanName.toLowerCase())) {
      throw ArgumentError('A model profile with this name already exists.');
    }
    final profileId = id ?? _uuid.v4();
    final profile = ModelProfile(
      id: profileId,
      name: cleanName,
      connectionId: connectionId,
      modelId: cleanModel,
      systemPrompt: systemPrompt,
      temperature: temperature.clamp(0.0, 2.0).toDouble(),
      maxTokens: maxTokens.clamp(256, 32768).toInt(),
    );
    final index = _modelProfiles.indexWhere((item) => item.id == profileId);
    if (index >= 0) {
      _modelProfiles[index] = profile;
    } else {
      if (_modelProfiles.length >= 100) throw StateError('You can save up to 100 model profiles.');
      _modelProfiles.add(profile);
    }
    await _persistModelProfiles();
    notifyListeners();
  }

  Future<void> deleteModelProfile(String id) async {
    _modelProfiles.removeWhere((item) => item.id == id);
    await _persistModelProfiles();
    notifyListeners();
  }

  Future<void> applyModelProfile(ModelProfile profile) async {
    final connection = connectionById(profile.connectionId);
    if (connection == null || !connection.enabled || !hasKey(connection.id)) {
      throw StateError('Enable this provider and add its API key before using this model profile.');
    }
    await setSelectedConnection(connection.id);
    await setModel(profile.modelId);
    await savePreferences(
      prompt: profile.systemPrompt,
      newTemperature: profile.temperature,
      newMaxTokens: profile.maxTokens,
    );
  }

  Future<void> _loadChatsAndMigrateLegacy() async {
    var shouldRemoveLegacy = false;
    try {
      final legacy = _prefs!.getString('chat.threads');
      final saved = await database.loadThreads();
      if (saved.isNotEmpty) {
        _threads.addAll(saved.take(500));
        // A previous launch may have completed the SQLite write but stopped
        // before removing the old SharedPreferences copy.
        shouldRemoveLegacy = legacy != null;
      } else if (legacy != null) {
        final decoded = jsonDecode(legacy);
        if (decoded is! List) {
          throw const FormatException('Legacy chat history is not a list.');
        }
        _threads.addAll(decoded.whereType<Map>().map((e) => ChatThread.fromJson(Map<String, dynamic>.from(e))).take(500));
        shouldRemoveLegacy = true;
      }
      for (final thread in _threads) {
        if (thread.connectionId == null) {
          final kind = ProviderKind.values.firstWhere((item) => item.name == thread.provider, orElse: () => ProviderKind.openAI);
          thread.connectionId = _connections.where((connection) => connection.kind == kind).firstOrNull?.id;
        }
      }
      if (_threads.isNotEmpty) await database.saveThreads(_threads);
      // Remove the old SharedPreferences copy only after the SQLite write has
      // succeeded. If SQLite is unavailable, the next launch can retry migration.
      if (shouldRemoveLegacy) await _prefs!.remove('chat.threads');
      _threads.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    } catch (error) {
      lastStorageError = 'Chat database could not be restored: $error';
    }
  }

  Uri _validatedBaseUri(String baseUrl) => parseProviderBaseUri(baseUrl);

  bool _sameProviderTarget(ProviderConnection existing, ProviderKind kind, String normalizedBaseUrl) {
    if (existing.kind != kind) return false;
    try {
      return providerEndpointIdentity(existing.baseUrl) == normalizedBaseUrl;
    } on ArgumentError {
      // Older versions may have stored an invalid/insecure URL. Treat it as a
      // different target so the user can repair it only after re-entering a key.
      return false;
    }
  }

  Future<String> saveConnection({
    String? id,
    required ProviderKind kind,
    required String name,
    required String baseUrl,
    required String apiKey,
    required bool enabled,
  }) async {
    final parsedBase = _validatedBaseUri(baseUrl);
    final existing = connectionById(id);
    final cleanedName = name.trim().isEmpty ? kind.label : name.trim();
    if (cleanedName.length > 50) throw ArgumentError('Profile name must be 50 characters or fewer.');
    if (_connections.any((item) => item.id != id && item.name.toLowerCase() == cleanedName.toLowerCase())) {
      throw ArgumentError('A profile with this name already exists. Choose another name.');
    }
    final connectionId = id ?? _uuid.v4();
    final cleanedKey = apiKey.trim();
    final previousKey = keyFor(connectionId);
    final keyChanged = cleanedKey.isNotEmpty && cleanedKey != previousKey;
    final normalizedBase = parsedBase.toString();
    final sameEndpoint = existing != null && _sameProviderTarget(existing, kind, normalizedBase);
    if (existing != null && !sameEndpoint && cleanedKey.isEmpty) {
      throw ArgumentError('The endpoint changed. Enter the API key again before saving.');
    }
    if (enabled && cleanedKey.isEmpty && !hasKey(connectionId)) {
      throw ArgumentError('Enter an API key before enabling this profile.');
    }

    if (cleanedKey.isNotEmpty) {
      await _secure.write(key: 'profile.key.$connectionId', value: cleanedKey);
      _profileKeys[connectionId] = cleanedKey;
    }
    final connection = ProviderConnection(
      id: connectionId,
      kind: kind,
      name: cleanedName,
      baseUrl: normalizedBase,
      enabled: enabled,
    );
    final oldIndex = _connections.indexWhere((item) => item.id == connectionId);
    if (oldIndex >= 0) {
      _connections[oldIndex] = connection;
    } else {
      _connections.add(connection);
    }
    if (!sameEndpoint || keyChanged) {
      // A model profile created for a different endpoint may target an
      // incompatible model or vendor. Drop it when the endpoint identity changes.
      if (!sameEndpoint) {
        _modelProfiles.removeWhere((profile) => profile.connectionId == connectionId);
        await _persistModelProfiles();
      }
      _models.remove(connectionId);
      await _prefs!.remove('models.$connectionId');
      await _prefs!.remove('selected.model.$connectionId');
      _selectedModels.remove(connectionId);
      _prices.removeWhere((key, _) => key.startsWith('$connectionId::'));
      _favoriteModels.removeWhere((key) => key.startsWith('$connectionId::'));
      await _prefs!.setString('usage.prices', jsonEncode(_prices.map((key, value) => MapEntry(key, value.toJson()))));
      await _prefs!.setString('models.favorites', jsonEncode(_favoriteModels.toList()));
    }
    await _persistConnections();
    final selected = connectionById(selectedConnectionId);
    if (selected == null || !selected.enabled || !hasKey(selected.id)) {
      final fallback = _connections.where((item) => item.enabled && hasKey(item.id)).firstOrNull;
      if (fallback == null) {
        selectedConnectionId = null;
        await _prefs!.setString('selected.connection', '');
        notifyListeners();
      } else {
        await setSelectedConnection(fallback.id);
      }
    } else {
      notifyListeners();
    }
    return connectionId;
  }

  Future<void> _persistConnections() async {
    await _prefs!.setString('provider.connections', jsonEncode(_connections.map((item) => item.toJson()).toList()));
  }

  Future<void> removeConnection(String id) async {
    // Delete the credential first. If secure storage fails, keep the profile
    // in memory and preferences rather than leaving a half-removed record.
    await _secure.delete(key: 'profile.key.$id');
    _profileKeys.remove(id);
    _connections.removeWhere((item) => item.id == id);
    _modelProfiles.removeWhere((profile) => profile.connectionId == id);
    await _persistModelProfiles();
    _models.remove(id);
    _selectedModels.remove(id);
    _favoriteModels.removeWhere((value) => value.startsWith('$id::'));
    _prices.removeWhere((key, _) => key.startsWith('$id::'));
    await _prefs!.setString('models.favorites', jsonEncode(_favoriteModels.toList()));
    await _prefs!.setString('usage.prices', jsonEncode(_prices.map((key, value) => MapEntry(key, value.toJson()))));
    await _prefs!.remove('models.$id');
    await _prefs!.remove('selected.model.$id');
    if (selectedConnectionId == id) {
      selectedConnectionId = _connections.where((c) => c.enabled && hasKey(c.id)).firstOrNull?.id;
      await _prefs!.setString('selected.connection', selectedConnectionId ?? '');
    }
    await _persistConnections();
    notifyListeners();
  }

  Future<void> setSelectedConnection(String id) async {
    final connection = connectionById(id);
    if (connection == null) throw ArgumentError('Provider profile was not found.');
    if (!connection.enabled || !hasKey(id)) throw StateError('Enable this profile and save its API key first.');
    selectedConnectionId = id;
    final cached = _models[id] ?? const <ModelInfo>[];
    if ((_selectedModels[id] ?? '').isEmpty && cached.isNotEmpty) _selectedModels[id] = cached.first.id;
    await _prefs!.setString('selected.connection', id);
    await _prefs!.setString('selected.model.$id', _selectedModels[id] ?? '');
    notifyListeners();
  }

  Future<void> setModel(String model) async {
    final id = selectedConnectionId;
    if (id == null) throw StateError('Choose a provider profile first.');
    _selectedModels[id] = model.trim();
    await _prefs!.setString('selected.model.$id', model.trim());
    notifyListeners();
  }

  Future<void> addManualModel(String connectionId, String rawId) async {
    final connection = connectionById(connectionId);
    if (connection == null) throw ArgumentError('Provider profile not found.');
    final id = rawId.trim();
    if (id.isEmpty || id.length > 2048 || id.contains(RegExp(r'[\r\n\u0000]'))) {
      throw ArgumentError('Enter a valid model ID of 1 to 2,048 characters.');
    }
    final list = List<ModelInfo>.from(_models[connectionId] ?? const []);
    if (list.any((m) => m.id == id)) throw ArgumentError('That model is already in the list.');
    list.add(ModelInfo(id: id, provider: connection.kind, name: id));
    list.sort((a, b) => a.id.toLowerCase().compareTo(b.id.toLowerCase()));
    _models[connectionId] = list;
    await _persistModels(connectionId);
    notifyListeners();
  }

  Future<void> refreshModels(String connectionId) async {
    final connection = connectionById(connectionId);
    if (connection == null) throw ApiException('Provider profile was not found.');
    final key = keyFor(connectionId);
    if (key.isEmpty) throw ApiException('Add an API key first.');
    final found = await api.fetchModels(connection.config, key);
    final manual = (_models[connectionId] ?? const <ModelInfo>[]).where((model) => model.name == model.id);
    final merged = <String, ModelInfo>{for (final model in found) model.id: model};
    for (final model in manual) {
      merged.putIfAbsent(model.id, () => model);
    }
    var pricingChanged = false;
    for (final model in found) {
      final price = model.pricing;
      if (price == null) continue;
      final current = priceFor(connectionId, model.id);
      if (current.inputUsdPerMillion == 0 && current.outputUsdPerMillion == 0) {
        _prices[_priceKey(connectionId, model.id)] = price;
        pricingChanged = true;
      }
    }
    _models[connectionId] = merged.values.toList()
      ..sort((a, b) => a.id.toLowerCase().compareTo(b.id.toLowerCase()));
    await _persistModels(connectionId);
    if (pricingChanged) {
      await _prefs!.setString('usage.prices', jsonEncode(_prices.map((key, value) => MapEntry(key, value.toJson()))));
    }
    notifyListeners();
  }

  Future<void> _persistModels(String connectionId) async {
    final list = (_models[connectionId] ?? const <ModelInfo>[])
        .map((m) => {'id': m.id, 'name': m.name, 'contextLength': m.contextLength})
        .toList();
    await _prefs!.setString('models.$connectionId', jsonEncode(list));
  }

  Future<void> testConnection(String connectionId) async {
    final connection = connectionById(connectionId);
    if (connection == null) throw ApiException('Provider profile was not found.');
    final key = keyFor(connectionId);
    if (key.isEmpty) throw ApiException('Add an API key first.');
    await api.testConnection(connection.config, key);
  }

  ChatThread createThread() {
    final connection = selectedConnection;
    final thread = ChatThread(
      title: 'New chat',
      modelId: selectedModel,
      provider: connection?.kind.name ?? ProviderKind.openAI.name,
      connectionId: connection?.id,
    );
    _threads.insert(0, thread);
    unawaited(_persistThreads());
    notifyListeners();
    return thread;
  }

  ChatThread? threadById(String id) {
    for (final thread in _threads) { if (thread.id == id) return thread; }
    return null;
  }

  Future<void> selectThread(ChatThread thread) async {
    final id = thread.connectionId;
    if (id != null && connectionById(id) != null && hasKey(id) && connectionById(id)!.enabled) {
      await setSelectedConnection(id);
      await setModel(thread.modelId);
    }
    notifyListeners();
  }

  Future<void> updateThreadModel(ChatThread thread, ProviderConnection connection, String modelId) async {
    thread.connectionId = connection.id;
    thread.provider = connection.kind.name;
    thread.modelId = modelId;
    thread.updatedAt = DateTime.now();
    _moveThreadToTop(thread);
    await _persistThreads();
    notifyListeners();
  }

  void addMessage(ChatThread thread, ChatMessage message) {
    thread.messages.add(message);
    thread.updatedAt = DateTime.now();
    if (thread.messages.length == 1 && message.role == MessageRole.user) thread.title = _titleFromMessage(message.content);
    _moveThreadToTop(thread);
    unawaited(_persistThreads());
    notifyListeners();
  }

  void updateAssistantMessage(ChatThread thread, String messageId, String content, {bool persist = true}) {
    final index = thread.messages.indexWhere((m) => m.id == messageId);
    if (index < 0) return;
    final old = thread.messages[index];
    thread.messages[index] = ChatMessage(id: old.id, role: old.role, content: content, attachments: old.attachments, createdAt: old.createdAt);
    thread.updatedAt = DateTime.now();
    _moveThreadToTop(thread);
    if (persist) unawaited(_persistThreads());
    notifyListeners();
  }

  void replaceUserMessageAndTrim(ChatThread thread, String messageId, String content) {
    final index = thread.messages.indexWhere((m) => m.id == messageId && m.role == MessageRole.user);
    if (index < 0) return;
    final old = thread.messages[index];
    thread.messages[index] = ChatMessage(id: old.id, role: old.role, content: content, attachments: old.attachments, createdAt: old.createdAt);
    thread.messages.removeRange(index + 1, thread.messages.length);
    if (index == 0) thread.title = _titleFromMessage(content);
    thread.updatedAt = DateTime.now();
    _moveThreadToTop(thread);
    unawaited(_persistThreads());
    notifyListeners();
  }

  void trimMessagesAfter(ChatThread thread, String messageId) {
    final index = thread.messages.indexWhere((m) => m.id == messageId);
    if (index < 0) return;
    thread.messages.removeRange(index + 1, thread.messages.length);
    thread.updatedAt = DateTime.now();
    _moveThreadToTop(thread);
    unawaited(_persistThreads());
    notifyListeners();
  }

  Future<void> renameThread(String id, String title) async {
    final thread = threadById(id);
    final cleaned = title.trim();
    if (thread == null || cleaned.isEmpty) return;
    thread.title = cleaned.length > 100 ? '${cleaned.substring(0, 100)}…' : cleaned;
    thread.updatedAt = DateTime.now();
    _moveThreadToTop(thread);
    await _persistThreads();
    notifyListeners();
  }

  Future<void> deleteThread(String id) async {
    _threads.removeWhere((t) => t.id == id);
    // Queue a full snapshot after any older writes so a stale snapshot cannot
    // recreate the deleted thread after the delete operation has completed.
    await _persistThreads();
    notifyListeners();
  }

  Future<void> clearHistory() async {
    _threads.clear();
    // Persist the empty snapshot through the same serialized write queue.
    await _persistThreads();
    notifyListeners();
  }

  Future<void> savePreferences({String? prompt, double? newTemperature, int? newMaxTokens}) async {
    if (prompt != null) {
      if (prompt.length > 50000) throw ArgumentError('System prompt must be 50,000 characters or fewer.');
      systemPrompt = prompt;
      await _prefs!.setString('system.prompt', prompt);
    }
    if (newTemperature != null) {
      temperature = newTemperature.clamp(0.0, 2.0).toDouble();
      await _prefs!.setDouble('chat.temperature', temperature);
    }
    if (newMaxTokens != null) {
      maxTokens = newMaxTokens.clamp(256, 32768).toInt();
      await _prefs!.setInt('chat.maxTokens', maxTokens);
    }
    notifyListeners();
  }

  Future<void> setDarkTheme(bool value) async {
    isDarkTheme = value;
    await _prefs!.setBool('ui.darkTheme', value);
    notifyListeners();
  }

  Future<void> setVoiceEnabled(bool value) async {
    voiceEnabled = value;
    await _prefs!.setBool('voice.enabled', value);
    notifyListeners();
  }

  Future<void> setToolsEnabled(bool value) async {
    toolsEnabled = value;
    await _prefs!.setBool('tools.enabled', value);
    notifyListeners();
  }

  Future<void> setModelPrice(String connectionId, String modelId, ModelPrice price) async {
    if (modelId.trim().isEmpty || modelId.length > 2048 ||
        !price.inputUsdPerMillion.isFinite || !price.outputUsdPerMillion.isFinite ||
        price.inputUsdPerMillion < 0 || price.outputUsdPerMillion < 0 ||
        price.inputUsdPerMillion > 100000 || price.outputUsdPerMillion > 100000) {
      throw ArgumentError('Enter a valid model ID and non-negative finite prices up to 100,000 USD per million tokens.');
    }
    _prices[_priceKey(connectionId, modelId)] = price;
    for (var index = 0; index < _usage.length; index++) {
      final entry = _usage[index];
      if (entry.connectionId == connectionId && entry.modelId == modelId) {
        final cost = (entry.inputTokens * price.inputUsdPerMillion + entry.outputTokens * price.outputUsdPerMillion) / 1000000;
        _usage[index] = UsageEntry(id: entry.id, connectionName: entry.connectionName, connectionId: entry.connectionId, modelId: entry.modelId, inputTokens: entry.inputTokens, outputTokens: entry.outputTokens, costUsd: cost, estimated: entry.estimated, createdAt: entry.createdAt);
      }
    }
    await _persistUsage();
    await _prefs!.setString('usage.prices', jsonEncode(_prices.map((key, value) => MapEntry(key, value.toJson()))));
    notifyListeners();
  }

  Future<void> recordUsage({
    required String connectionName,
    required String connectionId,
    required String modelId,
    required int inputTokens,
    required int outputTokens,
    required bool estimated,
  }) async {
    inputTokens = inputTokens.clamp(0, 1000000000).toInt();
    outputTokens = outputTokens.clamp(0, 1000000000).toInt();
    final price = priceFor(connectionId, modelId);
    final cost = (inputTokens * price.inputUsdPerMillion + outputTokens * price.outputUsdPerMillion) / 1000000;
    _usage.insert(0, UsageEntry(
      id: _uuid.v4(),
      connectionName: connectionName,
      connectionId: connectionId,
      modelId: modelId,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      costUsd: cost,
      estimated: estimated,
      createdAt: DateTime.now(),
    ));
    if (_usage.length > 5000) _usage.removeRange(5000, _usage.length);
    await _persistUsage();
    notifyListeners();
  }

  Future<void> _persistUsage() async {
    await _prefs!.setString('usage.entries', jsonEncode(_usage.map((entry) => entry.toJson()).toList()));
  }

  String exportBackup() {
    final backup = const JsonEncoder.withIndent('  ').convert({
        'format': 'trolai-backup',
        'version': 2,
        'exportedAt': DateTime.now().toUtc().toIso8601String(),
        'connections': _connections.map((item) => item.toJson()).toList(),
        'selectedConnectionId': selectedConnectionId,
        'selectedModels': _selectedModels,
        'models': _models.map((id, models) => MapEntry(id, models.map((model) => {'id': model.id, 'name': model.name, 'contextLength': model.contextLength}).toList())),
        'systemPrompt': systemPrompt,
        'temperature': temperature,
        'maxTokens': maxTokens,
        'isDarkTheme': isDarkTheme,
        'voiceEnabled': voiceEnabled,
        'toolsEnabled': toolsEnabled,
        'prices': _prices.map((key, value) => MapEntry(key, value.toJson())),
        'favorites': _favoriteModels.toList(),
        'modelProfiles': _modelProfiles.map((profile) => profile.toJson()).toList(),
        'usage': _usage.map((entry) => entry.toJson()).toList(),
        'threads': _threads.map((thread) => thread.toJson()).toList(),
        'security': {'apiKeysIncluded': false},
      });
    if (utf8.encode(backup).length > 80 * 1024 * 1024) {
      throw const FormatException('Backup exceeds the 80 MB export limit. Reduce chat history or remove large attachments.');
    }
    return backup;
  }

  Future<void> importBackup(String raw, {required bool replaceExisting}) async {
    if (utf8.encode(raw).length > 80 * 1024 * 1024) {
      throw const FormatException('Backup file is too large (maximum 80 MB).');
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const FormatException('Backup file is not valid JSON.');
    }
    if (decoded is! Map || decoded['format'] != 'trolai-backup') {
      throw const FormatException('This is not a TroLAí backup file.');
    }
    final version = (decoded['version'] as num?)?.toInt() ?? 0;
    if (version < 1 || version > 2) throw const FormatException('Unsupported backup version.');

    final importedConnections = <ProviderConnection>[];
    final rawConnections = decoded['connections'];
    if (version >= 2 && rawConnections is! List) {
      throw const FormatException('Backup is missing its provider profile list.');
    }
    if (decoded['threads'] != null && decoded['threads'] is! List) {
      throw const FormatException('Backup conversation data is invalid.');
    }
    if (rawConnections is List) {
      if (rawConnections.length > 100) throw const FormatException('Backup contains too many provider profiles.');
      final ids = <String>{};
      final names = <String>{};
      for (final item in rawConnections.whereType<Map>()) {
        final connection = ProviderConnection.fromJson(Map<String, dynamic>.from(item));
        final cleanName = connection.name.trim();
        if (connection.id.isEmpty ||
            connection.id.length > 128 ||
            !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(connection.id) ||
            cleanName.isEmpty ||
            cleanName.length > 50 ||
            !ids.add(connection.id)) {
          continue;
        }
        if (!names.add(cleanName.toLowerCase())) {
          throw const FormatException('Backup contains duplicate provider profile names.');
        }
        if (connection.baseUrl.length > 2048) {
          throw const FormatException('A provider endpoint in the backup is too long.');
        }
        final Uri normalizedEndpoint;
        try {
          normalizedEndpoint = _validatedBaseUri(connection.baseUrl);
        } on ArgumentError {
          throw FormatException('Invalid HTTPS endpoint in provider profile "$cleanName".');
        }
        importedConnections.add(ProviderConnection(
          id: connection.id,
          kind: connection.kind,
          name: cleanName,
          baseUrl: normalizedEndpoint.toString(),
          enabled: connection.enabled,
        ));
      }
    }

    final importedThreads = <ChatThread>[];
    final rawThreads = decoded['threads'];
    if (rawThreads is List) {
      final threadIds = <String>{};
      var totalMessages = 0;
      for (final item in rawThreads.whereType<Map>().take(500)) {
        final rawMessages = item['messages'];
        if (rawMessages is! List || rawMessages.length > 1000) {
          throw const FormatException('A backup conversation has an invalid or oversized message list.');
        }
        totalMessages += rawMessages.length;
        if (totalMessages > 10000) {
          throw const FormatException('Backup contains more than 10,000 messages.');
        }
        for (final rawMessage in rawMessages.whereType<Map>()) {
          final content = rawMessage['content'];
          if (content is String && content.length > 1000000) {
            throw const FormatException('A backup message exceeds the 1 MB text limit.');
          }
          final rawAttachments = rawMessage['attachments'];
          if (rawAttachments is List && rawAttachments.length > 10) {
            throw const FormatException('A backup message contains more than 10 attachments.');
          }
        }
        final thread = ChatThread.fromJson(Map<String, dynamic>.from(item));
        if (thread.id.isEmpty || !threadIds.add(thread.id)) continue;
        importedThreads.add(thread);
      }
    }

    final incomingById = {for (final item in importedConnections) item.id: item};
    final canMergeProfileData = <String>{};
    if (replaceExisting) {
      canMergeProfileData.addAll(incomingById.keys);
    } else {
      for (final incoming in importedConnections) {
        final existing = connectionById(incoming.id);
        if (existing == null || _sameProviderTarget(existing, incoming.kind, incoming.baseUrl)) {
          canMergeProfileData.add(incoming.id);
        }
      }
    }
    // Never leave a conversation linked to a missing profile or silently
    // attach it to a local profile whose endpoint differs from the backup.
    for (final thread in importedThreads) {
      final linkedId = thread.connectionId;
      if (linkedId == null) continue;
      final incoming = incomingById[linkedId];
      final existing = connectionById(linkedId);
      if (incoming == null || (!replaceExisting && existing != null &&
          !_sameProviderTarget(existing, incoming.kind, incoming.baseUrl))) {
        thread.connectionId = null;
      }
    }

    final importedPrices = <String, ModelPrice>{};
    if (decoded['prices'] is Map) {
      for (final entry in (decoded['prices'] as Map).entries) {
        if (entry.value is! Map) continue;
        final price = ModelPrice.fromJson(Map<String, dynamic>.from(entry.value as Map));
        if (!price.inputUsdPerMillion.isFinite ||
            !price.outputUsdPerMillion.isFinite ||
            price.inputUsdPerMillion < 0 ||
            price.outputUsdPerMillion < 0 ||
            price.inputUsdPerMillion > 100000 ||
            price.outputUsdPerMillion > 100000) {
          throw const FormatException('A model price in the backup is invalid.');
        }
        final priceKey = entry.key.toString();
        final separator = priceKey.indexOf('::');
        if (separator <= 0 || !canMergeProfileData.contains(priceKey.substring(0, separator))) continue;
        importedPrices[priceKey] = price;
      }
    }

    final importedModelProfiles = <ModelProfile>[];
    final importedProfileIds = <String>{};
    final importedProfileNames = <String>{};
    final rawModelProfiles = decoded['modelProfiles'];
    if (rawModelProfiles is List) {
      for (final item in rawModelProfiles.whereType<Map>().take(100)) {
        try {
          final profile = ModelProfile.fromJson(Map<String, dynamic>.from(item));
          final normalizedName = profile.name.toLowerCase();
          if (!canMergeProfileData.contains(profile.connectionId) ||
              importedProfileIds.contains(profile.id) ||
              importedProfileNames.contains(normalizedName)) {
            continue;
          }
          importedProfileIds.add(profile.id);
          importedProfileNames.add(normalizedName);
          importedModelProfiles.add(profile);
        } on FormatException {
          // Ignore malformed model presets while preserving the rest of the backup.
        }
      }
    }

    final importedFavorites = <String>{};
    if (decoded['favorites'] is List) {
      for (final item in (decoded['favorites'] as List).whereType<String>().take(10000)) {
        if (item.length <= 512 && item.contains('::')) importedFavorites.add(item);
      }
    }

    final importedUsage = <UsageEntry>[];
    if (decoded['usage'] is List) {
      final usageIds = <String>{};
      for (final item in (decoded['usage'] as List).whereType<Map>().take(5000)) {
        final entry = UsageEntry.fromJson(Map<String, dynamic>.from(item));
        if (entry.id.isEmpty || !usageIds.add(entry.id)) continue;
        if (entry.inputTokens < 0 || entry.outputTokens < 0 || !entry.costUsd.isFinite || entry.costUsd < 0) {
          throw const FormatException('A usage record in the backup is invalid.');
        }
        importedUsage.add(entry);
      }
    }
    final importedPrompt = (decoded['systemPrompt'] ?? systemPrompt).toString();
    if (importedPrompt.length > 50000) throw const FormatException('System prompt in backup is too large.');
    final importedTemperature = ((decoded['temperature'] as num?)?.toDouble() ?? temperature).clamp(0.0, 2.0).toDouble();
    final importedMaxTokens = ((decoded['maxTokens'] as num?)?.toInt() ?? maxTokens).clamp(256, 32768).toInt();
    final importedDarkTheme = decoded['isDarkTheme'] is bool ? decoded['isDarkTheme'] as bool : isDarkTheme;
    final importedVoiceEnabled = decoded['voiceEnabled'] is bool ? decoded['voiceEnabled'] as bool : voiceEnabled;
    final importedToolsEnabled = decoded['toolsEnabled'] is bool ? decoded['toolsEnabled'] as bool : toolsEnabled;

    // All untrusted JSON is parsed before the current in-memory state is changed.
    if (replaceExisting) {
      // A backup never contains API keys. Retain a key already on this device
      // only when the imported profile has the exact same provider kind and
      // HTTPS endpoint. In particular, path casing is significant.
      for (final oldId in _profileKeys.keys.toList()) {
        final local = connectionById(oldId);
        final incoming = incomingById[oldId];
        final stillSameTarget = local != null && incoming != null &&
            _sameProviderTarget(local, incoming.kind, incoming.baseUrl);
        if (stillSameTarget) continue;
        // If secure deletion fails, abort before replacing the profile list.
        // Silently continuing could leave a stale key in secure storage and
        // re-associate it with a different endpoint after the next restart.
        await _secure.delete(key: 'profile.key.$oldId');
        _profileKeys.remove(oldId);
      }
      _threads
        ..clear()
        ..addAll(importedThreads);
      _connections
        ..clear()
        ..addAll(importedConnections.map((item) => item.copyWith(enabled: false)));
      _prices
        ..clear()
        ..addAll(importedPrices);
      _favoriteModels
        ..clear()
        ..addAll(importedFavorites.where((key) => canMergeProfileData.any((id) => key.startsWith('$id::'))));
      _usage
        ..clear()
        ..addAll(importedUsage);
      _models.clear();
      _selectedModels.clear();
    } else {
      for (final connection in importedConnections) {
        if (!_connections.any((existing) => existing.id == connection.id)) {
          _connections.add(connection.copyWith(enabled: false));
        }
      }
      final knownThreadIds = _threads.map((thread) => thread.id).toSet();
      _threads.addAll(importedThreads.where((thread) => !knownThreadIds.contains(thread.id)));
      for (final entry in importedPrices.entries) {
        _prices.putIfAbsent(entry.key, () => entry.value);
      }
      _favoriteModels.addAll(importedFavorites.where((key) => canMergeProfileData.any((id) => key.startsWith('$id::'))));
      final knownUsageIds = _usage.map((entry) => entry.id).toSet();
      _usage.addAll(importedUsage.where((entry) => !knownUsageIds.contains(entry.id)));
      _usage.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (_usage.length > 5000) _usage.removeRange(5000, _usage.length);
    }

    final modelCatalogs = decoded['models'];
    if (modelCatalogs is Map) {
      for (final entry in modelCatalogs.entries) {
        final connection = connectionById(entry.key.toString());
        if (connection == null || !canMergeProfileData.contains(connection.id) || entry.value is! List) continue;
        final imported = (entry.value as List).whereType<Map>().take(5000).map((item) => ModelInfo(
              id: (item['id'] ?? '').toString(),
              name: item['name']?.toString(),
              provider: connection.kind,
              contextLength: item['contextLength'] is num && (item['contextLength'] as num) > 0 && (item['contextLength'] as num) <= 10000000
                  ? (item['contextLength'] as num).toInt()
                  : null,
            )).where((model) => model.id.isNotEmpty && model.id.length <= 2048);
        final byId = <String, ModelInfo>{
          for (final model in (_models[connection.id] ?? const <ModelInfo>[])) model.id: model,
        };
        for (final model in imported) {
          byId.putIfAbsent(model.id, () => model);
        }
        _models[connection.id] = byId.values.toList()
          ..sort((a, b) => a.id.toLowerCase().compareTo(b.id.toLowerCase()));
        await _persistModels(connection.id);
      }
    }

    final importedModels = decoded['selectedModels'];
    if (importedModels is Map) {
      for (final entry in importedModels.entries) {
        final id = entry.key.toString();
        final model = entry.value.toString();
        if (connectionById(id) == null || !canMergeProfileData.contains(id) || model.isEmpty || model.length > 2048) continue;
        _selectedModels[id] = model;
        final connection = connectionById(id)!;
        final catalog = _models[id] ?? <ModelInfo>[];
        if (catalog.every((item) => item.id != model)) {
          catalog.add(ModelInfo(id: model, name: model, provider: connection.kind));
          _models[id] = catalog;
          await _persistModels(id);
        }
      }
    }
    if (replaceExisting) {
      _modelProfiles
        ..clear()
        ..addAll(importedModelProfiles.where((profile) => connectionById(profile.connectionId) != null));
    } else {
      final profileIds = _modelProfiles.map((profile) => profile.id).toSet();
      final profileNames = _modelProfiles.map((profile) => profile.name.toLowerCase()).toSet();
      for (final profile in importedModelProfiles) {
        final normalizedName = profile.name.toLowerCase();
        if (connectionById(profile.connectionId) != null &&
            !profileIds.contains(profile.id) &&
            !profileNames.contains(normalizedName)) {
          profileIds.add(profile.id);
          profileNames.add(normalizedName);
          _modelProfiles.add(profile);
        }
      }
    }
    await _persistModelProfiles();

    for (final entry in _selectedModels.entries) {
      await _prefs!.setString('selected.model.${entry.key}', entry.value);
    }

    systemPrompt = importedPrompt;
    temperature = importedTemperature;
    maxTokens = importedMaxTokens;
    isDarkTheme = importedDarkTheme;
    voiceEnabled = importedVoiceEnabled;
    toolsEnabled = importedToolsEnabled;

    final requestedSelection = decoded['selectedConnectionId']?.toString();
    final requestedConnection = connectionById(requestedSelection);
    selectedConnectionId = requestedConnection != null && requestedConnection.enabled && hasKey(requestedConnection.id)
        ? requestedConnection.id
        : _connections.where((connection) => connection.enabled && hasKey(connection.id)).firstOrNull?.id;

    await _persistConnections();
    await _prefs!.setString('system.prompt', systemPrompt);
    await _prefs!.setDouble('chat.temperature', temperature);
    await _prefs!.setInt('chat.maxTokens', maxTokens);
    await _prefs!.setBool('ui.darkTheme', isDarkTheme);
    await _prefs!.setBool('voice.enabled', voiceEnabled);
    await _prefs!.setBool('tools.enabled', toolsEnabled);
    await _prefs!.setString('selected.connection', selectedConnectionId ?? '');
    await _prefs!.setString('usage.prices', jsonEncode(_prices.map((key, value) => MapEntry(key, value.toJson()))));
    await _prefs!.setString('models.favorites', jsonEncode(_favoriteModels.toList()));
    await _persistUsage();
    await _persistThreads();
    notifyListeners();
  }

  Future<void> clearUsage() async {
    _usage.clear();
    await _persistUsage();
    notifyListeners();
  }

  String _priceKey(String connectionId, String modelId) => '$connectionId::$modelId';
  String _favoriteKey(String connectionId, String modelId) => '$connectionId::$modelId';

  Future<void> _persistThreads() {
    if (_threads.length > 500) _threads.removeRange(500, _threads.length);
    final encodedSnapshot = jsonEncode(_threads.map((thread) => thread.toJson()).toList());
    final snapshot = (jsonDecode(encodedSnapshot) as List<dynamic>)
        .whereType<Map>()
        .map((item) => ChatThread.fromJson(Map<String, dynamic>.from(item)))
        .toList(growable: false);
    final nextWrite = _threadWriteQueue.then((_) async {
      try {
        await database.saveThreads(snapshot);
        lastStorageError = null;
      } catch (error) {
        lastStorageError = 'Could not save chat history: $error';
        debugPrint(lastStorageError);
      }
    });
    _threadWriteQueue = nextWrite;
    return nextWrite;
  }

  String _titleFromMessage(String value) {
    final cleaned = value.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (cleaned.length <= 34) return cleaned.isEmpty ? 'New chat' : cleaned;
    return '${cleaned.substring(0, 34)}…';
  }

  void _moveThreadToTop(ChatThread thread) {
    _threads.removeWhere((t) => t.id == thread.id);
    _threads.insert(0, thread);
  }

  @override
  void dispose() {
    api.close();
    // Do not close SQLite while an already queued persistence transaction is
    // still writing a snapshot.
    unawaited(_threadWriteQueue.whenComplete(database.close));
    super.dispose();
  }
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
