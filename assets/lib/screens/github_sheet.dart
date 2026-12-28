import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/chat_message.dart';
import '../services/github_service.dart';

/// Returns the chosen repository file as an attachment.
class GitHubSheet extends StatefulWidget {
  const GitHubSheet({super.key});

  @override
  State<GitHubSheet> createState() => _GitHubSheetState();
}

class _GitHubSheetState extends State<GitHubSheet> {
  static const _storage = FlutterSecureStorage();
  final _repo = TextEditingController();
  final _token = TextEditingController();
  List<String> _files = [];
  String _filter = '';
  String? _error;
  bool _busy = false;
  GitHubService? _github;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    final repo = await _storage.read(key: 'github.repo');
    final token = await _storage.read(key: 'github.token');
    if (!mounted) return;
    _repo.text = repo ?? '';
    _token.text = token ?? '';
  }

  @override
  void dispose() {
    _repo.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() { _busy = true; _error = null; });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _connect() => _run(() async {
        final github = GitHubService(_repo.text.trim(), _token.text.trim());
        final files = await github.listFiles();
        await _storage.write(key: 'github.repo', value: github.repo);
        await _storage.write(key: 'github.token', value: github.token);
        if (mounted) setState(() { _github = github; _files = files; });
      });

  Future<void> _pick(String path) => _run(() async {
        final text = await _github!.readFile(path);
        if (mounted) Navigator.pop(context, ChatAttachment(name: path, mimeType: 'text/plain', extractedText: text));
      });

  Future<void> _forget() async {
    await _storage.delete(key: 'github.token');
    _token.clear();
    if (mounted) setState(() { _github = null; _files = []; });
  }

  @override
  Widget build(BuildContext context) {
    final shown = _files.where((f) => f.toLowerCase().contains(_filter)).toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 16),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * .7,
        child: Column(children: [
          TextField(controller: _repo, decoration: const InputDecoration(labelText: 'Repository (owner/name)')),
          const SizedBox(height: 8),
          TextField(controller: _token, obscureText: true, decoration: const InputDecoration(labelText: 'Token (needed for private repos)')),
          Row(children: [
            TextButton(onPressed: _busy ? null : _forget, child: const Text('Forget token')),
            const Spacer(),
            FilledButton(onPressed: _busy ? null : _connect, child: const Text('Connect')),
          ]),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) Text(_error!),
          if (_files.isNotEmpty)
            TextField(onChanged: (v) => setState(() => _filter = v.toLowerCase()), decoration: const InputDecoration(hintText: 'Search files')),
          Expanded(
            child: ListView.builder(
              itemCount: shown.length,
              itemBuilder: (context, i) => ListTile(dense: true, title: Text(shown[i]), onTap: _busy ? null : () => _pick(shown[i])),
            ),
          ),
        ]),
      ),
    );
  }
}
