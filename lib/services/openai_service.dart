// lib/services/openai_service.dart

import 'package:cloud_functions/cloud_functions.dart';
import 'package:edr_app/models/chat_message.dart';

/// Service class to interact with OpenAI *via* your Firebase Cloud Function.
/// - No API key in the client
/// - Model name and system prompt are hidden server-side
/// - Single-turn parity with Playground: we only send the latest user input.
class OpenAIService {
  // Use your deployed region (matches your other functions).
  final FirebaseFunctions _fx =
      FirebaseFunctions.instanceFor(region: 'us-central1');

  /// Sends a single-turn request to your callable `callOpenAI`.
  /// Preferred: structured messages array with just the latest user message.
  /// Fallback: single string userPrompt with the same content.
  Future<String> getChatCompletion(List<ChatMessage> messages) async {
    final List<Map<String, String>> payloadMessages = _buildMessages(messages);

    final HttpsCallable callable = _fx.httpsCallable('callOpenAI');

    try {
      final HttpsCallableResult result =
          await callable.call(<String, dynamic>{'messages': payloadMessages});

      final data = result.data;
      if (data is Map && data['ok'] == true) {
        return (data['text'] as String?)?.trim() ?? '';
      }
      // Unexpected shape → fall back below.
    } catch (_) {
      // Fall through to userPrompt fallback below.
    }

    // Fallback: single-string prompt (same single-turn content).
    final String userPrompt = _composePrompt(messages);
    final HttpsCallableResult fallback =
        await callable.call(<String, dynamic>{'userPrompt': userPrompt});
    final fData = fallback.data;
    if (fData is Map && fData['ok'] == true) {
      return (fData['text'] as String?)?.trim() ?? '';
    }
    return fData?.toString() ?? '';
  }

  /// Build a single-turn messages array (Playground parity):
  /// - Only the latest user message is sent.
  /// - If no user message exists, use the very last message's content.
  /// - If there are no messages, send an empty user message.
  /// - No character caps or history window.
  List<Map<String, String>> _buildMessages(List<ChatMessage> messages) {
    final ChatMessage? selected = _selectLastUserOrLast(messages);
    final content = _composeOne(selected);
    return [
      {'role': 'user', 'content': content},
    ];
  }

  /// Fallback: single-string prompt mirroring the same single-turn content.
  String _composePrompt(List<ChatMessage> messages) {
    final ChatMessage? selected = _selectLastUserOrLast(messages);
    return _composeOne(selected);
  }

  /// Find the most recent user message; if none, return the last message.
  /// Returns null only if the list is empty.
  ChatMessage? _selectLastUserOrLast(List<ChatMessage> messages) {
    if (messages.isEmpty) return null;

    // Manual reverse scan avoids nullable-orElse issues.
    for (int i = messages.length - 1; i >= 0; i--) {
      if (messages[i].isUserMessage) {
        return messages[i];
      }
    }
    // No user message found → return last message.
    return messages.last;
  }

  /// Compose the single-turn content (text + lightweight hints).
  String _composeOne(ChatMessage? msg) {
    if (msg == null) return '';

    final parts = <String>[];
    if (msg.text.isNotEmpty) parts.add(msg.text);

    // Light, text-only hints (no bytes sent from client).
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