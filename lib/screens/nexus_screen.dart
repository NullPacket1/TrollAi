import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../core/glass.dart';
import '../models/chat_message.dart';
import '../services/document_extractor.dart';
import '../services/nexus.dart';
import '../state/app_state.dart';

class NexusScreen extends StatefulWidget {
  const NexusScreen({super.key});

  @override
  State<NexusScreen> createState() => _NexusScreenState();
}

class _NexusScreenState extends State<NexusScreen> {
  final _input = TextEditingController();
  final _spaces = <String, Map<String, dynamic>>{};
  Directory? _folder;
  String? _id;
  String _error = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final root = await getApplicationSupportDirectory();
      _folder = await Directory('${root.path}/nexus').create(recursive: true);
      await for (final file in _folder!.list()) {
        if (file is File && file.path.endsWith('.json')) {
          final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
          _spaces[data['id'] as String] = data;
        }
      }
    } catch (error) {
      _error = '$error';
    }
    if (mounted) setState(() {});
  }

  File _file(String id) => File('${_folder!.path}/$id.json');

  Future<void> _save(Map<String, dynamic> space) async {
    // A deleted workspace must not be written back by a late reply.
    if (_spaces.containsKey(space['id'])) {
      await _file(space['id'] as String).writeAsString(jsonEncode(space), flush: true);
    }
    if (mounted) setState(() {});
  }

  Future<String?> _ask(String title, {bool long = false}) {
    var value = '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(autofocus: true, maxLines: long ? 8 : 1, onChanged: (v) => value = v),
        actions: [TextButton(onPressed: () => Navigator.pop(context, value.trim()), child: const Text('OK'))],
      ),
    );
  }

  Future<void> _create() async {
    final name = await _ask('New isolated workspace');
    if (name == null || name.isEmpty || _folder == null) return;
    final id = '${DateTime.now().microsecondsSinceEpoch}';
    final space = <String, dynamic>{'id': id, 'name': name, 'sources': <String, dynamic>{}, 'chat': <dynamic>[]};
    _spaces[id] = space;
    _id = id;
    await _save(space);
  }

  Future<void> _addFiles(Map<String, dynamic> space) async {
    final result = await FilePicker.pickFiles(allowMultiple: true, withData: true);
    if (result == null) return;
    for (final file in result.files) {
      try {
        (space['sources'] as Map)[file.name] =
            await DocumentExtractor().extract(fileName: file.name, bytes: file.bytes!);
      } catch (error) {
        _error = '${file.name}: $error';
      }
    }
    await _save(space);
  }

  Future<void> _send(Map<String, dynamic> space, [String? tool]) async {
    final question = tool == null ? _input.text.trim() : '${studioTools[tool]}';
    final state = context.read<AppState>();
    final connection = state.selectedConnection;
    if (question.isEmpty || _busy) return;
    if (connection == null) return setState(() => _error = 'Add a provider first.');
    final sources = Map<String, String>.from(space['sources'] as Map);
    final passages = tool == null ? retrieve(sources, question) : overview(sources);
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      var answer = insufficient;
      if (passages.isNotEmpty) {
        final reply = await state.api
            .streamChat(
              config: connection.config,
              apiKey: state.keyFor(connection.id),
              model: state.selectedModel,
              messages: [ChatMessage(role: MessageRole.user, content: question)],
              systemPrompt: sourcePrompt(passages),
              temperature: 0,
              toolsEnabled: false,
              isolated: true,
            )
            .join();
        answer = verified(reply, passages.length);
      }
      (space['chat'] as List).add({
        'q': tool ?? question,
        'a': answer,
        'p': [for (final p in passages) '${p.source}\n\n${p.text}'],
      });
      if (tool == null) _input.clear();
      await _save(space);
    } catch (error) {
      _error = '$error';
    }
    if (mounted) setState(() => _busy = false);
  }

  void _showPassage(String title, String text) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(title: Text(title), content: SingleChildScrollView(child: SelectableText(text))),
      );

  @override
  Widget build(BuildContext context) {
    final space = _spaces[_id];
    if (space == null) {
      return ListView(padding: const EdgeInsets.all(12), children: [
        FilledButton.icon(onPressed: _create, icon: const Icon(Icons.add), label: const Text('New workspace')),
        if (_error.isNotEmpty) Text(_error),
        if (_spaces.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 60),
            child: Column(children: [
              Icon(Icons.shield_moon_outlined, size: 56),
              SizedBox(height: 12),
              Text('Your sources. Your boundaries.', style: TextStyle(fontSize: 18)),
              Text('Create a workspace to begin.', style: TextStyle(fontSize: 12)),
            ]),
          ),
        for (final s in _spaces.values)
          Appear(
            key: ValueKey(s['id']),
            createdAt: DateTime.now(),
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: SpringTap(
                child: Glass(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    leading: const CircleAvatar(
                      backgroundColor: Color(0xFF7C3AED),
                      child: Icon(Icons.lock_outline_rounded, color: Colors.white, size: 18),
                    ),
                    title: Text('${s['name']}'),
                    subtitle: Text('${(s['sources'] as Map).length} sources · ${(s['chat'] as List).length} answers'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => setState(() => _id = s['id'] as String),
                  ),
                ),
              ),
            ),
          ),
      ]);
    }
    final sources = space['sources'] as Map;
    final provider = context.watch<AppState>().selectedConnection?.name ?? 'your provider';
    return Column(children: [
      Row(children: [
        IconButton(onPressed: _busy ? null : () => setState(() => _id = null), icon: const Icon(Icons.arrow_back_rounded)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${space['name']}', overflow: TextOverflow.ellipsis),
            const Text('Source-only mode', style: TextStyle(fontSize: 10, color: Color(0xFFA855F7))),
          ]),
        ),
        PopupMenuButton<String>(
          onSelected: (value) async {
            if (value == 'files') await _addFiles(space);
            if (value == 'paste') {
              final text = await _ask('Paste source text', long: true);
              if (text == null || text.isEmpty) return;
              sources['Pasted ${DateTime.now().millisecondsSinceEpoch}'] = text;
              await _save(space);
            }
            if (value == 'delete') {
              if (await _ask('Type DELETE to remove this workspace') != 'DELETE') return;
              await _file(space['id'] as String).delete();
              if (!mounted) return;
              setState(() {
                _spaces.remove(space['id']);
                _id = null;
              });
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'files', child: Text('Add files')),
            const PopupMenuItem(value: 'paste', child: Text('Paste text')),
            PopupMenuItem(value: 'delete', enabled: !_busy, child: const Text('Delete workspace')),
          ],
        ),
      ]),
      if (sources.isEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(onPressed: () => _addFiles(space), icon: const Icon(Icons.add), label: const Text('Add your first source')),
        ),
      Wrap(spacing: 6, children: [
        for (final name in sources.keys.toList())
          InputChip(
            label: Text('$name', style: const TextStyle(fontSize: 11)),
            onDeleted: () {
              sources.remove(name);
              _save(space);
            },
          ),
      ]),
      if (sources.isNotEmpty)
        SizedBox(
          height: 44,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
            for (final tool in studioTools.keys)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ActionChip(label: Text(tool), onPressed: _busy ? null : () => _send(space, tool)),
              ),
          ]),
        ),
      Expanded(
        child: ListView(padding: const EdgeInsets.all(12), children: [
          for (final turn in space['chat'] as List) ...[
            Text('${turn['q']}', textDirection: null, style: const TextStyle(fontWeight: FontWeight.w700)),
            SelectableText('${turn['a']}'),
            Wrap(spacing: 4, children: [
              for (var i = 0; i < (turn['p'] as List).length; i++)
                if ('${turn['a']}'.contains('[S${i + 1}]'))
                  ActionChip(label: Text('S${i + 1}'), onPressed: () => _showPassage('S${i + 1}', '${turn['p'][i]}')),
            ]),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              IconButton(tooltip: 'Copy', icon: const Icon(Icons.copy_rounded, size: 16), onPressed: () => Clipboard.setData(ClipboardData(text: '${turn['a']}'))),
              IconButton(
                tooltip: 'Delete',
                icon: const Icon(Icons.close_rounded, size: 16),
                onPressed: () {
                  (space['chat'] as List).remove(turn);
                  _save(space);
                },
              ),
            ]),
            const Divider(),
          ],
        ]),
      ),
      if (_error.isNotEmpty) Text(_error, style: const TextStyle(color: Colors.redAccent)),
      if (_busy) const LinearProgressIndicator(),
      Text('Matching passages are sent to $provider.', style: const TextStyle(fontSize: 10)),
      Padding(
        padding: const EdgeInsets.all(8),
        child: TextField(
          controller: _input,
          onSubmitted: (_) => _send(space),
          decoration: InputDecoration(
            hintText: 'Ask about these sources',
            suffixIcon: IconButton(onPressed: () => _send(space), icon: const Icon(Icons.arrow_upward_rounded)),
          ),
        ),
      ),
    ]);
  }
}
