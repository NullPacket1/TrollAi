import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../core/text_direction.dart';
import '../services/github_service.dart';
import '../services/note_links.dart';
import '../state/app_state.dart';
import 'code_block.dart';
import 'vault_graph.dart';

class VaultScreen extends StatefulWidget {
  const VaultScreen({super.key});

  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  final _editor = TextEditingController();
  final _notes = <String, String>{};
  Directory? _folder;
  String? _open;
  String _query = '';
  String? _error;
  bool _preview = false;
  bool _graph = false;
  Timer? _timer;
  Future<void> _writes = Future.value();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _save();
    _editor.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final root = await getApplicationDocumentsDirectory();
      final folder = await Directory('${root.path}/trolai_vault').create(recursive: true);
      await for (final file in folder.list()) {
        if (file is File && file.path.endsWith('.md')) {
          final name = file.uri.pathSegments.last;
          _notes[name.substring(0, name.length - 3)] = await file.readAsString();
        }
      }
      _folder = folder;
      if (mounted) context.read<AppState>().api.guardian.vaultNotes = _notes;
    } catch (error) {
      _error = 'Could not open the Vault: $error';
    }
    if (mounted) setState(() {});
  }

  File _file(String name) => File('${_folder!.path}/$name.md');

  // Writes run one at a time; a temporary file protects the old copy.
  void _queue(Future<void> Function() job) {
    _writes = _writes.then((_) => job()).catchError((Object error) {
      if (mounted) setState(() => _error = 'Saving failed: $error');
    });
  }

  void _save() {
    final name = _open;
    if (name == null || _notes[name] == _editor.text) return;
    final text = _editor.text;
    _notes[name] = text;
    _queue(() async {
      final temp = await File('${_file(name).path}.tmp').writeAsString(text, flush: true);
      await temp.rename(_file(name).path);
    });
  }

  void _show(String name) {
    _timer?.cancel();
    _save();
    if (!_notes.containsKey(name)) {
      _notes[name] = '';
      _queue(() => _file(name).writeAsString(''));
    }
    setState(() {
      _open = name;
      _editor.text = _notes[name]!;
      _preview = _editor.text.isNotEmpty;
    });
  }

  void _close() {
    _timer?.cancel();
    _save();
    setState(() => _open = null);
  }

  Future<void> _create() async {
    var typed = '';
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New note'),
        content: TextField(autofocus: true, onChanged: (v) => typed = v, onSubmitted: (v) => Navigator.pop(context, v)),
        actions: [TextButton(onPressed: () => Navigator.pop(context, typed), child: const Text('Create'))],
      ),
    );
    final safe = safeNoteName(name ?? '');
    if (safe.isNotEmpty && mounted) _show(safe);
  }

  Future<void> _delete() async {
    final name = _open!;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    _timer?.cancel();
    _notes.remove(name);
    _queue(() => _file(name).delete());
    setState(() => _open = null);
  }

  Future<GitHubService> _github() async {
    const storage = FlutterSecureStorage();
    final repo = await storage.read(key: 'github.repo') ?? '';
    final token = await storage.read(key: 'github.token') ?? '';
    if (repo.isEmpty) throw const FormatException('Connect GitHub from the chat attachment button first.');
    return GitHubService(repo, token);
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: SelectableText(text), duration: const Duration(seconds: 10)));
  }

  Future<void> _importRepo() async {
    try {
      final github = await _github();
      final files = await github.listFiles();
      var readme = '';
      if (files.contains('README.md')) readme = await github.readFile('README.md');
      var name = safeNoteName('GitHub ${github.repo}');
      if (_notes.containsKey(name)) name = '$name ${DateTime.now().millisecondsSinceEpoch}';
      final text = '# ${github.repo}\n\n## Files\n${files.take(300).map((f) => '- `$f`').join('\n')}\n\n## README\n$readme';
      if (!mounted || _folder == null) return;
      _notes[name] = text;
      _queue(() => _file(name).writeAsString(text));
      _show(name);
    } catch (error) {
      _say('$error');
    }
  }

  Future<void> _propose(String name) async {
    _save();
    final text = _editor.text;
    try {
      final github = await _github();
      if (!mounted) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Open a pull request?'),
          content: Text('docs/$name.md will be committed to a new branch in ${github.repo}. Anyone with access to the repository can read it.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Open')),
          ],
        ),
      );
      if (yes != true) return;
      _say('Pull request: ${await github.proposeFile('docs/$name.md', text, 'Update docs: $name')}');
    } catch (error) {
      _say('$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_folder == null) return Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!));
    return Column(children: [
      if (_error != null) Text(_error!, style: const TextStyle(color: Colors.redAccent)),
      Expanded(child: _open == null ? _list() : _note(_open!)),
    ]);
  }

  Widget _list() {
    final query = _query.toLowerCase();
    final names = _notes.keys
        .where((n) => n.toLowerCase().contains(query) || _notes[n]!.toLowerCase().contains(query))
        .toList()
      ..sort();
    final guardian = context.read<AppState>().api.guardian;
    return Column(children: [
      SwitchListTile(
        title: const Text('AI may use these notes'),
        subtitle: const Text('Sends up to 3 matching notes to your AI provider.'),
        value: guardian.useVault,
        onChanged: (value) => setState(() {
          guardian.setUseVault(value);
        }),
      ),
      Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Expanded(child: TextField(onChanged: (v) => setState(() => _query = v), decoration: const InputDecoration(hintText: 'Search notes'))),
          IconButton(tooltip: _graph ? 'List' : 'Graph', onPressed: () => setState(() => _graph = !_graph), icon: Icon(_graph ? Icons.list_rounded : Icons.hub_rounded)),
          IconButton(tooltip: 'New note', onPressed: _create, icon: const Icon(Icons.note_add_outlined)),
          IconButton(tooltip: 'Import GitHub repository overview', onPressed: _importRepo, icon: const Icon(Icons.cloud_download_outlined)),
        ]),
      ),
      Expanded(
        child: _graph
            ? VaultGraph(notes: {for (final name in names) name: _notes[name]!}, onOpen: _show)
            : names.isEmpty
            ? const Center(child: Text('No notes found'))
            : ListView(children: [
                for (final name in names)
                  ListTile(leading: const Icon(Icons.description_outlined), title: Text(name), onTap: () => _show(name)),
              ]),
      ),
    ]);
  }

  Widget _note(String name) {
    final backlinks = _notes.keys.where((n) => n != name && wikiLinks(_notes[n]!).contains(name)).toList();
    return Column(children: [
      Row(children: [
        IconButton(tooltip: 'All notes', onPressed: _close, icon: const Icon(Icons.arrow_back_rounded)),
        Expanded(child: Text(name, overflow: TextOverflow.ellipsis)),
        IconButton(
          tooltip: _preview ? 'Edit' : 'Preview',
          onPressed: () {
            _save();
            setState(() => _preview = !_preview);
          },
          icon: Icon(_preview ? Icons.edit_outlined : Icons.visibility_outlined),
        ),
        IconButton(tooltip: 'Send to GitHub as pull request', onPressed: () => _propose(name), icon: const Icon(Icons.merge_type_rounded)),
        IconButton(tooltip: 'Delete', onPressed: _delete, icon: const Icon(Icons.delete_outline_rounded)),
      ]),
      Expanded(
        child: _preview
            ? Directionality(
                textDirection: textDirectionOf(_editor.text),
                child: Markdown(
                  data: linkedMarkdown(_editor.text),
                  builders: {'pre': CodeBlockBuilder()},
                  onTapLink: (text, href, title) {
                    if (href != null && href.startsWith('wiki:')) {
                      final target = safeNoteName(Uri.decodeComponent(href.substring(5)));
                      if (target.isNotEmpty) _show(target);
                    }
                  },
                ),
              )
            : Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  controller: _editor,
                  expands: true,
                  maxLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  decoration: const InputDecoration(hintText: 'Write Markdown. Link notes with [[Name]].'),
                  onChanged: (_) {
                    _timer?.cancel();
                    _timer = Timer(const Duration(milliseconds: 600), _save);
                  },
                ),
              ),
      ),
      if (backlinks.isNotEmpty)
        Wrap(spacing: 6, children: [
          for (final link in backlinks) ActionChip(label: Text('← $link'), onPressed: () => _show(link)),
        ]),
    ]);
  }
}
