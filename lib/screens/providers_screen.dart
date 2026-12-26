import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../models/ai_provider.dart';
import '../services/api_service.dart';
import '../state/app_state.dart';

class ProvidersScreen extends StatelessWidget {
  const ProvidersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return CustomScrollView(slivers: [
      const SliverToBoxAdapter(child: Padding(
        padding: EdgeInsets.fromLTRB(20, 22, 20, 6),
        child: Text('Providers', style: TextStyle(fontSize: 27, fontWeight: FontWeight.w800, letterSpacing: -.8)),
      )),
      const SliverToBoxAdapter(child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 18),
        child: Text('Connect and organize your own API credentials.', style: TextStyle(color: AppTheme.muted)),
      )),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        sliver: SliverList(delegate: SliverChildListDelegate([
          ...ProviderKind.values.map((kind) => _ProviderGroup(kind: kind)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(18)),
            child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.shield_outlined, color: AppTheme.accent),
              SizedBox(width: 11),
              Expanded(child: Text(
                'API keys are stored in Android secure storage. Backups never contain API keys. Requests go directly from your device to the selected provider. API usage may incur provider charges.',
                style: TextStyle(color: AppTheme.muted, height: 1.45, fontSize: 12),
              )),
            ]),
          ),
        ])),
      ),
    ]);
  }
}

class _ProviderGroup extends StatelessWidget {
  const _ProviderGroup({required this.kind});
  final ProviderKind kind;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final profiles = state.connectionsFor(kind);
    return Container(
      margin: const EdgeInsets.only(bottom: 13),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 40, height: 40, decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(13)), child: Icon(_icon(kind), color: AppTheme.accent)),
          const SizedBox(width: 11),
          Expanded(child: Text(kind.label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
          IconButton.filledTonal(
            tooltip: 'Add profile',
            onPressed: () => _edit(context, kind),
            icon: const Icon(Icons.add_rounded),
          ),
        ]),
        if (profiles.isEmpty)
          const Padding(padding: EdgeInsets.only(top: 10), child: Text('No profiles yet. Add one to connect this provider.', style: TextStyle(color: AppTheme.muted, fontSize: 12)))
        else ...[
          const SizedBox(height: 8),
          ...profiles.map((profile) {
            final hasKey = state.hasKey(profile.id);
            final active = state.selectedConnectionId == profile.id;
            final connected = profile.enabled && hasKey;
            return Container(
              margin: const EdgeInsets.only(top: 7),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: active ? AppTheme.accent.withValues(alpha: .55) : Theme.of(context).dividerColor),
              ),
              child: ListTile(
                dense: true,
                title: Text(profile.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                subtitle: Text('${connected ? 'Enabled · Key saved' : hasKey ? 'Disabled · Key saved' : 'API key required'}  •  ${Uri.tryParse(profile.baseUrl)?.host ?? profile.baseUrl}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.muted, fontSize: 10)),
                leading: Icon(connected ? Icons.cloud_done_outlined : Icons.cloud_off_outlined, color: connected ? AppTheme.accent : AppTheme.muted, size: 20),
                trailing: PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'edit') _edit(context, kind, existingId: profile.id);
                    if (value == 'remove') _confirmDelete(context, profile.id, profile.name);
                    if (value == 'select') state.setSelectedConnection(profile.id).catchError((error) => _showError(context, error));
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'select', child: Text('Use this profile')),
                    const PopupMenuItem(value: 'edit', child: Text('Edit profile')),
                    const PopupMenuItem(value: 'remove', child: Text('Delete profile')),
                  ],
                ),
                onTap: connected ? () => state.setSelectedConnection(profile.id) : () => _edit(context, kind, existingId: profile.id),
              ),
            );
          }),
        ],
      ]),
    );
  }

  static IconData _icon(ProviderKind kind) => switch (kind) {
        ProviderKind.openAI => Icons.auto_awesome,
        ProviderKind.anthropic => Icons.bubble_chart_outlined,
        ProviderKind.openRouter => Icons.alt_route_rounded,
        ProviderKind.custom => Icons.api_rounded,
      };

  static Future<void> _confirmDelete(BuildContext context, String id, String name) async {
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Delete provider profile?'),
      content: Text('“$name” and its saved API key will be removed from this device. Existing chat history will remain.'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete'))],
    ));
    if (ok == true && context.mounted) await context.read<AppState>().removeConnection(id);
  }

  static Future<void> _edit(BuildContext context, ProviderKind kind, {String? existingId}) async {
    final state = context.read<AppState>();
    final existing = state.connectionById(existingId);
    final name = TextEditingController(text: existing?.name ?? (kind == ProviderKind.custom ? 'My custom endpoint' : kind.label));
    final base = TextEditingController(text: existing?.baseUrl ?? kind.defaultBaseUrl);
    final key = TextEditingController();
    var enabled = existing?.enabled ?? true;
    var obscure = true;
    var busy = false;
    String? status;
    bool? statusOk;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) => StatefulBuilder(builder: (context, setModal) => SafeArea(child: Padding(
        padding: EdgeInsets.fromLTRB(20, 18, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: Text(existing == null ? 'Add ${kind.label} profile' : 'Edit ${kind.label} profile', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
            IconButton(onPressed: busy ? null : () => Navigator.pop(sheetContext), icon: const Icon(Icons.close)),
          ]),
          const SizedBox(height: 12),
          const Text('Profile name', style: TextStyle(fontSize: 12, color: AppTheme.muted)),
          const SizedBox(height: 6),
          TextField(controller: name, decoration: const InputDecoration(hintText: 'Personal / Work / Fast key')),
          const SizedBox(height: 13),
          const Text('HTTPS API base URL', style: TextStyle(fontSize: 12, color: AppTheme.muted)),
          const SizedBox(height: 6),
          TextField(controller: base, keyboardType: TextInputType.url, autocorrect: false, decoration: const InputDecoration(hintText: 'https://api.example.com/v1')),
          const SizedBox(height: 13),
          const Text('API key', style: TextStyle(fontSize: 12, color: AppTheme.muted)),
          const SizedBox(height: 6),
          TextField(
            controller: key,
            obscureText: obscure,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: state.hasKey(existingId ?? '') ? 'Saved key exists · enter to replace' : 'Paste API key',
              suffixIcon: IconButton(onPressed: () => setModal(() => obscure = !obscure), icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined)),
            ),
          ),
          const SizedBox(height: 7),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Enable profile', style: TextStyle(fontSize: 14)), value: enabled, onChanged: (value) => setModal(() => enabled = value)),
          if (status != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(status!, style: TextStyle(color: statusOk == true ? AppTheme.accent : const Color(0xFFFF9999), fontSize: 12))),
          Row(children: [
            Expanded(child: OutlinedButton(
              onPressed: busy ? null : () async {
                setModal(() { busy = true; status = null; });
                String? newId;
                try {
                  newId = await state.saveConnection(id: existingId, kind: kind, name: name.text, baseUrl: base.text, apiKey: key.text, enabled: enabled);
                  await state.testConnection(newId);
                  await state.refreshModels(newId);
                  if (sheetContext.mounted) setModal(() { status = 'Connection successful. Models were loaded.'; statusOk = true; });
                } catch (error) {
                  if (sheetContext.mounted) setModal(() {
                    final detail = error is ApiException ? error.message : error.toString();
                    status = newId == null ? detail : 'Profile was saved, but testing failed: $detail';
                    statusOk = false;
                  });
                } finally { if (sheetContext.mounted) setModal(() => busy = false); }
              },
              child: busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save + test models'),
            )),
            const SizedBox(width: 9),
            Expanded(child: FilledButton(
              onPressed: busy ? null : () async {
                try {
                  await state.saveConnection(id: existingId, kind: kind, name: name.text, baseUrl: base.text, apiKey: key.text, enabled: enabled);
                  if (sheetContext.mounted) Navigator.pop(sheetContext);
                } catch (error) {
                  if (sheetContext.mounted) setModal(() { status = error.toString(); statusOk = false; });
                }
              },
              child: const Text('Save only'),
            )),
          ]),
          const SizedBox(height: 7),
          const Text('Keys stay in secure storage and are never included in backups. Changing an endpoint requires entering its key again.', style: TextStyle(color: AppTheme.muted, fontSize: 11, height: 1.4)),
        ])),
      ))),
    );
    name.dispose();
    base.dispose();
    key.dispose();
  }

  static void _showError(BuildContext context, Object error) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
  }
}
