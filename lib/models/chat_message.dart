// lib/models/chat_message.dart

/// Represents a single message in the chat.
/// [text] is the content of the message.
/// [isUserMessage] is true if the message is from the user, false if from the AI.
/// [filePath] and [fileBytes] are optional for messages that include file uploads.
class ChatMessage {
  final String text;
  final bool isUserMessage; 
  final String? filePath; // Path of the uploaded file
  final List<int>? fileBytes; // Bytes of the uploaded file (for images, etc.)
  final String? relevantPages; // Text from "Relevant doc" input
  final String? slabPages;    // Text from "Slab pgs" input

  ChatMessage({
    required this.text,
    required this.isUserMessage,
    this.filePath,
    this.fileBytes,
    this.relevantPages,
    this.slabPages,
  });
}
