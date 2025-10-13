// lib/models/chat_message.dart

/// Represents a single message in the chat.
/// [text] is the content of the message.
/// [isUserMessage] is true if the message is from the user, false if from the AI.
/// [filePath] and [fileBytes] are optional for messages that include file uploads.
/// [id] is the Firestore document id for this message (if known).
/// [feedback] is the user's reaction to an assistant message: 'positive' | 'negative' | null.
class ChatMessage {
  final String text;
  final bool isUserMessage;
  final String? filePath; // Path of the uploaded file
  final List<int>? fileBytes; // Bytes of the uploaded file (for images, etc.)
  final String? relevantPages; // Text from "Relevant doc" input
  final String? slabPages; // Text from "Slab pgs" input

  // Firestore id of this message (optional so we don't break callers)
  final String? id;

  // 'positive' | 'negative' | null
  final String? feedback;

  ChatMessage({
    required this.text,
    required this.isUserMessage,
    this.filePath,
    this.fileBytes,
    this.relevantPages,
    this.slabPages,
    this.id,
    this.feedback,
  });

  /// Create a model from Firestore data.
  /// Note: Firestore stores the author flag as `isUser`.
  /// Also normalizes legacy feedback values ('up'/'down') to 'positive'/'negative'.
  factory ChatMessage.fromFirestore(String id, Map<String, dynamic> data) {
    final rawFb = (data['feedback'] as String?)?.trim().toLowerCase();
    final normalizedFb = switch (rawFb) {
      'up' => 'positive',
      'down' => 'negative',
      'positive' => 'positive',
      'negative' => 'negative',
      _ => null,
    };

    return ChatMessage(
      text: (data['text'] as String?) ?? '',
      isUserMessage: (data['isUser'] as bool?) ?? false,
      filePath: data['filePath'] as String?,
      fileBytes: (data['fileBytes'] as List?)?.cast<int>(),
      relevantPages: data['relevantPages'] as String?,
      slabPages: data['slabPages'] as String?,
      id: id,
      feedback: normalizedFb,
    );
  }

  /// Optional helper if you need to write/merge data locally.
  Map<String, dynamic> toMap() {
    return {
      'text': text,
      'isUser': isUserMessage, // keep aligned with Firestore schema
      if (filePath != null) 'filePath': filePath,
      if (fileBytes != null) 'fileBytes': fileBytes,
      if (relevantPages != null) 'relevantPages': relevantPages,
      if (slabPages != null) 'slabPages': slabPages,
      if (feedback != null) 'feedback': feedback,
    };
  }

  ChatMessage copyWith({
    String? text,
    bool? isUserMessage,
    String? filePath,
    List<int>? fileBytes,
    String? relevantPages,
    String? slabPages,
    String? id,
    String? feedback,
  }) {
    return ChatMessage(
      text: text ?? this.text,
      isUserMessage: isUserMessage ?? this.isUserMessage,
      filePath: filePath ?? this.filePath,
      fileBytes: fileBytes ?? this.fileBytes,
      relevantPages: relevantPages ?? this.relevantPages,
      slabPages: slabPages ?? this.slabPages,
      id: id ?? this.id,
      feedback: feedback ?? this.feedback,
    );
  }
}