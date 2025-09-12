// lib/services/openai_service.dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:edr_app/models/chat_message.dart';
import 'package:edr_app/services/functions_service.dart';

/// Service class to interact with OpenAI *via* your Firebase Cloud Function.
/// - No API key in the client
/// - Model and system prompt are server-side
/// - Single-turn parity with Playground: we only send the latest user input.
/// - NEW: supports chatId and optional local files (pdf/images) which are
///        base64-encoded and sent to the callable; the server persists file_ids
///        per chat so follow-up turns keep seeing the same files.
class OpenAIService {
  /// Sends a single-turn request to your callable `callOpenAI`.
  ///
  /// [messages]  : full local list; we extract only the latest user message.
  /// [chatId]    : required so server can associate/remember file_ids.
  /// [localFiles]: optional list of attachments to upload *this turn*.
  ///              Each item should be: {'fileName': String, 'fileBytes': Uint8List}
  Future<String> getChatCompletion({
    required List<ChatMessage> messages,
    required String chatId,
    List<Map<String, dynamic>> localFiles = const [],
  }) async {
    final List<Map<String, String>> payloadMessages = _buildMessages(messages);

    // Prepare files payload for the callable (filename + base64)
    final List<Map<String, String>> files = [];
    for (final f in localFiles) {
      final String? name = f['fileName'] as String?;
      final Uint8List? bytes = f['fileBytes'] as Uint8List?;
      if (name != null && name.isNotEmpty && bytes != null && bytes.isNotEmpty) {
        files.add({
          'filename': name,
          'base64': base64Encode(bytes),
        });
      }
    }

    // Single entry point to the callable so usage/limits and file_ids are handled server-side.
    final text = await FunctionsService().callOpenAI(
      messages: payloadMessages,
      chatId: chatId,
      files: files,
    );

    return text.trim();
  }

  /// Build a single-turn messages array (Playground parity):
  /// - Only the latest user message is sent.
  /// - If no user message exists, use the very last message's content.
  /// - If there are no messages, send an empty user message.
  List<Map<String, String>> _buildMessages(List<ChatMessage> messages) {
    final ChatMessage? selected = _selectLastUserOrLast(messages);
    final content = _composeOne(selected);
    return [
      {'role': 'user', 'content': content},
    ];
  }

  /// Find the most recent user message; if none, return the last message.
  ChatMessage? _selectLastUserOrLast(List<ChatMessage> messages) {
    if (messages.isEmpty) return null;
    for (int i = messages.length - 1; i >= 0; i--) {
      if (messages[i].isUserMessage) return messages[i];
    }
    return messages.last;
  }

  /// Compose the single-turn content (text + lightweight hints).
  String _composeOne(ChatMessage? msg) {
    if (msg == null) return '';
    final parts = <String>[];
    if (msg.text.isNotEmpty) parts.add(msg.text);

    // Text-only hints; actual file bytes go via [localFiles].
    if (msg.filePath != null && msg.filePath!.isNotEmpty) {
      parts.add('(attachment: ${msg.filePath})');
    }
    if (msg.relevantPages != null && msg.relevantPages!.isNotEmpty) {
      parts.add('(relevant pages: ${msg.relevantPages})');
    }
    if (msg.slabPages != null && msg.slabPages!.isNotEmpty) {
      parts.add('(slab pages: ${msg.slabPages})');
    }
    return parts.join('\n');
  }
}