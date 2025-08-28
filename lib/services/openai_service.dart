// lib/services/openai_service.dart

import 'dart:convert';
// Removed: import 'dart:typed_data'; // For Uint8List (no longer needed explicitly)
// IMPORTANT: Adjust the import path to match your project name (edr_app)
import 'package:edr_app/models/chat_message.dart';
import 'package:http/http.dart' as http; // Make sure http is imported

/// Service class to interact with the OpenAI API.
class OpenAIService {
  // Replace with your actual OpenAI API Key
  final String _apiKey = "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";

  // The base URL for OpenAI's chat completions API
  final String _baseUrl = "https://api.openai.com/v1/chat/completions";

  /// Sends a list of messages to the OpenAI API and returns the AI's response.
  ///
  /// [messages] is a list of ChatMessage objects representing the conversation history.
  /// This function now supports sending image data for multimodal models.
  Future<String> getChatCompletion(List<ChatMessage> messages) async {
    final List<Map<String, dynamic>> apiMessages = [];

    for (var msg in messages) {
      if (msg.isUserMessage) {
        // Handle user messages with potential file attachments
        List<Map<String, dynamic>> contentParts = [
          {"type": "text", "text": msg.text}
        ];

        if (msg.filePath != null && msg.fileBytes != null) {
          // Determine MIME type for image or generic file
          String mimeType = 'application/octet-stream'; // Default
          if (msg.filePath!.toLowerCase().endsWith('.png')) {
            mimeType = 'image/png';
          } else if (msg.filePath!.toLowerCase().endsWith('.jpg') || msg.filePath!.toLowerCase().endsWith('.jpeg')) {
            mimeType = 'image/jpeg';
          } else if (msg.filePath!.toLowerCase().endsWith('.gif')) {
            mimeType = 'image/gif';
          } else if (msg.filePath!.toLowerCase().endsWith('.pdf')) {
            mimeType = 'application/pdf'; // OpenAI Vision API can process PDFs
          }

          // Encode file bytes to base64
          String base64File = base64Encode(msg.fileBytes!);

          contentParts.add({
            "type": "image_url", // For images, use image_url type
            "image_url": {
              "url": "data:$mimeType;base64,$base64File",
              // "detail": "high" // Optional: for higher resolution images
            },
          });

          // Add text about relevant and slab pages if provided
          if (msg.relevantPages != null && msg.relevantPages!.isNotEmpty) {
            contentParts.add({"type": "text", "text": "Relevant Pages: ${msg.relevantPages}"});
          }
          if (msg.slabPages != null && msg.slabPages!.isNotEmpty) {
            contentParts.add({"type": "text", "text": "Slab Pages: ${msg.slabPages}"});
          }
           contentParts.add({"type": "text", "text": "File uploaded: ${msg.filePath}"});

        }
        apiMessages.add({"role": "user", "content": contentParts});
      } else {
        // Handle AI messages
        apiMessages.add({"role": "assistant", "content": msg.text});
      }
    }

    try {
      final response = await http.post(
        Uri.parse(_baseUrl),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $_apiKey',
        },
        body: jsonEncode({
          "model": "gpt-4o-mini", // Using the specified gpt-4o-mini model
          "messages": apiMessages,
          "max_tokens": 500, // Increased max tokens for more detailed responses
          "temperature": 0.7, // Controls randomness (0.0-1.0)
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['choices'] != null && data['choices'].isNotEmpty) {
          return data['choices'][0]['message']['content'];
        } else {
          throw Exception('No response choices from API.');
        }
      } else {
        final errorData = jsonDecode(response.body);
        final errorMessage = errorData['error']['message'] ?? 'Unknown API error';
        throw Exception('Failed to load response: ${response.statusCode} - $errorMessage');
      }
    } catch (e) {
      print('Error in OpenAIService: $e');
      throw Exception('Failed to connect to OpenAI: $e. Please check your internet connection or API key.');
    }
  }
}
