import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../models/chat_message.dart';
import '../state/app_state.dart';

const _green = Color(0xFF7EE2A8);
const _dim = Color(0xFF8A8F98);
const _text = Color(0xFFE6E6E6);
const _mono = TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.5, color: _text);
const _prompt = 'You are a senior software engineer in a terminal-style client. '
    'Be concise and precise. Give complete code in fenced blocks and name each file. '
    'You cannot run commands or edit files, so never claim that you did.';
const _help = '/add    attach source files to your next message\n'
    '/copy   copy the last code block\n'
    '/model  show the current model\n'
    '/clear  start a new session';

/// Terminal-styled coding session. Kept in memory until the app closes.
class CodeScreen extends StatefulWidget {
  const CodeScreen({super.key});
  @override
  State<CodeScreen> createState() => _CodeScreenState();
}

class _CodeScreenState extends State<CodeScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _history = <ChatMessage>[];
  final _files = <ChatAttachment>[];
  String _notice = 'Type /help for commands.';
  String _live = '';
  http.Client? _client;
  bool _stopped = false;

  @override
  void dispose() {
    _client?.close();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _show(String notice) {
    if (mounted) setState(() => _notice = notice);
    _toBottom();
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });

  Future<void> _addFiles() async {
    final result = await FilePicker.pickFiles(allowMultiple: true, withData: true);
    if (result == null) return;
    final skipped = <String>[];
    for (final file in result.files) {
      final bytes = file.bytes;
      try {
        if (bytes == null || bytes.length > 200 * 1024) throw const FormatException();
        _files.add(ChatAttachment(name: file.name, mimeType: 'text/plain', extractedText: utf8.decode(bytes)));
      } on FormatException {
        skipped.add(file.name);
      }
    }
    _show('Attached: ${_files.map((f) => f.name).join(', ')}'
        '${skipped.isEmpty ? '' : '\nSkipped (not text, or over 200 KB): ${skipped.join(', ')}'}');
  }

  Future<void> _copyCode() async {
    final replies = _history.where((m) => m.role == MessageRole.assistant);
    final blocks = replies.isEmpty
        ? <RegExpMatch>[]
        : RegExp(r'```[^\n]*\n([\s\S]*?)```').allMatches(replies.last.content).toList();
    if (blocks.isEmpty) return _show('No code block in the last reply.');
    await Clipboard.setData(ClipboardData(text: blocks.last.group(1)!));
    _show('Copied.');
  }

  Future<void> _run() async {
    final text = _input.text.trim();
    if (text.isEmpty || _client != null) return;
    final state = context.read<AppState>();
    if (text.startsWith('/')) {
      _input.clear();
      if (text == '/add') return _addFiles();
      if (text == '/copy') return _copyCode();
      if (text == '/model') return _show('${state.selectedConnection?.name ?? 'No provider'} / ${state.selectedModel}');
      if (text == '/clear') {
        _history.clear();
        _files.clear();
        return _show('Session cleared.');
      }
      return _show(_help);
    }
    final connection = state.selectedConnection;
    if (connection == null || !state.hasSelectedKey || state.selectedModel.isEmpty) {
      return _show('Set up a provider and model first.');
    }
    final model = state.selectedModel;
    final user = ChatMessage(role: MessageRole.user, content: text, attachments: List.of(_files));
    final client = http.Client();
    _input.clear();
    _stopped = false;
    setState(() {
      _client = client;
      _history.add(user);
      _notice = '';
      _live = '';
    });
    int? input;
    int? output;
    var failed = false;
    try {
      await for (final part in state.api.streamChat(
        config: connection.config,
        apiKey: state.keyFor(connection.id),
        model: model,
        messages: List.of(_history),
        systemPrompt: _prompt,
        temperature: 0.2,
        maxTokens: state.maxTokens,
        toolsEnabled: false,
        client: client,
        onUsage: (i, o) {
          if (i != null) input = (input ?? 0) + i;
          if (o != null) output = (output ?? 0) + o;
        },
      )) {
        if (!mounted) return;
        setState(() => _live += part);
        _toBottom();
      }
    } catch (error) {
      failed = true;
      if (!_stopped) _notice = 'error: $error';
    } finally {
      client.close();
    }
    if (!mounted) return;
    final reply = _live;
    setState(() {
      _client = null;
      _live = '';
      if (reply.isEmpty) {
        _history.remove(user);
        _input.text = text;
      } else {
        _history.add(ChatMessage(role: MessageRole.assistant, content: reply));
        _files.clear();
        if (failed && !_stopped) _notice += '\n(reply is incomplete)';
      }
    });
    if (reply.isEmpty) return;
    final sent = _history.map((m) => '${m.content} ${m.attachments.map((a) => a.extractedText ?? '').join()}').join();
    await state.recordUsage(
      connectionName: connection.name,
      connectionId: connection.id,
      modelId: model,
      inputTokens: input ?? (sent.length / 4).ceil(),
      outputTokens: output ?? (reply.length / 4).ceil(),
      estimated: input == null || output == null,
    );
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: const Color(0xFF0E1013),
        child: Column(children: [
          Expanded(
            child: ListView(controller: _scroll, padding: const EdgeInsets.all(14), children: [
              for (final m in _history)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SelectableText(
                    m.role == MessageRole.user ? '❯ ${m.content}' : m.content,
                    style: m.role == MessageRole.user ? _mono.copyWith(color: _green) : _mono,
                  ),
                ),
              if (_live.isNotEmpty) Text(_live, style: _mono),
              if (_notice.isNotEmpty) Text(_notice, style: _mono.copyWith(color: _dim)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 6, 8),
            child: Row(children: [
              Text('❯ ', style: _mono.copyWith(color: _green)),
              Expanded(
                child: TextField(
                  controller: _input,
                  style: _mono,
                  cursorColor: _green,
                  autocorrect: false,
                  minLines: 1,
                  maxLines: 5,
                  decoration: InputDecoration(
                    hintText: 'ask or /help',
                    hintStyle: _mono.copyWith(color: _dim),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
              IconButton(
                tooltip: _client == null ? 'Run' : 'Stop',
                color: _green,
                onPressed: _client == null
                    ? _run
                    : () {
                        _stopped = true;
                        _client?.close();
                      },
                icon: Icon(_client == null ? Icons.keyboard_return : Icons.stop),
              ),
            ]),
          ),
        ]),
      );
}
