import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../services/mcp_client.dart';

class ConnectionsScreen extends StatefulWidget {
  const ConnectionsScreen({super.key});

  @override
  State<ConnectionsScreen> createState() => _ConnectionsScreenState();
}

class _ConnectionsScreenState extends State<ConnectionsScreen> {
  static const _storage = FlutterSecureStorage();
  List<Map<String, dynamic>> _servers = [];
  List<Map<String, dynamic>> _tools = [];
  McpClient? _client;
  String _status = 'Not connected';

  @override
  void initState() {
    super.initState();
    _storage.read(key: 'mcp.servers').then((raw) {
      if (raw == null || !mounted) return;
      setState(() => _servers = [for (final s in jsonDecode(raw) as List) Map<String, dynamic>.from(s as Map)]);
    });
  }

  @override
  void dispose() {
    _client?.close();
    super.dispose();
  }

  Future<void> _persist() => _storage.write(key: 'mcp.servers', value: jsonEncode(_servers));

  Future<List<String>?> _ask(String title, List<String> labels, List<String> initial) {
    final values = [...initial];
    return showDialog<List<String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < labels.length; i++)
              TextFormField(
                initialValue: values[i],
                obscureText: labels[i].contains('Token'),
                maxLines: labels[i].contains('JSON') ? 5 : 1,
                decoration: InputDecoration(labelText: labels[i]),
                onChanged: (v) => values[i] = v,
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, values), child: const Text('OK')),
        ],
      ),
    );
  }

  Future<void> _add() async {
    final v = await _ask('Add MCP server', ['Name', 'URL (https)', 'Token (optional)'], ['', '', '']);
    if (v == null || v[1].trim().isEmpty || !mounted) return;
    setState(() => _servers.add({'name': v[0].trim(), 'url': v[1].trim(), 'token': v[2].trim()}));
    await _persist();
  }

  Future<void> _connect(Map<String, dynamic> server) async {
    _client?.close();
    setState(() {
      _tools = [];
      _status = 'Connecting to ${server['name']}…';
    });
    try {
      final client = _client = McpClient(Uri.parse(server['url'] as String), server['token'] as String);
      final tools = await client.listTools();
      if (mounted && identical(client, _client)) {
        setState(() {
          _tools = tools;
          _status = 'Connected to ${server['name']}: ${tools.length} tools';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _status = 'Failed: $error');
    }
  }

  Future<void> _call(Map<String, dynamic> tool) async {
    final name = tool['name'] as String;
    final v = await _ask('Run $name?', ['Arguments (JSON)'], ['{}']);
    if (v == null) return;
    String output;
    try {
      output = await _client!.callTool(name, Map<String, dynamic>.from(jsonDecode(v[0]) as Map));
    } catch (error) {
      output = '$error';
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(title: Text(name), content: SingleChildScrollView(child: SelectableText(output))),
    );
  }

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(12), children: [
        FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add MCP server')),
        for (final server in _servers)
          ListTile(
            leading: const Icon(Icons.dns_outlined),
            title: Text('${server['name']}'),
            subtitle: Text('${server['url']}'),
            onTap: () => _connect(server),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () {
                setState(() => _servers.remove(server));
                _persist();
              },
            ),
          ),
        Padding(padding: const EdgeInsets.all(8), child: Text(_status)),
        for (final tool in _tools)
          ListTile(
            leading: const Icon(Icons.build_outlined),
            title: Text('${tool['name']}'),
            subtitle: Text('${tool['description'] ?? ''}'),
            onTap: () => _call(tool),
          ),
      ]);
}
