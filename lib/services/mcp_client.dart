import 'dart:convert';

import 'package:http/http.dart' as http;

/// Minimal remote MCP client (Streamable HTTP). Tries the stateless
/// 2026-07-28 protocol first, then the older initialize handshake.
class McpClient {
  McpClient(this.url, this.token, {http.Client? client}) : _client = client ?? http.Client();
  final Uri url;
  final String token;
  final http.Client _client;
  String _version = '2026-07-28';
  String? _session;
  int _id = 0;

  bool get _stateless => _version == '2026-07-28';

  Future<Map<String, dynamic>> _send(String method, Map<String, dynamic> params, {bool notify = false}) async {
    final local = url.host == 'localhost' || url.host == '127.0.0.1';
    if (url.scheme != 'https' && !local) throw const FormatException('Use an https:// address.');
    final id = ++_id;
    final request = http.Request('POST', url)..followRedirects = false;
    request.headers.addAll({
      'Content-Type': 'application/json',
      'Accept': 'application/json, text/event-stream',
      'MCP-Protocol-Version': _version,
      if (_stateless) 'Mcp-Method': method,
      if (_stateless && params['name'] != null) 'Mcp-Name': '${params['name']}',
      if (_session != null) 'Mcp-Session-Id': _session!,
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
    });
    request.body = jsonEncode({
      'jsonrpc': '2.0',
      if (!notify) 'id': id,
      'method': method,
      'params': {
        ...params,
        if (_stateless)
          '_meta': {
            'io.modelcontextprotocol/protocolVersion': _version,
            'io.modelcontextprotocol/clientInfo': {'name': 'TroLAi', 'version': '5.0.0'},
            'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
          },
      },
    });
    final response = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 30)))
        .timeout(const Duration(seconds: 60));
    if (response.statusCode >= 300) throw FormatException('MCP server returned ${response.statusCode}.');
    _session = response.headers['mcp-session-id'] ?? _session;
    if (notify) return {};
    final body = utf8.decode(response.bodyBytes);
    final isStream = response.headers['content-type']?.contains('text/event-stream') ?? false;
    final candidates = isStream
        ? const LineSplitter().convert(body).where((l) => l.startsWith('data:')).map((l) => l.substring(5).trim())
        : [body];
    for (final text in candidates) {
      if (text.isEmpty) continue;
      final message = jsonDecode(text);
      if (message is Map && message['id'] == id) {
        if (message['error'] != null) throw FormatException('MCP: ${message['error']['message']}');
        return Map<String, dynamic>.from(message['result'] as Map);
      }
    }
    throw const FormatException('The MCP server sent no reply.');
  }

  Future<List<Map<String, dynamic>>> listTools() async {
    Map<String, dynamic> result;
    try {
      result = await _send('tools/list', {});
    } on FormatException {
      _version = '2025-11-25';
      await _send('initialize', {
        'protocolVersion': _version,
        'capabilities': <String, dynamic>{},
        'clientInfo': {'name': 'TroLAi', 'version': '5.0.0'},
      });
      await _send('notifications/initialized', {}, notify: true);
      result = await _send('tools/list', {});
    }
    return [for (final tool in result['tools'] as List) Map<String, dynamic>.from(tool as Map)];
  }

  Future<String> callTool(String name, Map<String, dynamic> arguments) async {
    final result = await _send('tools/call', {'name': name, 'arguments': arguments});
    return const JsonEncoder.withIndent('  ').convert(result['content'] ?? result);
  }

  void close() => _client.close();
}
