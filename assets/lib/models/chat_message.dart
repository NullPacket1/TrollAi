import 'dart:convert';
import 'package:uuid/uuid.dart';

enum MessageRole { user, assistant }

class ChatAttachment {
  ChatAttachment({
    String? id,
    required this.name,
    required this.mimeType,
    this.base64Data,
    this.extractedText,
  }) : id = id ?? const Uuid().v4();

  final String id;
  final String name;
  final String mimeType;
  final String? base64Data;
  final String? extractedText;

  bool get isImage => mimeType.startsWith('image/') && base64Data != null;
  bool get isText => extractedText != null;
  int get byteLength => base64Data == null ? 0 : base64Decode(base64Data!).length;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'mimeType': mimeType,
        'base64Data': base64Data,
        'extractedText': extractedText,
      };

  factory ChatAttachment.fromJson(Map<String, dynamic> json) {
    final mimeType = (json['mimeType'] ?? 'application/octet-stream').toString();
    final encoded = json['base64Data'] as String?;
    final extractedText = json['extractedText'] as String?;
    if (encoded != null) {
      if (encoded.length > 12 * 1024 * 1024) throw const FormatException('Image attachment exceeds the backup limit.');
      if (!const {'image/png', 'image/jpeg', 'image/webp', 'image/gif'}.contains(mimeType)) {
        throw const FormatException('Unsupported binary attachment type in backup.');
      }
      try {
        if (base64Decode(encoded).length > 8 * 1024 * 1024) {
          throw const FormatException('Image attachment exceeds 8 MB.');
        }
      } on FormatException {
        rethrow;
      } catch (_) {
        throw const FormatException('Image attachment contains invalid base64 data.');
      }
    }
    if (extractedText != null && extractedText.length > 2 * 1024 * 1024) {
      throw const FormatException('Text attachment exceeds 2 MB.');
    }
    return ChatAttachment(
      id: json['id'] as String?,
      name: (json['name'] ?? 'attachment').toString(),
      mimeType: mimeType,
      base64Data: encoded,
      extractedText: extractedText,
    );
  }
}

class ChatMessage {
  ChatMessage({
    String? id,
    required this.role,
    required this.content,
    List<ChatAttachment>? attachments,
    DateTime? createdAt,
  })  : id = id ?? const Uuid().v4(),
        attachments = attachments ?? const [],
        createdAt = createdAt ?? DateTime.now();

  final String id;
  final MessageRole role;
  final String content;
  final List<ChatAttachment> attachments;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role.name,
        'content': content,
        'attachments': attachments.map((attachment) => attachment.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] as String?,
        role: MessageRole.values.firstWhere((e) => e.name == json['role'], orElse: () => MessageRole.user),
        content: json['content'] as String? ?? '',
        attachments: (json['attachments'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((item) => ChatAttachment.fromJson(Map<String, dynamic>.from(item)))
            .toList(),
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? ''),
      );
}

class ChatThread {
  ChatThread({
    String? id,
    required this.title,
    required this.modelId,
    required this.provider,
    this.connectionId,
    List<ChatMessage>? messages,
    DateTime? updatedAt,
  })  : id = id ?? const Uuid().v4(),
        messages = messages ?? [],
        updatedAt = updatedAt ?? DateTime.now();

  final String id;
  String title;
  String modelId;
  String provider;
  String? connectionId;
  List<ChatMessage> messages;
  DateTime updatedAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'modelId': modelId,
        'provider': provider,
        'connectionId': connectionId,
        'messages': messages.map((e) => e.toJson()).toList(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory ChatThread.fromJson(Map<String, dynamic> json) => ChatThread(
        id: json['id'] as String?,
        title: json['title'] as String? ?? 'New chat',
        modelId: json['modelId'] as String? ?? '',
        provider: json['provider'] as String? ?? 'openAI',
        connectionId: json['connectionId'] as String?,
        messages: (json['messages'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
      );
}
