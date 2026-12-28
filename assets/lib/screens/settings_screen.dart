import 'dart:convert';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_theme.dart';
import '../state/app_state.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _prompt;
  bool _backupBusy = false;

  @override
  void initState() {
    super.initState();
    _prompt = TextEditingController(text: context.read<AppState>().systemPrompt);
  }

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _exportBackup(AppState state) async {
    setState(() => _backupBusy = true);
    try {
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/trolai_backup_${DateTime.now().millisecondsSinceEpoch}.json');
      await file.writeAsString(state.exportBackup(), encoding: utf8, flush: true);
      await SharePlus.instance.share(ShareParams(
        title: 'TroLAí backup',
        text: 'TroLAí backup. API keys are intentionally excluded. Store this file privately.',
        files: [XFile(file.path, mimeType: 'application/json')],
      ));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Backup prepared. API keys were not included.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Backup export failed: $error')));
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  String _csvCell(Object value) {
    var text = value.toString();
    // Prevent spreadsheet apps from evaluating exported user/model text as a formula.
    if (RegExp(r'^[\s]*[=+@-]').hasMatch(text)) text = '\'$text';
    final escaped = text.replaceAll('"', '""');
    return '"$escaped"';
  }

  Future<void> _exportUsageCsv(AppState state) async {
    try {
      final rows = <String>[
        ['created_at', 'provider_profile', 'model', 'input_tokens', 'output_tokens', 'cost_usd', 'estimated']
            .map(_csvCell).join(','),
      ];
      for (final entry in state.usage) {
        rows.add([
          entry.createdAt.toIso8601String(),
          entry.connectionName,
          entry.modelId,
          entry.inputTokens,
          entry.outputTokens,
          entry.costUsd.toStringAsFixed(10),
          entry.estimated,
        ].map(_csvCell).join(','));
      }
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/trolai_usage_${DateTime.now().millisecondsSinceEpoch}.csv');
      await file.writeAsString(rows.join('\r\n'), encoding: utf8, flush: true);
      await SharePlus.instance.share(ShareParams(
        title: 'TroLAí usage report',
        files: [XFile(file.path, mimeType: 'text/csv')],
      ));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Usage export failed: $error')));
    }
  }

  Future<void> _importBackup(AppState state) async {
    try {
      final result = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['json'], withData: true);
      if (result == null || result.files.isEmpty || !mounted) return;
      final backupBytes = result.files.single.bytes;
      if (backupBytes == null) throw const FormatException('Could not read the selected backup file. Try selecting it again.');
      if (backupBytes.length > 80 * 1024 * 1024) throw const FormatException('Backup file is too large (maximum 80 MB).');
      if (backupBytes.isEmpty) throw const FormatException('The selected backup file is empty.');
      final backupText = utf8.decode(backupBytes, allowMalformed: false);
      final mode = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: const Text('Restore backup'),
        content: const Text('Replace all local chats and settings, or merge the backup with the existing data? Provider API keys are never restored.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Merge')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Replace all')),
        ],
      ));
      if (mode == null || !mounted) return;
      await state.importBackup(backupText, replaceExisting: mode);
      if (!mounted) return;
      _prompt.text = state.systemPrompt;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Backup restored. Re-enter API keys to reconnect providers.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Backup import failed: $error')));
    }
  }

  Future<void> _confirmClear(BuildContext context, AppState state, {required bool usage}) async {
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(usage ? 'Clear usage history?' : 'Delete all conversations?'),
      content: Text(usage ? 'All locally recorded usage and estimated costs will be deleted.' : 'This permanently deletes all conversations and attachments stored by TroLAí.'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete'))],
    ));
    if (ok == true && context.mounted) {
      if (usage) {
        await state.clearUsage();
      } else {
        await state.clearHistory();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 30),
      children: [
        const Text('Settings', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 5),
        const Text('Make TroLAí work the way you think.', style: TextStyle(color: AppTheme.muted)),
        const SizedBox(height: 24),
        _sectionTitle('FREE AI WORKFLOWS'),
        const SizedBox(height: 9),
        _panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
          Text('Advanced tools are free for everyone', style: TextStyle(fontWeight: FontWeight.w800)),
          SizedBox(height: 6),
          Text('Use 2-Stage Research, Live Model Switch, Model Profiles and Prompt Compiler directly from the chat toolbar. These workflows use your selected provider and may add API usage charges.', style: TextStyle(color: AppTheme.muted, fontSize: 11, height: 1.5)),
          SizedBox(height: 10),
          _FreeFeatureRow(icon: Icons.travel_explore_rounded, title: '2-Stage Research', subtitle: 'Plan + report using your model. No live web search.'),
          _FreeFeatureRow(icon: Icons.swap_horiz_rounded, title: 'Live Model Switch', subtitle: 'Change provider or model inside a conversation.'),
          _FreeFeatureRow(icon: Icons.tune_rounded, title: 'Model Profiles', subtitle: 'Save and reuse model and generation settings.'),
          _FreeFeatureRow(icon: Icons.auto_fix_high_rounded, title: 'Prompt Compiler', subtitle: 'Turn rough requests into structured prompts.'),
        ])),
        const SizedBox(height: 20),
        _sectionTitle('PERSONALIZATION'),
        const SizedBox(height: 9),
        _panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Appearance', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
              ButtonSegment(value: false, label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
            ],
            selected: {state.isDarkTheme},
            onSelectionChanged: (value) => state.setDarkTheme(value.first),
          ),
          const SizedBox(height: 17),
          const Text('System prompt', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 5),
          const Text('Instructions sent before each conversation.', style: TextStyle(color: AppTheme.muted, fontSize: 11)),
          const SizedBox(height: 12),
          TextField(controller: _prompt, minLines: 3, maxLines: 6, decoration: const InputDecoration(hintText: 'How should the assistant behave?')),
          const SizedBox(height: 10),
          Align(alignment: Alignment.centerRight, child: FilledButton.tonal(onPressed: () async {
            await state.savePreferences(prompt: _prompt.text);
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('System prompt saved')));
          }, child: const Text('Save prompt'))),
        ])),
        const SizedBox(height: 20),
        _sectionTitle('GENERATION'),
        const SizedBox(height: 9),
        _panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [const Expanded(child: Text('Temperature', style: TextStyle(fontWeight: FontWeight.w700))), Text(state.temperature.toStringAsFixed(2), style: const TextStyle(color: AppTheme.accent, fontWeight: FontWeight.w700))]),
          Slider(value: state.temperature, min: 0, max: 2, divisions: 40, onChanged: (value) => state.savePreferences(newTemperature: value)),
          const Divider(height: 18),
          Row(children: [const Expanded(child: Text('Maximum output tokens', style: TextStyle(fontWeight: FontWeight.w700))), Text('${state.maxTokens}', style: const TextStyle(color: AppTheme.accent, fontWeight: FontWeight.w700))]),
          Slider(value: state.maxTokens.toDouble(), min: 256, max: 32768, divisions: 127, onChanged: (value) => state.savePreferences(newMaxTokens: value.round())),
          const Divider(height: 18),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Voice input and read aloud'), subtitle: const Text('Uses Android speech recognition and text-to-speech.', style: TextStyle(color: AppTheme.muted, fontSize: 11)), value: state.voiceEnabled, onChanged: state.setVoiceEnabled),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Local tool calling'), subtitle: const Text('Allow supported models to use calculator, word count and device time.', style: TextStyle(color: AppTheme.muted, fontSize: 11)), value: state.toolsEnabled, onChanged: state.setToolsEnabled),
          const Text('Tool calls are restricted to local, read-only helpers. TroLAí does not expose shell commands or arbitrary code execution.', style: TextStyle(color: AppTheme.muted, fontSize: 11, height: 1.4)),
        ])),
        const SizedBox(height: 20),
        _sectionTitle('USAGE & COSTS'),
        const SizedBox(height: 9),
        _GuardianPanel(state: state),
        const SizedBox(height: 12),
        _panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: _usageStat('Input tokens', state.totalInputTokens.toString())),
            Expanded(child: _usageStat('Output tokens', state.totalOutputTokens.toString())),
            Expanded(child: _usageStat('Estimated cost', '\$${state.totalCostUsd.toStringAsFixed(4)}')),
          ]),
          const SizedBox(height: 12),
          const Text('Cost is calculated only when you configure per-model prices in Models. Token counts are provider-reported when available; otherwise TroLAí estimates tokens from text length.', style: TextStyle(color: AppTheme.muted, fontSize: 11, height: 1.45)),
          const SizedBox(height: 9),
          if (state.usage.isEmpty)
            const Text('No recorded requests yet.', style: TextStyle(color: AppTheme.muted, fontSize: 12))
          else
            ...state.usage.take(8).map((entry) => Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(entry.modelId, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)), Text('${entry.connectionName} · ${entry.inputTokens} in / ${entry.outputTokens} out${entry.estimated ? ' · estimated' : ''}', style: const TextStyle(color: AppTheme.muted, fontSize: 10))])),
                Text('\$${entry.costUsd.toStringAsFixed(5)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
              ]),
            )),
          const SizedBox(height: 8),
          Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
            TextButton.icon(onPressed: state.usage.isEmpty ? null : () => _exportUsageCsv(state), icon: const Icon(Icons.download_outlined, size: 16), label: const Text('Export CSV')),
            TextButton(onPressed: state.usage.isEmpty ? null : () => _confirmClear(context, state, usage: true), child: const Text('Clear history')),
          ]),
        ])),
        const SizedBox(height: 20),
        _sectionTitle('DATA & BACKUPS'),
        const SizedBox(height: 9),
        _panel(child: Column(children: [
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.upload_file_outlined), title: const Text('Export full backup'), subtitle: const Text('Chats, attachments, settings, usage and model prices.', style: TextStyle(fontSize: 11, color: AppTheme.muted)), trailing: _backupBusy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.chevron_right), onTap: _backupBusy ? null : () => _exportBackup(state)),
          const Divider(height: 1),
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.file_download_outlined), title: const Text('Import backup'), subtitle: const Text('Merge or replace local data. API keys are excluded.', style: TextStyle(fontSize: 11, color: AppTheme.muted)), trailing: const Icon(Icons.chevron_right), onTap: () => _importBackup(state)),
          const Divider(height: 1),
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.delete_sweep_outlined, color: Color(0xFFE88B8B)), title: const Text('Delete all chats'), subtitle: const Text('Remove local conversations and attachments.', style: TextStyle(fontSize: 11, color: AppTheme.muted)), onTap: () => _confirmClear(context, state, usage: false)),
        ])),
        const SizedBox(height: 20),
        _panel(child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Privacy & security', style: TextStyle(fontWeight: FontWeight.w700)),
          SizedBox(height: 8),
          Text('TroLAí is a BYOK client. Provider keys are stored in Android secure storage and are not included in backups. Prompts, images and supported files are sent directly to your selected provider. A compromised or rooted device may expose app data.', style: TextStyle(color: AppTheme.muted, fontSize: 11, height: 1.5)),
          SizedBox(height: 10),
          Text('TroLAí is independent and is not affiliated with OpenAI, Anthropic or OpenRouter. Provider access and billing are controlled by each provider.', style: TextStyle(color: AppTheme.muted, fontSize: 11, height: 1.5)),
        ])),
        const SizedBox(height: 15),
        const Center(child: Text('TroLAí 2.4.9 · Your models. Your keys. Your AI.', style: TextStyle(color: AppTheme.muted, fontSize: 10))),
      ],
    );
  }

  Widget _usageStat(String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: 3),
        Text(label, style: const TextStyle(fontSize: 10, color: AppTheme.muted)),
      ]);

  Widget _sectionTitle(String title) => Text(title, style: const TextStyle(color: AppTheme.muted, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.4));
  Widget _panel({required Widget child}) => Container(padding: const EdgeInsets.all(15), decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(18)), child: child);
}


class _FreeFeatureRow extends StatelessWidget {
  const _FreeFeatureRow({required this.icon, required this.title, required this.subtitle});

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: AppTheme.accent),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(subtitle, style: const TextStyle(fontSize: 10, color: AppTheme.muted)),
          ])),
        ]),
      );
}

class _GuardianPanel extends StatefulWidget {
  const _GuardianPanel({required this.state});
  final AppState state;

  @override
  State<_GuardianPanel> createState() => _GuardianPanelState();
}

class _GuardianPanelState extends State<_GuardianPanel> {
  @override
  Widget build(BuildContext context) {
    final guardian = widget.state.api.guardian;
    Widget toggle(String title, String help, bool value, void Function(bool) set) => SwitchListTile(
          title: Text(title),
          subtitle: Text(help, style: const TextStyle(color: AppTheme.muted, fontSize: 11)),
          value: value,
          onChanged: (next) {
            setState(() => set(next));
            guardian.save();
          },
        );
    return Card(
      child: Column(children: [
        toggle('Token Guardian', 'Sends repeated text files only once.', guardian.enabled, (v) => guardian.enabled = v),
        toggle('Aggressive optimization', 'Also shortens long older replies.', guardian.aggressive, (v) => guardian.aggressive = v),
        toggle('Short replies', 'Asks the model to be concise. Code stays complete.', guardian.shortReplies, (v) => guardian.shortReplies = v),
        toggle('Claude prompt caching', 'Cheaper follow-ups; the first write costs extra.', guardian.promptCache, (v) => guardian.promptCache = v),
        toggle('Quality Lock', 'No shortening in code chats or when you refer back.', guardian.qualityLock, (v) => guardian.qualityLock = v),
        ListTile(
          title: Text('~${guardian.estimatedTokensSaved} input tokens saved (estimate)'),
          subtitle: Text('${guardian.requests} requests · ${guardian.cachedTokens} tokens read from cache'),
        ),
      ]),
    );
  }
}
