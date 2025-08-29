// lib/services/openai_service.dart

import 'package:cloud_functions/cloud_functions.dart';
import 'package:edr_app/models/chat_message.dart';

/// Service class to interact with OpenAI *via* your Firebase Cloud Function.
/// - No API key in the client
/// - Model name and system prompt are hidden server-side
class OpenAIService {
  // Use your deployed region (matches your other functions).
  final FirebaseFunctions _fx =
      FirebaseFunctions.instanceFor(region: 'us-central1');

  /// Sends the conversation to your callable `callOpenAI` as a messages array
  /// and returns the assistant's response text.
  /// Falls back to sending a single `userPrompt` if needed.
  Future<String> getChatCompletion(List<ChatMessage> messages) async {
    // Preferred: structured messages array
    final List<Map<String, String>> payloadMessages = _buildMessages(messages);

    final HttpsCallable callable = _fx.httpsCallable('callOpenAI');

    try {
      final HttpsCallableResult result =
          await callable.call(<String, dynamic>{'messages': payloadMessages});

      final data = result.data;
      if (data is Map && data['ok'] == true) {
        return (data['text'] as String?)?.trim() ?? '';
      }
      // Unexpected shape → fall back
    } catch (_) {
      // Fall through to userPrompt fallback below.
    }

    // Fallback: compact userPrompt string (kept from previous version)
    final String userPrompt = _composePrompt(messages);
    final HttpsCallableResult fallback =
        await callable.call(<String, dynamic>{'userPrompt': userPrompt});
    final fData = fallback.data;
    if (fData is Map && fData['ok'] == true) {
      return (fData['text'] as String?)?.trim() ?? '';
    }
    return fData?.toString() ?? '';
  }

  /// Build a messages array from recent chat messages.
  /// We keep the content compact and include lightweight hints for attachments.
  List<Map<String, String>> _buildMessages(List<ChatMessage> messages) {
    const int maxMessages = 20;
    final recent =
        messages.length <= maxMessages ? messages : messages.sublist(messages.length - maxMessages);

    return recent.map((m) {
      final role = m.isUserMessage ? 'user' : 'assistant';

      final parts = <String>[];
      if (m.text.isNotEmpty) parts.add(m.text);

      // Light, text-only hints (no bytes sent from client).
      if (m.filePath != null && m.filePath!.isNotEmpty) {
        parts.add('(attachment: ${m.filePath})');
      }
      if (m.relevantPages != null && m.relevantPages!.isNotEmpty) {
        parts.add('(relevant pages: ${m.relevantPages})');
      }
      if (m.slabPages != null && m.slabPages!.isNotEmpty) {
        parts.add('(slab pages: ${m.slabPages})');
      }

      // Keep each message content reasonably small
      final content = _cap(parts.join('\n'), 4000);
      return {'role': role, 'content': content};
    }).toList();
  }

  /// Previous compact single-string prompt (kept as a safe fallback).
  String _composePrompt(List<ChatMessage> messages) {
    const int maxMessages = 20;
    final recent =
        messages.length <= maxMessages ? messages : messages.sublist(messages.length - maxMessages);

    final buffer = StringBuffer();
    buffer.writeln(
        'Conversation context follows. Lines prefixed with "User:" or "Assistant:".');

    for (final m in recent) {
      final role = m.isUserMessage ? 'User' : 'Assistant';
      buffer.writeln('$role: ${m.text}');
      if (m.filePath != null && m.filePath!.isNotEmpty) {
        buffer.writeln('$role (attachment): ${m.filePath}');
      }
      if (m.relevantPages != null && m.relevantPages!.isNotEmpty) {
        buffer.writeln('$role (relevant pages): ${m.relevantPages}');
      }
      if (m.slabPages != null && m.slabPages!.isNotEmpty) {
        buffer.writeln('$role (slab pages): ${m.slabPages}');
      }
    }

    return _cap(buffer.toString(), 8000);
  }

  String _cap(String s, int max) {
    if (s.length <= max) return s;
    // keep the tail (usually most relevant)
    return s.substring(s.length - max);
  }
}