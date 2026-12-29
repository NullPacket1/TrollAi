import 'token_guardian.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/ai_provider.dart';
import '../models/chat_message.dart';
import 'provider_endpoint.dart';

class ApiService {
  final TokenGuardian guardian = TokenGuardian();

  ApiService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _requestTimeout = Duration(seconds: 45);
  static const _audioRequestTimeout = Duration(minutes: 5);
  static const _streamIdleTimeout = Duration(seconds: 120);

  Uri _uri(String base, String path) {
    try {
      final parsed = parseProviderBaseUri(base);
      return Uri.parse('${parsed.toString()}$path');
    } on ArgumentError {
      throw ApiException('The configured API endpoint is not a valid HTTPS URL. Reopen Provider settings and correct it.');
    }
  }

  Map<String, String> _headers(ProviderKind kind, String key, {bool jsonBody = false, bool streaming = false}) {
    final headers = <String, String>{
      'Accept': streaming ? 'text/event-stream' : 'application/json',
      if (jsonBody) 'Content-Type': 'application/json',
    };
    if (kind == ProviderKind.anthropic) {
      headers.addAll({'x-api-key': key, 'anthropic-version': '2023-06-01'});
    } else {
      headers['Authorization'] = 'Bearer $key';
    }
    if (kind == ProviderKind.openRouter) headers['X-Title'] = 'TroLAí';
    return headers;
  }

  Future<List<ModelInfo>> fetchModels(ProviderConfig config, String key) async {
    if (key.trim().isEmpty) throw ApiException('Add an API key first.');
    final isAnthropic = config.kind == ProviderKind.anthropic;
    final all = <String, ModelInfo>{};
    String? cursor;
    for (var page = 0; page < 10; page++) {
      final uri = _uri(config.baseUrl, '/models');
      final pageUri = isAnthropic
          ? uri.replace(queryParameters: {'limit': '1000', if (cursor != null) 'after_id': cursor})
          : uri;
      final request = http.Request('GET', pageUri)
        ..followRedirects = false
        ..maxRedirects = 0
        ..headers.addAll(_headers(config.kind, key));
      final streamed = await _client.send(request).timeout(_requestTimeout);
      final response = await http.Response.fromStream(streamed).timeout(_requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException(_readError(response.body, response.statusCode, secret: key));
      }
      final dynamic decoded;
      try {
        decoded = jsonDecode(response.body);
      } on FormatException {
        throw ApiException('The provider returned invalid JSON while loading models.');
      }
      if (decoded is! Map) throw ApiException('The provider returned an unexpected model-list response.');
      final rawData = decoded['data'] ?? decoded['models'];
      if (rawData is! List) throw ApiException('The provider response did not contain a model list.');
      for (final item in rawData) {
        if (item is! Map) continue;
        final id = (item['id'] ?? item['name'] ?? '').toString().trim();
        if (id.isEmpty) continue;
        final contextLengthValue = item['context_length'] ?? item['context_window'] ?? item['max_input_tokens'];
        final contextLength = contextLengthValue is num ? contextLengthValue.toInt() : int.tryParse('$contextLengthValue');
        ModelPrice? pricing;
        final rawPricing = item['pricing'];
        if (rawPricing is Map) {
          final inputPerToken = double.tryParse((rawPricing['prompt'] ?? '').toString());
          final outputPerToken = double.tryParse((rawPricing['completion'] ?? '').toString());
          if (inputPerToken != null && outputPerToken != null && inputPerToken.isFinite && outputPerToken.isFinite &&
              inputPerToken >= 0 && outputPerToken >= 0 && inputPerToken <= 1 && outputPerToken <= 1) {
            pricing = ModelPrice(
              inputUsdPerMillion: inputPerToken * 1000000,
              outputUsdPerMillion: outputPerToken * 1000000,
            );
          }
        }
        all[id] = ModelInfo(
          id: id,
          name: (item['display_name'] ?? item['name'] ?? id).toString(),
          provider: config.kind,
          contextLength: contextLength,
          pricing: pricing,
        );
      }
      if (!isAnthropic || decoded['has_more'] != true) break;
      final nextCursor = decoded['last_id']?.toString();
      if (nextCursor == null || nextCursor.isEmpty || nextCursor == cursor) break;
      cursor = nextCursor;
    }
    final models = all.values.toList()..sort((a, b) => a.id.toLowerCase().compareTo(b.id.toLowerCase()));
    return models;
  }

  Future<void> testConnection(ProviderConfig config, String key) async {
    final models = await fetchModels(config, key);
    if (models.isEmpty) throw ApiException('Connection succeeded, but the provider returned no usable models.');
  }

  Future<String> transcribeAudio({
    required ProviderConfig config,
    required String apiKey,
    required Uint8List bytes,
    required String fileName,
    http.Client? client,
  }) async {
    if (config.kind != ProviderKind.openAI) {
      throw ApiException('Audio file transcription is currently available with a direct OpenAI API profile.');
    }
    if (apiKey.trim().isEmpty) throw ApiException('Add an OpenAI API key first.');
    if (bytes.isEmpty || bytes.length > 25 * 1024 * 1024) {
      throw ApiException('Audio files must be between 1 byte and 25 MB.');
    }
    final request = http.MultipartRequest('POST', _uri(config.baseUrl, '/audio/transcriptions'))
      ..followRedirects = false
      ..maxRedirects = 0
      ..headers['Authorization'] = 'Bearer $apiKey'
      ..headers['Accept'] = 'application/json'
      ..fields['model'] = 'gpt-4o-mini-transcribe'
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: fileName));
    final streamed = await (client ?? _client).send(request).timeout(_audioRequestTimeout);
    final response = await http.Response.fromStream(streamed).timeout(_audioRequestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(_readError(response.body, response.statusCode, secret: apiKey));
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw ApiException('OpenAI returned an invalid transcription response.');
    }
    if (decoded is! Map || decoded['text'] is! String || (decoded['text'] as String).trim().isEmpty) {
      throw ApiException('OpenAI did not return any transcribed text.');
    }
    return (decoded['text'] as String).trim();
  }

  Stream<String> streamChat({
    required ProviderConfig config,
    required String apiKey,
    required String model,
    required List<ChatMessage> messages,
    required String systemPrompt,
    double temperature = 0.7,
    int maxTokens = 2048,
    bool toolsEnabled = true,
    // Nexus: send exactly what is passed, with no Vault notes or other additions.
    bool isolated = false,
    void Function(int? inputTokens, int? outputTokens)? onUsage,
    http.Client? client,
  }) async* {
    if (apiKey.trim().isEmpty) throw ApiException('Add an API key before chatting.');
    if (model.trim().isEmpty) throw ApiException('Choose a model before chatting.');
    if (messages.isEmpty) throw ApiException('There is no conversation to send.');

    final isAnthropic = config.kind == ProviderKind.anthropic;
    final endpoint = _uri(config.baseUrl, isAnthropic ? '/messages' : '/chat/completions');
    final headers = _headers(config.kind, apiKey, jsonBody: true, streaming: true);
    final system = isolated ? systemPrompt : guardian.systemPrompt(systemPrompt, messages.isEmpty ? '' : messages.last.content);
    final apiMessages = <Map<String, dynamic>>[
      if (!isAnthropic && system.trim().isNotEmpty) {'role': 'system', 'content': system},
      ...(isolated ? messages : guardian.optimize(messages)).map((message) => _messageForApi(message, isAnthropic: isAnthropic)),
    ];

    // Tool calls are deliberately limited to local, side-effect-free helpers.
    // No arbitrary code, shell commands, network calls, or filesystem access is exposed.
    for (var turn = 0; turn < 3; turn++) {
      final body = <String, dynamic>{
        'model': model,
        if (isAnthropic) 'max_tokens': maxTokens,
        if (!isAnthropic) (config.kind == ProviderKind.openAI ? 'max_completion_tokens' : 'max_tokens'): maxTokens,
        'temperature': temperature.clamp(0.0, isAnthropic ? 1.0 : 2.0),
        'stream': true,
        if (!isAnthropic) 'stream_options': {'include_usage': true},
        if (isAnthropic && system.trim().isNotEmpty) 'system': system,
        if (isAnthropic && guardian.enabled && guardian.promptCache && messages.length >= 3)
          'cache_control': {'type': 'ephemeral'},
        'messages': apiMessages,
        if (toolsEnabled) 'tools': isAnthropic ? _anthropicTools : _openAiTools,
        if (toolsEnabled) 'tool_choice': isAnthropic ? {'type': 'auto'} : 'auto',
      };

      Future<http.StreamedResponse> post() {
        final request = http.Request('POST', endpoint)
          ..followRedirects = false
          ..maxRedirects = 0
          ..headers.addAll(headers)
          ..body = jsonEncode(body);
        return (client ?? _client).send(request).timeout(_requestTimeout);
      }

      var response = await post();
      var retryCount = 0;
      while (response.statusCode == 400 && retryCount < 5) {
        final errorBody = await response.stream.bytesToString();
        final lowerError = errorBody.toLowerCase();
        var changed = false;
        if (body.containsKey('max_completion_tokens') && lowerError.contains('max_completion_tokens') && config.kind == ProviderKind.openAI) {
          body['max_tokens'] = body.remove('max_completion_tokens');
          changed = true;
        } else if (body.containsKey('stream_options') && lowerError.contains('stream_options')) {
          body.remove('stream_options');
          changed = true;
        } else if (body.containsKey('cache_control') && lowerError.contains('cache_control')) {
          body.remove('cache_control');
          changed = true;
        } else if (body.containsKey('tool_choice') && lowerError.contains('tool_choice')) {
          body.remove('tool_choice');
          changed = true;
        } else if (body.containsKey('tools') && lowerError.contains('tools')) {
          body.remove('tools');
          body.remove('tool_choice');
          changed = true;
        } else if (body.containsKey('temperature') && lowerError.contains('temperature')) {
          body.remove('temperature');
          changed = true;
        } else if (lowerError.contains('unsupported parameter') || lowerError.contains('unknown parameter')) {
          // Some OpenAI-compatible services return a generic message without the field name.
          if (body.containsKey('stream_options')) {
            body.remove('stream_options');
            changed = true;
          } else if (body.containsKey('tool_choice')) {
            body.remove('tool_choice');
            changed = true;
          } else if (body.containsKey('tools')) {
            body.remove('tools');
            changed = true;
          } else if (body.containsKey('temperature')) {
            body.remove('temperature');
            changed = true;
          } else if (body.containsKey('max_completion_tokens') && config.kind == ProviderKind.openAI) {
            body['max_tokens'] = body.remove('max_completion_tokens');
            changed = true;
          }
        }
        if (!changed) throw ApiException(_readError(errorBody, 400, secret: apiKey));
        retryCount++;
        response = await post();
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final errorBody = await response.stream.bytesToString();
        throw ApiException(_readError(errorBody, response.statusCode, secret: apiKey));
      }

      final toolCalls = <int, Map<String, dynamic>>{};
      final assistantText = StringBuffer();
      final lines = response.stream.transform(utf8.decoder).transform(const LineSplitter()).timeout(_streamIdleTimeout);
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data.isEmpty || data == '[DONE]') continue;
        dynamic event;
        try { event = jsonDecode(data); } on FormatException { continue; }
        if (event is! Map) continue;

        final usage = event['usage'];
        if (!isAnthropic && usage is Map) {
          final inputValue = usage['prompt_tokens'] ?? usage['input_tokens'];
          final outputValue = usage['completion_tokens'] ?? usage['output_tokens'];
          onUsage?.call(inputValue is num ? inputValue.toInt() : null, outputValue is num ? outputValue.toInt() : null);
        }

        if (isAnthropic) {
          if (event['type'] == 'error') {
            final error = event['error'];
            throw ApiException(_cleanError(error is Map ? (error['message']?.toString() ?? 'Anthropic returned an error.') : 'Anthropic returned an error.', secret: apiKey));
          }
          if (event['type'] == 'message_start') {
            final messageUsage = (event['message'] as Map?)?['usage'];
            if (messageUsage is Map) {
              final input = messageUsage['input_tokens'];
              final read = messageUsage['cache_read_input_tokens'];
              final written = messageUsage['cache_creation_input_tokens'];
              if (read is num && read > 0) {
                guardian.cachedTokens += read.toInt();
                guardian.save();
              }
              // input_tokens excludes cached tokens, so add them back.
              onUsage?.call(input is num ? input.toInt() + (read is num ? read.toInt() : 0) + (written is num ? written.toInt() : 0) : null, null);
            }
          }
          if (event['type'] == 'message_delta') {
            final deltaUsage = event['usage'];
            if (deltaUsage is Map) {
              final output = deltaUsage['output_tokens'];
              onUsage?.call(null, output is num ? output.toInt() : null);
            }
          }
          if (event['type'] == 'content_block_start') {
            final block = event['content_block'];
            if (block is Map && block['type'] == 'tool_use') {
              final index = (event['index'] as num?)?.toInt() ?? toolCalls.length;
              toolCalls[index] = {
                'id': (block['id'] ?? '').toString(),
                'name': (block['name'] ?? '').toString(),
                'arguments': block['input'] is Map ? jsonEncode(block['input']) : '',
              };
            }
          }
          if (event['type'] == 'content_block_delta') {
            final delta = event['delta'];
            if (delta is Map && delta['type'] == 'input_json_delta') {
              final index = (event['index'] as num?)?.toInt() ?? -1;
              final call = toolCalls[index];
              if (call != null && delta['partial_json'] is String) {
                final previous = (call['arguments'] ?? '').toString();
                call['arguments'] = previous == '{}' ? delta['partial_json'] : '$previous${delta['partial_json']}';
              }
            }
            final text = delta is Map ? delta['text']?.toString() : null;
            if (text != null && text.isNotEmpty) {
              assistantText.write(text);
              yield text;
            }
          }
        } else {
          final error = event['error'];
          if (error is Map) throw ApiException(_cleanError(error['message']?.toString() ?? 'The provider returned an error.', secret: apiKey));
          final choices = event['choices'];
          if (choices is! List || choices.isEmpty || choices.first is! Map) continue;
          final delta = (choices.first as Map)['delta'];
          if (delta is! Map) continue;
          final content = delta['content'];
          if (content is String && content.isNotEmpty) {
            assistantText.write(content);
            yield content;
          } else if (content is List) {
            for (final part in content) {
              if (part is Map && part['type'] == 'text' && part['text'] is String) {
                assistantText.write(part['text'] as String);
                yield part['text'] as String;
              }
            }
          }
          final rawCalls = delta['tool_calls'];
          if (rawCalls is List) {
            for (final raw in rawCalls.whereType<Map>()) {
              final index = (raw['index'] as num?)?.toInt() ?? 0;
              final call = toolCalls.putIfAbsent(index, () => {'id': '', 'type': 'function', 'function': {'name': '', 'arguments': ''}});
              if (raw['id'] is String) call['id'] = raw['id'];
              final function = raw['function'];
              if (function is Map) {
                final target = call['function'] as Map<String, dynamic>;
                if (function['name'] is String) target['name'] = '${target['name']}${function['name']}';
                if (function['arguments'] is String) target['arguments'] = '${target['arguments']}${function['arguments']}';
              }
            }
          }
        }
      }

      if (toolCalls.isEmpty) break;
      if (turn == 2) {
        yield '\n\n[Tool limit reached. Continue with the available results.]';
        break;
      }
      final orderedCalls = toolCalls.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
      if (orderedCalls.length > 5) throw ApiException('The model requested too many tools in one turn.');
      if (isAnthropic) {
        final assistantBlocks = <Map<String, dynamic>>[
          if (assistantText.isNotEmpty) {'type': 'text', 'text': assistantText.toString()},
        ];
        final toolResults = <Map<String, dynamic>>[];
        for (final entry in orderedCalls) {
          final call = entry.value;
          final arguments = (call['arguments'] ?? '{}').toString();
          Map<String, dynamic> parsedArguments;
          try {
            final decoded = jsonDecode(arguments);
            parsedArguments = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
          } catch (_) {
            parsedArguments = <String, dynamic>{};
          }
          final toolName = (call['name'] ?? '').toString();
          assistantBlocks.add({'type': 'tool_use', 'id': call['id'], 'name': toolName, 'input': parsedArguments});
          toolResults.add({'type': 'tool_result', 'tool_use_id': call['id'], 'content': _runLocalTool(toolName, arguments)});
        }
        apiMessages.add({'role': 'assistant', 'content': assistantBlocks});
        apiMessages.add({'role': 'user', 'content': toolResults});
      } else {
        apiMessages.add({'role': 'assistant', 'content': assistantText.isEmpty ? null : assistantText.toString(), 'tool_calls': orderedCalls.map((entry) => entry.value).toList()});
        for (final entry in orderedCalls) {
          final call = entry.value;
          final fn = call['function'] as Map<String, dynamic>;
          final toolName = (fn['name'] ?? '').toString();
          final arguments = (fn['arguments'] ?? '{}').toString();
          final result = _runLocalTool(toolName, arguments);
          apiMessages.add({'role': 'tool', 'tool_call_id': call['id'], 'content': result});
        }
      }
    }
  }

  Map<String, dynamic> _messageForApi(ChatMessage message, {required bool isAnthropic}) {
    final extraText = message.attachments.where((item) => item.extractedText?.isNotEmpty == true)
        .map((item) => '\n\n[File: ${item.name}]\n${item.extractedText}')
        .join();
    final text = '${message.content}$extraText';
    final images = message.attachments.where((item) => item.isImage).toList();
    final role = message.role == MessageRole.user ? 'user' : 'assistant';
    if (images.isEmpty) return {'role': role, 'content': text};
    if (isAnthropic) {
      return {
        'role': role,
        'content': [
          if (text.isNotEmpty) {'type': 'text', 'text': text},
          ...images.map((image) => {
                'type': 'image',
                'source': {'type': 'base64', 'media_type': image.mimeType, 'data': image.base64Data},
              }),
        ],
      };
    }
    return {
      'role': role,
      'content': [
        if (text.isNotEmpty) {'type': 'text', 'text': text},
        ...images.map((image) => {
              'type': 'image_url',
              'image_url': {'url': 'data:${image.mimeType};base64,${image.base64Data}'},
            }),
      ],
    };
  }

  static const List<Map<String, dynamic>> _anthropicTools = [
    {
      'name': 'get_local_time',
      'description': 'Get the current date and time on the user device.',
      'input_schema': {'type': 'object', 'properties': {}, 'additionalProperties': false},
    },
    {
      'name': 'count_words',
      'description': 'Count words and characters in a supplied text.',
      'input_schema': {
        'type': 'object',
        'properties': {'text': {'type': 'string'}},
        'required': ['text'],
        'additionalProperties': false,
      },
    },
    {
      'name': 'calculate',
      'description': 'Evaluate a basic arithmetic expression using numbers, parentheses and + - * /.',
      'input_schema': {
        'type': 'object',
        'properties': {'expression': {'type': 'string'}},
        'required': ['expression'],
        'additionalProperties': false,
      },
    },
  ];

  static const List<Map<String, dynamic>> _openAiTools = [
    {
      'type': 'function',
      'function': {
        'name': 'get_local_time',
        'description': 'Get the current date and time on the user device.',
        'parameters': {'type': 'object', 'properties': {}, 'additionalProperties': false},
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'count_words',
        'description': 'Count words and characters in a supplied text.',
        'parameters': {
          'type': 'object',
          'properties': {'text': {'type': 'string'}},
          'required': ['text'],
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'calculate',
        'description': 'Evaluate a basic arithmetic expression using numbers, parentheses and + - * /.',
        'parameters': {
          'type': 'object',
          'properties': {'expression': {'type': 'string'}},
          'required': ['expression'],
          'additionalProperties': false,
        },
      },
    },
  ];

  String _runLocalTool(String name, String rawArguments) {
    try {
      final args = jsonDecode(rawArguments);
      if (args is! Map) return jsonEncode({'error': 'Arguments must be an object.'});
      switch (name) {
        case 'get_local_time':
          return jsonEncode({'local_time': DateTime.now().toIso8601String(), 'time_zone': DateTime.now().timeZoneName});
        case 'count_words':
          final text = (args['text'] ?? '').toString();
          if (text.length > 100000) return jsonEncode({'error': 'Text is too long for the local word counter.'});
          final words = text.trim().isEmpty ? 0 : text.trim().split(RegExp(r'\s+')).length;
          return jsonEncode({'words': words, 'characters': text.length});
        case 'calculate':
          final expression = (args['expression'] ?? '').toString();
          return jsonEncode({'expression': expression, 'result': _ArithmeticParser(expression).parse()});
        default:
          return jsonEncode({'error': 'Tool is not available.'});
      }
    } catch (error) {
      return jsonEncode({'error': error.toString()});
    }
  }

  String _readError(String body, int status, {String? secret}) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final error = decoded['error'];
        if (error is Map) return 'HTTP $status: ${_cleanError((error['message'] ?? error['type'] ?? 'Request failed').toString(), secret: secret)}';
        if (error is String) return 'HTTP $status: ${_cleanError(error, secret: secret)}';
        return 'HTTP $status: ${_cleanError((decoded['message'] ?? 'Request failed').toString(), secret: secret)}';
      }
    } catch (_) {
      // A bounded, redacted plain-text fallback is provided below.
    }
    final safeBody = _cleanError(body, secret: secret);
    return 'HTTP $status: ${safeBody.isEmpty ? 'Request failed' : safeBody}';
  }

  String _cleanError(String value, {String? secret}) {
    final safe = _redact(value, secret: secret).trim();
    return safe.length > 240 ? '${safe.substring(0, 240)}…' : safe;
  }

  String _redact(String value, {String? secret}) {
    var result = value;
    if (secret != null && secret.isNotEmpty) result = result.replaceAll(secret, '[redacted-key]');
    return result
      .replaceAll(RegExp(r'bearer\s+\S+', caseSensitive: false), 'Bearer [redacted]')
      .replaceAll(RegExp(r'(api[_-]?key|x-api-key)\s*[:=]\s*\S+', caseSensitive: false), r'$1=[redacted]')
      .replaceAll(RegExp(r'\bsk-[A-Za-z0-9_-]{8,}', caseSensitive: false), '[redacted-key]');
  }

  void close() => _client.close();
}

class _ArithmeticParser {
  _ArithmeticParser(this.input);
  final String input;
  int position = 0;

  double parse() {
    if (input.length > 200) throw FormatException('Expression is too long.');
    final value = _expression();
    _skipSpaces();
    if (position != input.length || !value.isFinite) throw FormatException('Invalid arithmetic expression.');
    return value;
  }

  double _expression() {
    var value = _term();
    while (true) {
      _skipSpaces();
      if (_take('+')) value += _term();
      else if (_take('-')) value -= _term();
      else return value;
    }
  }

  double _term() {
    var value = _factor();
    while (true) {
      _skipSpaces();
      if (_take('*')) value *= _factor();
      else if (_take('/')) {
        final divisor = _factor();
        if (divisor == 0) throw FormatException('Division by zero.');
        value /= divisor;
      } else return value;
    }
  }

  double _factor() {
    _skipSpaces();
    if (_take('+')) return _factor();
    if (_take('-')) return -_factor();
    if (_take('(')) {
      final value = _expression();
      _skipSpaces();
      if (!_take(')')) throw FormatException('Missing closing parenthesis.');
      return value;
    }
    final start = position;
    while (position < input.length && RegExp(r'[0-9.]').hasMatch(input[position])) { position++; }
    if (start == position) throw FormatException('Expected a number.');
    final value = double.tryParse(input.substring(start, position));
    if (value == null || !value.isFinite) throw FormatException('Invalid number.');
    return value;
  }

  bool _take(String value) {
    if (position < input.length && input[position] == value) { position++; return true; }
    return false;
  }

  void _skipSpaces() {
    while (position < input.length && input.codeUnitAt(position) <= 32) { position++; }
  }
}

class ApiException implements Exception {
  ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}
