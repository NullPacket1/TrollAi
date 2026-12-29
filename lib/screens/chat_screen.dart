import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:provider/provider.dart';
import 'package:cross_file/cross_file.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_theme.dart';
import '../core/glass.dart';
import '../core/text_direction.dart';
import 'code_block.dart';
import 'github_sheet.dart';
import 'prompt_bar.dart';
import '../models/ai_provider.dart';
import '../models/chat_message.dart';
import '../services/workflow_prompts.dart';
import '../services/api_service.dart';
import '../services/document_extractor.dart';
import '../services/voice_service.dart';
import '../state/app_state.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _voice = VoiceService();
  final _documentExtractor = DocumentExtractor();
  final List<ChatAttachment> _pendingAttachments = [];
  ChatThread? _thread;
  bool _sending = false;
  bool _listening = false;
  bool _processingAttachments = false;
  bool _stopped = false;
  http.Client? _client;
  // Kept between messages so the connection can be reused.
  http.Client? _warm;
  final Set<http.Client> _comparisonClients = {};
  String? _error;
  AppState? _observedState;
  bool _voiceWasEnabled = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final currentState = context.read<AppState>();
    if (!identical(_observedState, currentState)) {
      _observedState?.removeListener(_onAppStateChanged);
      _observedState = currentState;
      _voiceWasEnabled = currentState.voiceEnabled;
      currentState.addListener(_onAppStateChanged);
    }
  }

  void _onAppStateChanged() {
    final enabled = _observedState?.voiceEnabled ?? true;
    if (_voiceWasEnabled && !enabled) {
      _listening = false;
      unawaited(_stopVoiceFeatures());
      if (mounted) setState(() {});
    }
    _voiceWasEnabled = enabled;
  }

  Future<void> _stopVoiceFeatures() async {
    // Best-effort cleanup: settings changes must never leave the microphone or
    // text-to-speech running, even if an Android speech service is unavailable.
    try {
      await _voice.stopListening();
    } catch (_) {}
    try {
      await _voice.stopSpeaking();
    } catch (_) {}
  }

  @override
  void dispose() {
    _observedState?.removeListener(_onAppStateChanged);
    _stopped = true;
    _client?.close();
    _warm?.close();
    _warm = null;
    for (final client in _comparisonClients.toList()) { client.close(); }
    _comparisonClients.clear();
    unawaited(_voice.dispose());
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _stop() {
    _stopped = true;
    _client?.close();
    _warm?.close();
    _warm = null;
    for (final client in _comparisonClients.toList()) { client.close(); }
    _comparisonClients.clear();
  }

  Future<void> _send({String? overrideText, bool addUserMessage = true, List<ChatAttachment>? attachments}) async {
    final text = (overrideText ?? _input.text).trim();
    final chosenAttachments = attachments ?? List<ChatAttachment>.from(_pendingAttachments);
    if ((text.isEmpty && chosenAttachments.isEmpty) || _sending) return;

    final state = context.read<AppState>();
    final connection = state.selectedConnection;
    if (connection == null || !connection.enabled || !state.hasKey(connection.id)) {
      setState(() => _error = 'Add and enable a provider profile in Providers before sending a message.');
      return;
    }
    if (state.selectedModel.isEmpty) {
      setState(() => _error = 'Load a model in Models or add its exact model ID manually.');
      return;
    }

    _stopped = false;
    final client = _client = _warm ??= IOClient(HttpClient()..idleTimeout = const Duration(seconds: 90));
    var failed = false;
    final thread = (_thread == null ? null : state.threadById(_thread!.id)) ?? state.createThread();
    _thread = thread;
    thread.modelId = state.selectedModel;
    thread.provider = connection.kind.name;
    thread.connectionId = connection.id;
    if (addUserMessage) {
      state.addMessage(thread, ChatMessage(role: MessageRole.user, content: text, attachments: chosenAttachments));
    }
    _input.clear();
    _pendingAttachments.clear();
    setState(() { _sending = true; _error = null; });

    final assistant = ChatMessage(role: MessageRole.assistant, content: '');
    state.addMessage(thread, assistant);
    var response = '';
    int? inputUsage;
    int? outputUsage;
    try {
      final history = thread.messages.where((message) =>
          message.id != assistant.id && (message.content.isNotEmpty || message.attachments.isNotEmpty) && !message.content.startsWith('Request failed:')).toList();
      final stream = state.api.streamChat(
        config: connection.config,
        apiKey: state.keyFor(connection.id),
        model: state.selectedModel,
        messages: history,
        systemPrompt: state.systemPrompt,
        temperature: state.temperature,
        maxTokens: state.maxTokens,
        toolsEnabled: state.toolsEnabled,
        onUsage: (input, output) {
          if (input != null) inputUsage = (inputUsage ?? 0) + input;
          if (output != null) outputUsage = (outputUsage ?? 0) + output;
        },
        client: client,
      );
      // Redrawing Markdown for every token is slow, so batch screen updates.
      final sinceDraw = Stopwatch()..start();
      var drawn = false;
      await for (final part in stream) {
        if (_stopped) break;
        response += part;
        if (drawn && sinceDraw.elapsedMilliseconds < 80) continue;
        drawn = true;
        sinceDraw.reset();
        state.updateAssistantMessage(thread, assistant.id, response, persist: false);
        _scrollToBottom();
      }
      if (response.isEmpty && !_stopped) throw ApiException('The provider returned an empty response.');
      state.updateAssistantMessage(thread, assistant.id, response);
      // A stopped stream can still have consumed billable tokens. Record any
      // partial output we received rather than silently dropping that usage.
      if (response.isNotEmpty) {
        final allPromptText = history.map((message) => '${message.content} ${message.attachments.map((a) => a.extractedText ?? a.name).join(' ')}').join(' ');
        final estimatedInput = (allPromptText.length / 4).ceil().clamp(1, 10000000).toInt();
        final estimatedOutput = (response.length / 4).ceil().clamp(1, 10000000).toInt();
        await state.recordUsage(
          connectionName: connection.name,
          connectionId: connection.id,
          modelId: state.selectedModel,
          inputTokens: inputUsage ?? estimatedInput,
          outputTokens: outputUsage ?? estimatedOutput,
          estimated: inputUsage == null || outputUsage == null,
        );
      }
    } catch (error) {
      failed = true;
      if (_stopped) {
        state.updateAssistantMessage(thread, assistant.id, response);
      } else {
        final message = error is ApiException ? error.message : _friendlyError(error);
        if (mounted) setState(() => _error = message);
        state.updateAssistantMessage(thread, assistant.id, response.isEmpty ? 'Request failed: $message' : response);
      }
    } finally {
      if (failed || _stopped || !mounted) {
        client.close();
        if (identical(_warm, client)) _warm = null;
      }
      if (identical(_client, client)) _client = null;
      if (mounted) setState(() => _sending = false);
      _scrollToBottom();
    }
  }

  String _friendlyError(Object error) {
    final value = error.toString();
    if (value.contains('SocketException') || value.contains('Failed host lookup')) return 'Could not reach the provider. Check your internet connection and endpoint URL.';
    if (value.contains('TimeoutException')) return 'The provider timed out. Try again.';
    return value;
  }

  Future<void> _pickAttachments() async {
    if (_sending || _processingAttachments) return;
    try {
      final result = await FilePicker.pickFiles(
        allowMultiple: true,
        withData: true,
        type: FileType.custom,
        allowedExtensions: const [
          'png', 'jpg', 'jpeg', 'webp', 'gif',
          'txt', 'md', 'csv', 'json', 'xml', 'log', 'yaml', 'yml', 'html', 'css', 'js', 'dart', 'py', 'java', 'kt', 'sh', 'sql',
          'pdf', 'docx', 'xlsx', 'xlsm', 'pptx',
          'mp3', 'mp4', 'm4a', 'wav', 'webm', 'mpeg', 'mpga',
        ],
      );
      if (result == null || !mounted) return;
      if (_pendingAttachments.length + result.files.length > 10) {
        throw const FormatException('You can attach up to 10 files per message.');
      }
      final selectedRawBytes = result.files.fold<int>(0, (total, file) => total + file.size);
      if (selectedRawBytes > 40 * 1024 * 1024) {
        throw const FormatException('Selected files exceed the 40 MB import safety limit. Choose fewer or smaller files.');
      }
      setState(() => _processingAttachments = true);
      final additions = <ChatAttachment>[];
      final state = context.read<AppState>();
      for (final file in result.files) {
        final bytes = file.bytes;
        if (bytes == null || bytes.isEmpty) continue;
        final extension = (file.extension ?? '').toLowerCase();
        final isImage = const {'png', 'jpg', 'jpeg', 'webp', 'gif'}.contains(extension);
        final isAudio = const {'mp3', 'mp4', 'm4a', 'wav', 'webm', 'mpeg', 'mpga'}.contains(extension);
        final isDocument = const {'pdf', 'docx', 'xlsx', 'xlsm', 'pptx'}.contains(extension);
        if (isAudio && bytes.length > 25 * 1024 * 1024) {
          throw FormatException('${file.name} is too large. Audio files must be 25 MB or smaller.');
        }
        if (isDocument && bytes.length > DocumentExtractor.maxInputBytes) {
          throw FormatException('${file.name} is too large. Documents must be 10 MB or smaller.');
        }
        if (isImage) {
          if (bytes.length > 8 * 1024 * 1024) throw FormatException('${file.name} is too large. Images must be 8 MB or smaller.');
          final mime = switch (extension) {
            'jpg' || 'jpeg' => 'image/jpeg',
            'webp' => 'image/webp',
            'gif' => 'image/gif',
            _ => 'image/png',
          };
          additions.add(ChatAttachment(name: file.name, mimeType: mime, base64Data: base64Encode(bytes)));
        } else if (isAudio) {
          final connection = state.selectedConnection;
          if (connection == null || connection.kind != ProviderKind.openAI || !connection.enabled || !state.hasKey(connection.id)) {
            throw const FormatException('To transcribe audio, select an enabled direct OpenAI profile with a saved API key.');
          }
          final transcript = await state.api.transcribeAudio(
            config: connection.config,
            apiKey: state.keyFor(connection.id),
            bytes: bytes,
            fileName: file.name,
          );
          additions.add(ChatAttachment(
            name: file.name,
            mimeType: 'text/plain',
            extractedText: '[Audio transcript]\n$transcript',
          ));
        } else if (isDocument) {
          final extracted = await _documentExtractor.extract(fileName: file.name, bytes: bytes);
          additions.add(ChatAttachment(name: file.name, mimeType: 'text/plain', extractedText: extracted));
        } else {
          if (bytes.length > 2 * 1024 * 1024) throw FormatException('${file.name} is too large. Text files must be 2 MB or smaller.');
          final extracted = utf8.decode(bytes, allowMalformed: false);
          final mime = switch (extension) {
            'json' => 'application/json',
            'csv' => 'text/csv',
            'xml' => 'application/xml',
            _ => 'text/plain',
          };
          additions.add(ChatAttachment(name: file.name, mimeType: mime, extractedText: extracted));
        }
      }
      if (!mounted) return;
      final existingBytes = _pendingAttachments.fold<int>(0, (sum, item) => sum + item.byteLength + (item.extractedText?.length ?? 0));
      final addedBytes = additions.fold<int>(0, (sum, item) => sum + item.byteLength + (item.extractedText?.length ?? 0));
      if (_pendingAttachments.length + additions.length > 10) {
        throw const FormatException('You can attach up to 10 files per message.');
      }
      if (existingBytes + addedBytes > 15 * 1024 * 1024) {
        throw const FormatException('Total attachment size cannot exceed 15 MB per message.');
      }
      setState(() => _pendingAttachments.addAll(additions));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not attach file: $error')));
    } finally {
      if (mounted) setState(() => _processingAttachments = false);
    }
  }

  Future<void> _toggleVoice() async {
    final state = context.read<AppState>();
    if (!state.voiceEnabled) return;
    if (_listening) {
      await _voice.stopListening();
      if (mounted) setState(() => _listening = false);
      return;
    }
    final startAt = _input.text;
    try {
      final started = await _voice.startListening((text, isFinal) {
        if (!mounted) return;
        setState(() {
          final prefix = startAt.trim();
          _input.text = [prefix, text].where((part) => part.isNotEmpty).join(prefix.isEmpty ? '' : ' ');
          _input.selection = TextSelection.collapsed(offset: _input.text.length);
          if (isFinal) _listening = false;
        });
      });
      if (!started) throw StateError('Speech recognition is not available. Check the microphone permission and Android speech service.');
      // The user may turn voice off while Android is initializing recognition.
      if (!mounted || !context.read<AppState>().voiceEnabled) {
        await _voice.stopListening();
        if (mounted) setState(() => _listening = false);
        return;
      }
      setState(() => _listening = true);
    } catch (error) {
      if (mounted) {
        setState(() => _listening = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _regenerate() async {
    final thread = _thread == null ? null : context.read<AppState>().threadById(_thread!.id);
    if (thread == null || _sending) return;
    final lastUserIndex = thread.messages.lastIndexWhere((message) => message.role == MessageRole.user);
    if (lastUserIndex < 0) return;
    final lastUser = thread.messages[lastUserIndex];
    await _selectThreadProvider(thread);
    if (!mounted) return;
    context.read<AppState>().trimMessagesAfter(thread, lastUser.id);
    await _send(overrideText: lastUser.content, addUserMessage: false, attachments: lastUser.attachments);
  }

  Future<void> _editMessage(ChatMessage message) async {
    final thread = _thread == null ? null : context.read<AppState>().threadById(_thread!.id);
    if (thread == null || _sending) return;
    final controller = TextEditingController(text: message.content);
    final edited = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Edit message'),
        content: TextField(controller: controller, autofocus: true, minLines: 2, maxLines: 8, decoration: const InputDecoration(hintText: 'Your message')),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Save and resend'))],
      ),
    );
    controller.dispose();
    if (edited == null || edited.isEmpty || !mounted) return;
    final state = context.read<AppState>();
    await _selectThreadProvider(thread);
    if (!mounted) return;
    state.replaceUserMessageAndTrim(thread, message.id, edited);
    await _send(overrideText: edited, addUserMessage: false);
  }

  Future<void> _selectThreadProvider(ChatThread thread) async {
    await context.read<AppState>().selectThread(thread);
    if (mounted) setState(() => _thread = thread);
  }

  Future<void> _showHistory() async {
    final state = context.read<AppState>();
    final search = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) => StatefulBuilder(builder: (context, setModal) {
        final query = search.text.trim().toLowerCase();
        final threads = state.threads.where((thread) {
          if (query.isEmpty) return true;
          return thread.title.toLowerCase().contains(query) ||
              thread.provider.toLowerCase().contains(query) ||
              thread.modelId.toLowerCase().contains(query) ||
              thread.messages.any((message) =>
                  message.content.toLowerCase().contains(query) ||
                  message.attachments.any((attachment) =>
                      attachment.name.toLowerCase().contains(query) ||
                      (attachment.extractedText?.toLowerCase().contains(query) ?? false)));
        }).toList();
        return SafeArea(child: SizedBox(height: MediaQuery.of(context).size.height * .76, child: Column(children: [
          Padding(padding: const EdgeInsets.fromLTRB(18, 14, 8, 8), child: Row(children: [const Expanded(child: Text('Conversation history', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),), IconButton(onPressed: () => Navigator.pop(sheetContext), icon: const Icon(Icons.close))])),
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: TextField(controller: search, onChanged: (_) => setModal(() {}), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search conversations'))),
          Expanded(child: threads.isEmpty ? const Center(child: Text('No matching conversations', style: TextStyle(color: AppTheme.muted))) : ListView.builder(itemCount: threads.length, itemBuilder: (_, index) {
            final thread = threads[index];
            return ListTile(
              leading: const Icon(Icons.chat_bubble_outline, color: AppTheme.muted),
              title: Text(thread.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${thread.provider} · ${thread.messages.length} messages', style: const TextStyle(fontSize: 10, color: AppTheme.muted)),
              onTap: () { Navigator.pop(sheetContext); _selectThreadProvider(thread); },
              trailing: PopupMenuButton<String>(
                onSelected: (value) async {
                  if (value == 'rename') {
                    final controller = TextEditingController(text: thread.title);
                    final title = await showDialog<String>(context: context, builder: (context) => AlertDialog(title: const Text('Rename conversation'), content: TextField(controller: controller, autofocus: true), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: const Text('Save'))]));
                    controller.dispose();
                    if (title != null) await state.renameThread(thread.id, title);
                    if (sheetContext.mounted) setModal(() {});
                  } else if (value == 'export') {
                    await _exportThread(thread);
                    if (sheetContext.mounted) setModal(() {});
                  } else if (value == 'delete') {
                    await state.deleteThread(thread.id);
                    if (sheetContext.mounted) setModal(() {});
                  }
                },
                itemBuilder: (_) => const [PopupMenuItem(value: 'rename', child: Text('Rename')), PopupMenuItem(value: 'export', child: Text('Export as Markdown')), PopupMenuItem(value: 'delete', child: Text('Delete'))],
              ),
            );
          })),
        ])));
      }),
    );
    search.dispose();
  }


  Future<void> _exportThread(ChatThread thread) async {
    try {
      final buffer = StringBuffer()
        ..writeln('# ${thread.title}')
        ..writeln()
        ..writeln('- Provider: ${thread.provider}')
        ..writeln('- Model: ${thread.modelId}')
        ..writeln('- Updated: ${thread.updatedAt.toIso8601String()}')
        ..writeln();
      for (final message in thread.messages) {
        buffer.writeln(message.role == MessageRole.user ? '## You' : '## Assistant');
        buffer.writeln();
        if (message.content.isNotEmpty) {
          buffer.writeln(message.content);
          buffer.writeln();
        }
        for (final attachment in message.attachments) {
          if (attachment.isImage) {
            buffer.writeln('Image attachment: ${attachment.name} (${attachment.mimeType})');
          } else if (attachment.extractedText != null) {
            buffer.writeln('### File: ${attachment.name}');
            buffer.writeln();
            buffer.writeln('```text');
            buffer.writeln(attachment.extractedText);
            buffer.writeln('```');
          }
          buffer.writeln();
        }
      }
      final directory = await getTemporaryDirectory();
      final cleanedId = thread.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
      final safeId = cleanedId.length > 8 ? cleanedId.substring(0, 8) : (cleanedId.isEmpty ? 'conversation' : cleanedId);
      final file = File('${directory.path}/trolai_chat_$safeId.md');
      await file.writeAsString(buffer.toString(), flush: true);
      await SharePlus.instance.share(ShareParams(
        title: 'Export ${thread.title}',
        files: [XFile(file.path, mimeType: 'text/markdown')],
      ));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Conversation export failed: $error')));
    }
  }

  Future<void> _compareWithAnother() async {
    final state = context.read<AppState>();
    final prompt = _input.text.trim();
    if (prompt.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Write a prompt first to compare models.')));
      return;
    }
    final options = <({ProviderConnection connection, ModelInfo model})>[];
    for (final connection in state.connections.where((item) => item.enabled && state.hasKey(item.id))) {
      final models = state.modelsForConnection(connection.id);
      for (final model in models) { options.add((connection: connection, model: model)); }
    }
    final current = state.selectedConnection;
    if (current == null || state.selectedModel.isEmpty || options.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Connect at least two model options first.')));
      return;
    }
    if (_pendingAttachments.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Model comparison currently supports text prompts only. Remove pending attachments first.')));
      return;
    }
    final otherOptions = options.where((option) => !(option.connection.id == current.id && option.model.id == state.selectedModel)).toList();
    if (otherOptions.isEmpty) return;
    final picked = await showDialog<({ProviderConnection connection, ModelInfo model})>(
      context: context,
      builder: (context) {
        var selected = otherOptions.first;
        return StatefulBuilder(builder: (context, setDialog) => AlertDialog(
          title: const Text('Compare models'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('First: ${current.name} · ${state.selectedModel}', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 12),
            const Text('Second model', style: TextStyle(fontSize: 12, color: AppTheme.muted)),
            const SizedBox(height: 6),
            DropdownButton<({ProviderConnection connection, ModelInfo model})>(
              isExpanded: true,
              value: selected,
              items: otherOptions.map((option) => DropdownMenuItem(value: option, child: Text('${option.connection.name} · ${option.model.id}', overflow: TextOverflow.ellipsis))).toList(),
              onChanged: (value) { if (value != null) setDialog(() => selected = value); },
            ),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, selected), child: const Text('Compare'))],
        ));
      },
    );
    if (picked == null || !mounted) return;
    _stopped = false;
    setState(() { _sending = true; _error = null; });
    try {
      final firstModel = state.selectedModel;
      final results = await Future.wait([
        _runComparison(state, current, firstModel, prompt),
        _runComparison(state, picked.connection, picked.model.id, prompt),
      ]);
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (context) => AlertDialog(
        title: const Text('Model comparison'),
        content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _comparisonPanel('${current.name} · $firstModel', results[0]),
          const SizedBox(height: 14),
          _comparisonPanel('${picked.connection.name} · ${picked.model.id}', results[1]),
        ]))),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
      ));
    } catch (error) {
      if (!_stopped && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Comparison failed: $error')));
    } finally {
      _stopped = false;
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<String> _runComparison(AppState state, ProviderConnection connection, String model, String prompt) async {
    final client = http.Client();
    _comparisonClients.add(client);
    int? inputTokens;
    int? outputTokens;
    try {
      final chunks = <String>[];
      await for (final part in state.api.streamChat(
        config: connection.config,
        apiKey: state.keyFor(connection.id),
        model: model,
        messages: [ChatMessage(role: MessageRole.user, content: prompt)],
        systemPrompt: state.systemPrompt,
        temperature: state.temperature,
        maxTokens: state.maxTokens,
        toolsEnabled: state.toolsEnabled,
        onUsage: (input, output) {
          if (input != null) inputTokens = (inputTokens ?? 0) + input;
          if (output != null) outputTokens = (outputTokens ?? 0) + output;
        },
        client: client,
      )) { chunks.add(part); }
      final response = chunks.join();
      await state.recordUsage(
        connectionName: connection.name,
        connectionId: connection.id,
        modelId: model,
        inputTokens: inputTokens ?? (prompt.length / 4).ceil(),
        outputTokens: outputTokens ?? (response.length / 4).ceil(),
        estimated: inputTokens == null || outputTokens == null,
      );
      return response;
    } finally { _comparisonClients.remove(client); client.close(); }
  }

  Widget _comparisonPanel(String title, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: AppTheme.accent)),
        const SizedBox(height: 6),
        SelectableText(value.isEmpty ? 'No response.' : value, style: const TextStyle(fontSize: 12, height: 1.5)),
      ]);

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent + 160, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    });
  }

  Future<void> _copyMessage(String content) async {
    await Clipboard.setData(ClipboardData(text: content));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied to clipboard')));
  }

  Future<void> _speak(String content) async {
    if (!context.read<AppState>().voiceEnabled) return;
    try { await _voice.speak(content); }
    catch (error) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Text-to-speech failed: $error'))); }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final activeThread = _thread == null ? null : state.threadById(_thread!.id);
    final messages = activeThread?.messages ?? const <ChatMessage>[];
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
        child: Row(children: [
          if (MediaQuery.of(context).size.width < 800) IconButton(tooltip: 'Menu', onPressed: () => Scaffold.of(context).openDrawer(), icon: const Icon(Icons.menu_rounded)),
          const SizedBox(width: 4),
          const Expanded(child: Text('TroLAí', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          IconButton(tooltip: 'Compare models', onPressed: _sending ? null : _compareWithAnother, icon: const Icon(Icons.compare_arrows_rounded)),
          IconButton(tooltip: 'History', onPressed: _showHistory, icon: const Icon(Icons.history_rounded)),
          IconButton(tooltip: 'New chat', onPressed: _sending ? null : _newChat, icon: const Icon(Icons.add_rounded)),
        ]),
      ),
      Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 10), child: _modelSelector(state)),
      Expanded(
        child: messages.isEmpty
            ? _welcome(state)
            : ListView.builder(controller: _scroll, padding: const EdgeInsets.fromLTRB(16, 12, 16, 20), itemCount: messages.length, itemBuilder: (_, index) => Appear(key: ValueKey(messages[index].id), createdAt: messages[index].createdAt, child: Directionality(textDirection: textDirectionOf(messages[index].content), child: _messageBubble(messages[index], messages)))),
      ),
      if (_error != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4), child: Row(children: [const Icon(Icons.error_outline, color: Color(0xFFFF8585), size: 16), const SizedBox(width: 7), Expanded(child: Text(_error!, style: const TextStyle(color: Color(0xFFFFA0A0), fontSize: 12)))])),
      _workflowBar(),
      if (_pendingAttachments.isNotEmpty) _pendingPreview(),
      PromptBar(controller: _input),
        _composer(state),
    ]);
  }

  Widget _workflowBar() => SizedBox(
        height: 45,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          scrollDirection: Axis.horizontal,
          children: [
            _workflowChip('2-Stage Research', Icons.travel_explore_rounded, _runDeepResearch, enabled: !_sending),
            _workflowChip('Live Model Switch', Icons.swap_horiz_rounded, _switchModelInChat, enabled: !_sending),
            _workflowChip('Model Profiles', Icons.tune_rounded, _showModelProfiles, enabled: !_sending),
            _workflowChip('Prompt Compiler', Icons.auto_fix_high_rounded, _runPromptCompiler, enabled: !_sending),
          ],
        ),
      );

  Widget _workflowChip(String title, IconData icon, VoidCallback action, {required bool enabled}) =>
      Padding(
        padding: const EdgeInsets.only(right: 7),
        child: ActionChip(
          visualDensity: VisualDensity.compact,
          avatar: Icon(icon, size: 15, color: AppTheme.accent),
          label: Text(title, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600)),
          backgroundColor: Theme.of(context).colorScheme.surface,
          onPressed: enabled ? action : null,
        ),
      );

  Future<String> _runWorkflowRequest({
    required AppState state,
    required ProviderConnection connection,
    required String model,
    required List<ChatMessage> messages,
    required String systemPrompt,
    double? temperature,
    int? maxTokens,
    void Function(String response)? onChunk,
  }) async {
    final client = http.Client();
    _comparisonClients.add(client);
    final output = StringBuffer();
    int? inputTokens;
    int? outputTokens;
    try {
      await for (final part in state.api.streamChat(
        config: connection.config,
        apiKey: state.keyFor(connection.id),
        model: model,
        messages: messages,
        systemPrompt: systemPrompt,
        temperature: temperature ?? state.temperature,
        maxTokens: maxTokens ?? state.maxTokens,
        toolsEnabled: false,
        onUsage: (input, output) {
          if (input != null) inputTokens = (inputTokens ?? 0) + input;
          if (output != null) outputTokens = (outputTokens ?? 0) + output;
        },
        client: client,
      )) {
        if (_stopped) break;
        output.write(part);
        onChunk?.call(output.toString());
      }
      final response = output.toString();
      if (response.trim().isEmpty && !_stopped) {
        throw ApiException('The provider returned an empty response.');
      }
      // Even a cancelled stream may have used billable input/output tokens.
      if (response.isNotEmpty) {
        final promptText = messages.map((message) {
          final attachments = message.attachments
              .map((attachment) => attachment.extractedText ?? attachment.name)
              .join(' ');
          return '${message.content} $attachments';
        }).join(' ');
        await state.recordUsage(
          connectionName: connection.name,
          connectionId: connection.id,
          modelId: model,
          inputTokens: inputTokens ?? (promptText.length / 4).ceil().clamp(1, 10000000).toInt(),
          outputTokens: outputTokens ?? (response.length / 4).ceil().clamp(1, 10000000).toInt(),
          estimated: inputTokens == null || outputTokens == null,
        );
      }
      return response;
    } finally {
      _comparisonClients.remove(client);
      client.close();
    }
  }

  Future<void> _runDeepResearch() async {
    if (_sending) return;
    final state = context.read<AppState>();
    final connection = state.selectedConnection;
    if (connection == null || !connection.enabled || !state.hasKey(connection.id) || state.selectedModel.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect a provider, save its API key and choose a model first.')),
      );
      return;
    }
    final question = _input.text.trim();
    if (question.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Write a research question in the message box first.')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('2-Stage Research'),
        content: const Text(
          'This workflow makes two AI requests using your selected provider: one to plan the investigation and one to write the report. Provider API charges may apply. It does not perform live web searches.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Start research')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final attachments = List<ChatAttachment>.from(_pendingAttachments);
    final thread = (_thread == null ? null : state.threadById(_thread!.id)) ?? state.createThread();
    _thread = thread;
    thread.connectionId = connection.id;
    thread.provider = connection.kind.name;
    thread.modelId = state.selectedModel;
    final previousMessages = thread.messages.length <= 10
        ? List<ChatMessage>.from(thread.messages)
        : thread.messages.sublist(thread.messages.length - 10);
    final userMessage = ChatMessage(role: MessageRole.user, content: question, attachments: attachments);
    state.addMessage(thread, userMessage);
    final assistant = ChatMessage(role: MessageRole.assistant, content: 'Preparing an investigation plan…');
    state.addMessage(thread, assistant);
    _input.clear();
    _pendingAttachments.clear();
    _stopped = false;
    setState(() { _sending = true; _error = null; });

    var finalReport = '';
    var partialReport = '';
    try {
      final plan = await _runWorkflowRequest(
        state: state,
        connection: connection,
        model: thread.modelId,
        messages: [...previousMessages, userMessage, ChatMessage(
          role: MessageRole.user,
          content: WorkflowPrompts.researchPlan(question),
        )],
        systemPrompt: '${state.systemPrompt}\n\nYou are the planning stage of an evidence-conscious research workflow.',
        temperature: 0.3,
        maxTokens: state.maxTokens.clamp(512, 1800).toInt(),
      );
      if (_stopped) {
        state.updateAssistantMessage(thread, assistant.id, 'Research stopped.');
        return;
      }
      state.updateAssistantMessage(thread, assistant.id, 'Investigation plan ready. Writing the report…', persist: false);
      final reportMessages = [
        ...previousMessages,
        userMessage,
        ChatMessage(
          role: MessageRole.user,
          content: WorkflowPrompts.researchReport(question: question, plan: plan),
        ),
      ];
      finalReport = await _runWorkflowRequest(
        state: state,
        connection: connection,
        model: thread.modelId,
        messages: reportMessages,
        systemPrompt: '${state.systemPrompt}\n\nYou are an evidence-conscious research analyst. Be transparent about uncertainty and do not claim live browsing.',
        temperature: 0.35,
        onChunk: (value) {
          if (mounted && !_stopped) {
            partialReport = value;
            state.updateAssistantMessage(thread, assistant.id, value, persist: false);
            _scrollToBottom();
          }
        },
      );
      state.updateAssistantMessage(thread, assistant.id, finalReport);
    } catch (error) {
      final message = error is ApiException ? error.message : _friendlyError(error);
      if (_stopped) {
        final partial = partialReport.isEmpty ? finalReport : partialReport;
        state.updateAssistantMessage(thread, assistant.id, partial.isEmpty ? 'Research stopped.' : partial);
      } else {
        if (mounted) setState(() => _error = message);
        final partial = partialReport.isEmpty ? finalReport : partialReport;
        state.updateAssistantMessage(
          thread,
          assistant.id,
          partial.isEmpty ? 'Research failed: $message' : '$partial\n\n[Research incomplete: $message]',
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToBottom();
    }
  }

  Future<void> _runPromptCompiler() async {
    if (_sending) return;
    final state = context.read<AppState>();
    final connection = state.selectedConnection;
    if (connection == null || !connection.enabled || !state.hasKey(connection.id) || state.selectedModel.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect a provider, save its API key and choose a model first.')),
      );
      return;
    }
    final roughPrompt = _input.text.trim();
    if (roughPrompt.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Write a rough prompt in the message box first.')),
      );
      return;
    }

    _stopped = false;
    setState(() { _sending = true; _error = null; });
    try {
      final compiled = await _runWorkflowRequest(
        state: state,
        connection: connection,
        model: state.selectedModel,
        messages: [ChatMessage(role: MessageRole.user, content: WorkflowPrompts.compilePrompt(roughPrompt))],
        systemPrompt: 'You are a precise prompt-design specialist. Return a polished, reusable prompt and do not invent user requirements.',
        temperature: 0.25,
        maxTokens: state.maxTokens.clamp(512, 2400).toInt(),
      );
      if (!mounted || _stopped || compiled.trim().isEmpty) return;
      final action = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Compiled prompt'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(child: SelectableText(compiled, style: const TextStyle(fontSize: 13, height: 1.5))),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
            TextButton(onPressed: () => Navigator.pop(dialogContext, 'copy'), child: const Text('Copy')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, 'use'), child: const Text('Use in composer')),
          ],
        ),
      );
      if (!mounted) return;
      if (action == 'copy') {
        await Clipboard.setData(ClipboardData(text: compiled));
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Compiled prompt copied.')));
      } else if (action == 'use') {
        setState(() {
          _input.text = compiled;
          _input.selection = TextSelection.collapsed(offset: compiled.length);
        });
      }
    } catch (error) {
      final message = error is ApiException ? error.message : _friendlyError(error);
      if (mounted && !_stopped) {
        setState(() => _error = message);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _switchModelInChat() async {
    if (_sending) return;
    final state = context.read<AppState>();
    final available = state.connections.where((item) => item.enabled && state.hasKey(item.id)).toList();
    if (available.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Add an enabled provider profile first.')));
      return;
    }
    var connectionId = available.any((item) => item.id == state.selectedConnectionId)
        ? state.selectedConnectionId!
        : available.first.id;
    var modelId = state.selectedModel;
    final picked = await showDialog<({String connectionId, String modelId})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final models = state.modelsForConnection(connectionId);
          final validModel = models.any((model) => model.id == modelId)
              ? modelId
              : (models.isEmpty ? null : models.first.id);
          return AlertDialog(
            title: const Text('Switch model in this chat'),
            content: SizedBox(
              width: 440,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('The conversation stays here. Only future replies use the new model.', style: TextStyle(color: AppTheme.muted, fontSize: 12)),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  value: connectionId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Provider profile'),
                  items: available.map((item) => DropdownMenuItem(value: item.id, child: Text(item.name, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    setDialogState(() {
                      connectionId = value;
                      final nextModels = state.modelsForConnection(value);
                      modelId = nextModels.isEmpty ? '' : nextModels.first.id;
                    });
                  },
                ),
                const SizedBox(height: 12),
                if (models.isEmpty)
                  const Text('No models are saved for this provider. Open Models and refresh its catalog first.', style: TextStyle(color: AppTheme.muted, fontSize: 12))
                else
                  DropdownButtonFormField<String>(
                    value: validModel,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Model'),
                    items: models.map((model) => DropdownMenuItem(value: model.id, child: Text(model.id, overflow: TextOverflow.ellipsis))).toList(),
                    onChanged: (value) { if (value != null) setDialogState(() => modelId = value); },
                  ),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
              FilledButton(
                onPressed: validModel == null ? null : () => Navigator.pop(dialogContext, (connectionId: connectionId, modelId: validModel!)),
                child: const Text('Switch'),
              ),
            ],
          );
        },
      ),
    );
    if (picked == null || !mounted) return;
    final connection = state.connectionById(picked.connectionId);
    if (connection == null) return;
    try {
      await state.setSelectedConnection(connection.id);
      await state.setModel(picked.modelId);
      final thread = _thread == null ? null : state.threadById(_thread!.id);
      if (thread != null) await state.updateThreadModel(thread, connection, picked.modelId);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Switched to ${connection.name} · ${picked.modelId}')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not switch model: $error')));
    }
  }

  Future<void> _saveCurrentModelProfile(AppState state) async {
    final connection = state.selectedConnection;
    if (connection == null || state.selectedModel.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a provider and model before saving a profile.')));
      return;
    }
    final controller = TextEditingController();
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Save current setup'),
          content: TextField(controller: controller, autofocus: true, maxLength: 40, decoration: const InputDecoration(labelText: 'Profile name', hintText: 'e.g. Coding · Balanced')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text), child: const Text('Save profile')),
          ],
        ),
      );
      if (name == null || !mounted) return;
      await state.saveModelProfile(
        name: name,
        connectionId: connection.id,
        modelId: state.selectedModel,
        systemPrompt: state.systemPrompt,
        temperature: state.temperature,
        maxTokens: state.maxTokens,
      );
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Model profile saved.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save model profile: $error')));
    } finally {
      controller.dispose();
    }
  }

  Future<void> _showModelProfiles() async {
    final state = context.read<AppState>();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.72,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Model Profiles', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              const Text('Save reusable combinations of provider, model and generation settings.', style: TextStyle(color: AppTheme.muted, fontSize: 12)),
              const SizedBox(height: 12),
              Expanded(
                child: Consumer<AppState>(
                  builder: (context, currentState, _) {
                    if (currentState.modelProfiles.isEmpty) {
                      return const Center(child: Text('No saved profiles yet. Save your current setup below.', textAlign: TextAlign.center, style: TextStyle(color: AppTheme.muted)));
                    }
                    return ListView.separated(
                      itemCount: currentState.modelProfiles.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, index) {
                        final profile = currentState.modelProfiles[index];
                        final provider = currentState.connectionById(profile.connectionId);
                        final providerName = provider?.name ?? 'Missing provider';
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const CircleAvatar(backgroundColor: AppTheme.elevated, child: Icon(Icons.tune_rounded, color: AppTheme.accent)),
                          title: Text(profile.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('$providerName · ${profile.modelId}\nTemp ${profile.temperature.toStringAsFixed(2)} · ${profile.maxTokens} tokens', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: AppTheme.muted)),
                          isThreeLine: true,
                          trailing: IconButton(
                            tooltip: 'Delete profile',
                            icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.muted),
                            onPressed: () => currentState.deleteModelProfile(profile.id),
                          ),
                          onTap: () async {
                            try {
                              await currentState.applyModelProfile(profile);
                              final activeThread = _thread == null ? null : currentState.threadById(_thread!.id);
                              final activeProvider = currentState.connectionById(profile.connectionId);
                              if (activeThread != null && activeProvider != null) {
                                await currentState.updateThreadModel(activeThread, activeProvider, profile.modelId);
                              }
                              if (sheetContext.mounted) Navigator.pop(sheetContext);
                              if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Applied ${profile.name}.')));
                            } catch (error) {
                              if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not apply profile: $error')));
                            }
                          },
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _saveCurrentModelProfile(state),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Save current setup as profile'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  void _newChat() {
    setState(() { _thread = null; _error = null; _pendingAttachments.clear(); });
  }

  Widget _modelSelector(AppState state) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(15), border: Border.all(color: Theme.of(context).dividerColor)),
        child: Row(children: [
          const Icon(Icons.bolt_rounded, color: AppTheme.accent, size: 17),
          const SizedBox(width: 7),
          Expanded(child: DropdownButtonHideUnderline(child: DropdownButton<String>(
            isExpanded: true,
            value: state.connections.any((profile) => profile.id == state.selectedConnectionId && profile.enabled && state.hasKey(profile.id)) ? state.selectedConnectionId : null,
            hint: const Text('Provider', style: TextStyle(fontSize: 12)),
            dropdownColor: Theme.of(context).colorScheme.surface,
            items: state.connections.where((profile) => profile.enabled && state.hasKey(profile.id)).map((profile) => DropdownMenuItem(value: profile.id, child: Text(profile.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)))).toList(),
            onChanged: _sending ? null : (value) { if (value != null) state.setSelectedConnection(value); },
          ))),
          Container(width: 1, height: 22, color: Theme.of(context).dividerColor),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: DropdownButtonHideUnderline(child: DropdownButton<String>(
            isExpanded: true,
            value: state.selectedModel.isNotEmpty && state.models.any((model) => model.id == state.selectedModel) ? state.selectedModel : null,
            hint: const Text('Choose model', style: TextStyle(fontSize: 12)),
            dropdownColor: Theme.of(context).colorScheme.surface,
            items: state.models.map((model) => DropdownMenuItem(value: model.id, child: Text(model.id, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)))).toList(),
            onChanged: _sending ? null : (value) { if (value != null) state.setModel(value); },
          ))),
        ]),
      );

  Widget _welcome(AppState state) => Center(child: SingleChildScrollView(padding: const EdgeInsets.all(28), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(color: const Color(0xFFA855F7).withValues(alpha: .45), blurRadius: 36, offset: const Offset(-8, 4)),
              BoxShadow(color: const Color(0xFFBF5AF2).withValues(alpha: .40), blurRadius: 36, offset: const Offset(8, 4)),
            ],
          ),
          child: ClipRRect(borderRadius: BorderRadius.circular(22), child: Image.asset('assets/branding/trolai-icon.png', width: 68, height: 68, fit: BoxFit.cover)),
        ),
        const SizedBox(height: 22),
        Text(DateTime.now().hour < 12 ? 'Good morning' : DateTime.now().hour < 18 ? 'Good afternoon' : 'Good evening', textAlign: TextAlign.center, style: GoogleFonts.sourceSerif4(fontSize: 26, fontWeight: FontWeight.w400)),
        const SizedBox(height: 9),
        const Text('What can I help you with?', textAlign: TextAlign.center, style: TextStyle(color: AppTheme.muted, height: 1.5)),
        const SizedBox(height: 25),
        Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
          for (final (icon, color, value) in const [
            (Icons.lightbulb_outline_rounded, Color(0xFFFFB340), 'Explain a concept'),
            (Icons.code_rounded, Color(0xFF32D74B), 'Write some code'),
            (Icons.auto_awesome_rounded, Color(0xFFBF5AF2), 'Brainstorm ideas'),
            (Icons.translate_rounded, Color(0xFF64D2FF), 'Translate a text'),
          ])
            Appear(createdAt: DateTime.now(), child: SpringTap(child: SizedBox(
              width: 146,
              child: Glass(radius: 18, child: InkWell(
                onTap: () { _input.text = value; _input.selection = TextSelection.collapsed(offset: value.length); },
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(icon, color: color, size: 20),
                    const SizedBox(height: 10),
                    Text(value, style: const TextStyle(fontSize: 12)),
                  ]),
                ),
              )),
            ))),
        ]),
        const SizedBox(height: 16),
        Text(state.hasSelectedKey ? 'Connected: ${state.selectedConnection?.name ?? ''}' : 'Add an API key in Providers to begin', style: const TextStyle(color: AppTheme.muted, fontSize: 11)),
      ])));

  Widget _messageBubble(ChatMessage message, List<ChatMessage> messages) {
    final isUser = message.role == MessageRole.user;
    final isLastAssistant = !isUser && messages.lastOrNull?.id == message.id;
    final maxWidth = MediaQuery.of(context).size.width * (isUser ? .82 : 1);
    return Align(alignment: isUser ? Alignment.centerRight : Alignment.centerLeft, child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Container(
        margin: const EdgeInsets.only(bottom: 20),
        width: isUser ? null : double.infinity,
        padding: EdgeInsets.symmetric(horizontal: isUser ? 16 : 2, vertical: isUser ? 12 : 4),
        decoration: BoxDecoration(gradient: isUser ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [const Color(0xFFA855F7).withValues(alpha: .28), const Color(0xFFBF5AF2).withValues(alpha: .22)]) : null, borderRadius: BorderRadius.circular(20)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (message.attachments.isNotEmpty) ...[
            Wrap(spacing: 7, runSpacing: 7, children: message.attachments.map((attachment) => _attachmentPreview(attachment, compact: true)).toList()),
            const SizedBox(height: 7),
          ],
          if (isUser && message.content.isNotEmpty)
            SelectableText(message.content, style: const TextStyle(fontSize: 14, height: 1.5)),
          if (!isUser)
            message.content.isEmpty && _sending ? const TypingDots() : MarkdownBody(
              data: message.content.isEmpty ? '…' : message.content,
              selectable: true,
              builders: {'pre': CodeBlockBuilder()},
              styleSheet: MarkdownStyleSheet(
                p: GoogleFonts.sourceSerif4(fontSize: 15.5, height: 1.65).copyWith(fontFamilyFallback: AppTheme.persianFallback),
                blockSpacing: 12,
                code: const TextStyle(fontFamily: 'monospace', fontSize: 12, color: AppTheme.accent),
                codeblockDecoration: const BoxDecoration(),
                codeblockPadding: EdgeInsets.zero,
                h1: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                h2: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                blockquoteDecoration: const BoxDecoration(border: Border(left: BorderSide(color: AppTheme.accent, width: 3))),
                blockquotePadding: const EdgeInsets.only(left: 12),
              ),
            ),
          if (!_sending)
            Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: 'Copy', visualDensity: VisualDensity.compact, onPressed: () => _copyMessage(message.content), icon: const Icon(Icons.copy_rounded, size: 15, color: AppTheme.muted)),
              if (isUser) IconButton(tooltip: 'Edit and resend', visualDensity: VisualDensity.compact, onPressed: () => _editMessage(message), icon: const Icon(Icons.edit_outlined, size: 15, color: AppTheme.muted)),
              if (isLastAssistant && message.content.isNotEmpty) ...[
                if (context.read<AppState>().voiceEnabled && defaultTargetPlatform != TargetPlatform.linux) IconButton(tooltip: 'Read aloud', visualDensity: VisualDensity.compact, onPressed: () => _speak(message.content), icon: const Icon(Icons.volume_up_outlined, size: 16, color: AppTheme.muted)),
                IconButton(tooltip: 'Regenerate response', visualDensity: VisualDensity.compact, onPressed: _regenerate, icon: const Icon(Icons.refresh_rounded, size: 16, color: AppTheme.muted)),
              ],
            ]),
        ]),
      ),
    ));
  }

  Widget _attachmentPreview(ChatAttachment attachment, {bool compact = false, VoidCallback? onRemove}) {
    if (attachment.isImage) {
      final bytes = base64Decode(attachment.base64Data!);
      return Stack(alignment: Alignment.topRight, children: [
        ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(bytes, width: compact ? 116 : 82, height: compact ? 94 : 68, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined))),
        if (onRemove != null) IconButton.filledTonal(onPressed: onRemove, icon: const Icon(Icons.close, size: 14), visualDensity: VisualDensity.compact),
      ]);
    }
    return InputChip(
      avatar: const Icon(Icons.description_outlined, size: 17),
      label: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 180), child: Text(attachment.name, overflow: TextOverflow.ellipsis, maxLines: 1)),
      onDeleted: onRemove,
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _pendingPreview() => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 7, 14, 0),
        child: Wrap(spacing: 8, runSpacing: 8, children: _pendingAttachments.map((attachment) => _attachmentPreview(
          attachment,
          onRemove: () => setState(() => _pendingAttachments.removeWhere((item) => item.id == attachment.id)),
        )).toList()),
      );

  DateTime? _lastPreconnect;

  /// Opens the provider connection while the person is still typing.
  void _preconnect(AppState state) {
    final connection = state.selectedConnection;
    final now = DateTime.now();
    if (connection == null || _sending) return;
    if (_lastPreconnect != null && now.difference(_lastPreconnect!).inSeconds < 60) return;
    _lastPreconnect = now;
    final uri = Uri.tryParse(connection.config.baseUrl);
    if (uri == null || !uri.hasScheme) return;
    _warm ??= IOClient(HttpClient()..idleTimeout = const Duration(seconds: 90));
    // No API key or chat text is sent; any status code is fine.
    _warm!.head(uri).then((_) {}, onError: (_) {});
  }

  Widget _composer(AppState state) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        child: Glass(radius: 24, child: Container(
          child: Column(children: [
            ValueListenableBuilder<TextEditingValue>(valueListenable: _input, builder: (context, value, _) => TextField(
              controller: _input,
              textDirection: textDirectionOf(value.text),
              onChanged: (_) => _preconnect(state),
              minLines: 1,
              maxLines: 6,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.newline,
              onSubmitted: (_) => _send(),
              decoration: const InputDecoration(hintText: 'Message TroLAí…', border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, fillColor: Colors.transparent, contentPadding: EdgeInsets.fromLTRB(20, 18, 20, 8)),
            )),
            Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), child: Row(children: [
              IconButton(tooltip: 'Attach image, document, audio or text file', onPressed: _sending || _processingAttachments ? null : _pickAttachments, icon: _processingAttachments ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.add_rounded, color: AppTheme.muted)),
              IconButton(
                tooltip: 'Add a file from GitHub',
                icon: const Icon(Icons.code_rounded, color: AppTheme.muted),
                onPressed: _sending || _processingAttachments || _pendingAttachments.length >= 10 ? null : () async {
                  final file = await showModalBottomSheet<ChatAttachment>(context: context, isScrollControlled: true, builder: (_) => const GitHubSheet());
                  if (file != null && mounted) setState(() => _pendingAttachments.add(file));
                },
              ),
              if (state.voiceEnabled && defaultTargetPlatform != TargetPlatform.windows && defaultTargetPlatform != TargetPlatform.linux) IconButton(tooltip: _listening ? 'Stop dictation' : 'Voice input', onPressed: _sending ? null : _toggleVoice, icon: Icon(_listening ? Icons.mic : Icons.mic_none_rounded, color: _listening ? const Color(0xFFE88B8B) : AppTheme.muted)),
              const Icon(Icons.lock_outline_rounded, size: 13, color: AppTheme.muted),
              const SizedBox(width: 5),
              const Expanded(child: Text('Your API key stays on this device', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppTheme.muted, fontSize: 10))),
              SpringTap(child: DecoratedBox(decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [Color(0xFFA855F7), Color(0xFFBF5AF2)])), child: IconButton.filled(onPressed: _sending ? _stop : _send, style: IconButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: Colors.white), icon: _sending ? const Icon(Icons.stop_rounded, size: 19) : const Icon(Icons.arrow_upward_rounded, size: 19)))),
            ])),
          ]),
        )),
      );
}

extension _LastOrNull<T> on List<T> { T? get lastOrNull => isEmpty ? null : last; }
