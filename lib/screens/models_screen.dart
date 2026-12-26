import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/ai_provider.dart';
import '../core/app_theme.dart';
import '../state/app_state.dart';

class ModelsScreen extends StatefulWidget {
  const ModelsScreen({super.key});
  @override
  State<ModelsScreen> createState() => _ModelsScreenState();
}

class _ModelsScreenState extends State<ModelsScreen> {
  final _search = TextEditingController();
  bool _loading = false;
  bool _favoritesOnly = false;
  String? _error;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh(AppState state) async {
    final connection = state.selectedConnection;
    if (connection == null) return;
    setState(() { _loading = true; _error = null; });
    try {
      await state.refreshModels(connection.id);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addManualModel(AppState state) async {
    final connection = state.selectedConnection;
    if (connection == null) return;
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add model ID'),
        content: TextField(controller: controller, autofocus: true, autocorrect: false, decoration: const InputDecoration(hintText: 'Exact model ID from your provider')),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Add'))],
      ),
    );
    controller.dispose();
    if (value == null || value.isEmpty || !mounted) return;
    try {
      await state.addManualModel(connection.id, value);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _editPricing(AppState state, String modelId) async {
    final connection = state.selectedConnection;
    if (connection == null) return;
    final current = state.priceFor(connection.id, modelId);
    final input = TextEditingController(text: current.inputUsdPerMillion.toString());
    final output = TextEditingController(text: current.outputUsdPerMillion.toString());
    try {
      final saved = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: Text('Pricing · $modelId', maxLines: 2, overflow: TextOverflow.ellipsis),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Enter the provider price in USD per 1 million tokens. Leave both at 0 when unknown.', style: TextStyle(color: AppTheme.muted, fontSize: 12)),
          const SizedBox(height: 12),
          TextField(controller: input, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Input USD / 1M tokens')),
          const SizedBox(height: 10),
          TextField(controller: output, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Output USD / 1M tokens')),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save rates'))],
      ));
      if (saved != true) return;
      final inRate = double.tryParse(input.text.trim());
      final outRate = double.tryParse(output.text.trim());
      if (inRate == null || outRate == null || !inRate.isFinite || !outRate.isFinite || inRate < 0 || outRate < 0 || inRate > 100000 || outRate > 100000) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter valid non-negative prices.')));
        return;
      }
      await state.setModelPrice(connection.id, modelId, ModelPrice(inputUsdPerMillion: inRate, outputUsdPerMillion: outRate));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save model pricing: $error')));
    } finally {
      input.dispose();
      output.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final connection = state.selectedConnection;
    final query = _search.text.trim().toLowerCase();
    final models = state.models.where((model) =>
        (!_favoritesOnly || state.isFavoriteModel(connection?.id ?? '', model.id)) &&
        (model.id.toLowerCase().contains(query) || model.title.toLowerCase().contains(query))).toList();
    return Column(children: [
      const Padding(padding: EdgeInsets.fromLTRB(20, 22, 20, 5), child: Align(alignment: Alignment.centerLeft, child: Text('Models', style: TextStyle(fontSize: 27, fontWeight: FontWeight.w800, letterSpacing: -.8)))),
      const Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 15), child: Align(alignment: Alignment.centerLeft, child: Text('Discover, select and price the models available to your API keys.', style: TextStyle(color: AppTheme.muted, fontSize: 12)))),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          Expanded(child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(14)),
            child: DropdownButtonHideUnderline(child: DropdownButton<String>(
              value: connection != null && connection.enabled && state.hasKey(connection.id) ? connection.id : null,
              isExpanded: true,
              hint: const Text('Choose provider profile'),
              dropdownColor: Theme.of(context).colorScheme.surface,
              items: state.connections.where((item) => item.enabled && state.hasKey(item.id)).map((item) => DropdownMenuItem(value: item.id, child: Text(item.name, overflow: TextOverflow.ellipsis))).toList(),
              onChanged: _loading ? null : (value) { if (value != null) state.setSelectedConnection(value); },
            )),
          )),
          const SizedBox(width: 8),
          IconButton.filledTonal(tooltip: 'Refresh live model catalog', onPressed: _loading || connection == null ? null : () => _refresh(state), icon: _loading ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh_rounded)),
          IconButton.filledTonal(tooltip: 'Add model ID', onPressed: connection == null ? null : () => _addManualModel(state), icon: const Icon(Icons.add_rounded)),
        ]),
      ),
      Padding(padding: const EdgeInsets.fromLTRB(16, 11, 16, 8), child: TextField(controller: _search, onChanged: (_) => setState(() {}), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search models'))),
      Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Align(alignment: Alignment.centerLeft, child: SegmentedButton<bool>(
        segments: const [ButtonSegment(value: false, label: Text('All')), ButtonSegment(value: true, label: Text('Favorites'))],
        selected: {_favoritesOnly},
        onSelectionChanged: (value) => setState(() => _favoritesOnly = value.first),
        showSelectedIcon: false,
      ))),
      if (_error != null) Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 8), child: Text(_error!, style: const TextStyle(color: Color(0xFFFF9999), fontSize: 12))),
      Expanded(
        child: connection == null
            ? const Center(child: Padding(padding: EdgeInsets.all(28), child: Text('Add and enable a provider profile first.', textAlign: TextAlign.center, style: TextStyle(color: AppTheme.muted))))
            : models.isEmpty
                ? Center(child: Padding(padding: const EdgeInsets.all(30), child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.view_in_ar_outlined, size: 40, color: AppTheme.muted),
                    const SizedBox(height: 12),
                    const Text('No models loaded yet', style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    const Text('Refresh the live catalog or add an exact model ID manually.', textAlign: TextAlign.center, style: TextStyle(color: AppTheme.muted, fontSize: 12)),
                    const SizedBox(height: 12),
                    Wrap(spacing: 8, children: [TextButton(onPressed: () => _refresh(state), child: const Text('Load models')), TextButton(onPressed: () => _addManualModel(state), child: const Text('Add manually'))]),
                  ])))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    itemCount: models.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final model = models[index];
                      final selected = state.selectedModel == model.id;
                      final price = state.priceFor(connection.id, model.id);
                      return ListTile(
                        tileColor: Theme.of(context).colorScheme.surface,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15), side: BorderSide(color: selected ? AppTheme.accent.withValues(alpha: .45) : Theme.of(context).dividerColor)),
                        leading: const CircleAvatar(backgroundColor: AppTheme.elevated, child: Icon(Icons.memory_rounded, color: AppTheme.accent, size: 19)),
                        title: Text(model.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        subtitle: Text('${model.contextLength == null ? connection.name : '${model.contextLength} context'}  ·  ${price.inputUsdPerMillion == 0 && price.outputUsdPerMillion == 0 ? 'Price not set' : 'Pricing configured'}', style: const TextStyle(fontSize: 10, color: AppTheme.muted)),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(tooltip: state.isFavoriteModel(connection.id, model.id) ? 'Remove favorite' : 'Add favorite', onPressed: () => state.toggleFavoriteModel(connection.id, model.id), icon: Icon(state.isFavoriteModel(connection.id, model.id) ? Icons.star_rounded : Icons.star_outline_rounded, size: 19, color: state.isFavoriteModel(connection.id, model.id) ? AppTheme.accent : AppTheme.muted)),
                          IconButton(tooltip: 'Set model pricing', onPressed: () => _editPricing(state, model.id), icon: const Icon(Icons.payments_outlined, size: 19, color: AppTheme.muted)),
                          Icon(selected ? Icons.check_circle : Icons.circle_outlined, color: selected ? AppTheme.accent : AppTheme.muted, size: 19),
                        ]),
                        onTap: () async { await state.setModel(model.id); },
                      );
                    },
                  ),
      ),
    ]);
  }
}
