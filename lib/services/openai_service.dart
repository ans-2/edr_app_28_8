// lib/services/openai_service.dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:concrete_plans/models/chat_message.dart';
import 'package:concrete_plans/services/functions_service.dart';

/// Service class to interact with OpenAI *via* your Firebase Cloud Function.
/// - No API key in the client
/// - Model and system prompt are server-side
/// - NOW: multi-turn context (last K turns) instead of single-shot
/// - Supports chatId and optional local files (pdf/images) which are
///   base64-encoded and sent to the callable; the server persists file_ids
///   per chat so follow-up turns keep seeing the same files.
class OpenAIService {
  /// How many recent turns to keep in context (user+assistant pairs).
  /// K=6 → up to ~12 messages, oldest → newest.
  static const int _kMaxTurns = 6;

  /// Sends a request to your callable `callOpenAI`.
  ///
  /// [messages]  : full local message list; we extract the last K turns.
  /// [chatId]    : required so server can associate/remember file_ids.
  /// [localFiles]: optional list of attachments to upload *this turn*.
  ///               Each item: {'fileName': String, 'fileBytes': Uint8List}
  Future<String> getChatCompletion({
    required List<ChatMessage> messages,
    required String chatId,
    List<Map<String, dynamic>> localFiles = const [],
  }) async {
    final List<Map<String, String>> payloadMessages = _buildMessages(messages);

    // Prepare files payload for the callable (filename + base64) — only for *new* uploads this turn.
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
    messages: payloadMessages.map((m) => Map<String, dynamic>.from(m)).toList(),
    chatId: chatId,
    files: files,
  );

    return text.trim();
  }

  /// Build a multi-turn messages array:
  /// - Keep the last K *turns* (user+assistant pairs), preserving roles & order.
  /// - If the thread starts/ends with one side only, we still include it.
  /// - We attach lightweight textual hints (file path, relevant/slab pages) in-line.
  List<Map<String, String>> _buildMessages(List<ChatMessage> all) {
    if (all.isEmpty) {
      // Fallback: empty user message to satisfy the callable input contract
      return [
        {'role': 'user', 'content': ''},
      ];
    }

    // We only need role + content in chronological order.
    final mapped = <Map<String, String>>[];
    for (final m in all) {
      final role = m.isUserMessage ? 'user' : 'assistant';
      final content = _composeOne(m);
      if (content.trim().isEmpty) continue;
      mapped.add({'role': role, 'content': content});
    }
    if (mapped.isEmpty) {
      return [
        {'role': 'user', 'content': ''},
      ];
    }

    // Trim to the last K *turns* (count user messages).
    var selected = <Map<String, String>>[];
    int turns = 0;

    for (int i = mapped.length - 1; i >= 0 && turns < _kMaxTurns; i--) {
      selected.add(mapped[i]);
      if (mapped[i]['role'] == 'user') {
        turns++;
      }
    }

    selected = selected.reversed.toList(); // ok now that it's 'var'
    return selected;
  }

  /// Compose content for a single message (text + lightweight hints).
  String _composeOne(ChatMessage msg) {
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