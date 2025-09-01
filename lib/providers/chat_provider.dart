// lib/providers/chat_provider.dart
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import 'package:edr_app/models/chat_message.dart';
import 'package:edr_app/services/openai_service.dart';
import 'package:edr_app/services/chat_service.dart';
import 'package:edr_app/services/functions_service.dart';

/// Manages chat state, streams history from Firestore,
/// and uses Cloud Functions for ALL writes (usage-enforced).
class ChatProvider extends ChangeNotifier {
  final OpenAIService _openAIService = OpenAIService();

  // UI / local state
  final List<ChatMessage> _messages = [];
  bool _isLoading = false;
  String? _error;

  // Local counters (UI-only)
  int _userMessageCount = 0;
  int _fileUploadCount = 0;

  // File picker state
  String? _uploadedFileName;
  Uint8List? _uploadedFileBytes;

  // Firestore/session state
  String? _uid;
  ChatService? _chatService;
  String? _currentChatId;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _messagesSub;

  // ===== Getters =====
  List<ChatMessage> get messages => _messages;
  bool get isLoading => _isLoading;
  String? get error => _error;

  int get userMessageCount => _userMessageCount;
  int get fileUploadCount => _fileUploadCount;

  String? get uploadedFileName => _uploadedFileName;
  Uint8List? get uploadedFileBytes => _uploadedFileBytes;

  String? get currentChatId => _currentChatId;

  // ===== Error helper =====
  void setError(String? message) {
    _error = message;
    notifyListeners();
  }

  // ===== Firestore wiring =====
  Future<void> attachUser(String uid) async {
    if (_uid == uid && _chatService != null) return;
    _uid = uid;
    _chatService = ChatService(uid);

    final firstChatId = await _ensureOrCreateFirstChat();
    await selectChat(firstChatId);
  }

  Future<String> _ensureOrCreateFirstChat() async {
    final chats = FirebaseFirestore.instance
        .collection('users')
        .doc(_uid)
        .collection('chats');

    final qs =
        await chats.orderBy('updatedAt', descending: true).limit(1).get();
    if (qs.docs.isNotEmpty) return qs.docs.first.id;

    // No chats yet → create via callable (client writes are blocked by rules)
    return await FunctionsService().createChat(title: 'New chat');
  }

  Future<void> newChat() async {
    _assertReady();
    try {
      final id = await FunctionsService().createChat(title: 'New chat');
      await selectChat(id);
    } on FirebaseFunctionsException catch (e) {
      setError(e.message ?? e.code);
    } catch (e) {
      setError(e.toString());
    }
  }

  Future<void> selectChat(String chatId) async {
    _assertReady();
    _currentChatId = chatId;

    // Cancel previous stream, clear local list
    await _messagesSub?.cancel();
    _messages.clear();
    notifyListeners();

    _messagesSub = _chatService!.messagesStream(chatId).listen((snap) {
      _messages
        ..clear()
        ..addAll(
          snap.docs.map((d) {
            final data = d.data();
            return ChatMessage(
              text: (data['text'] as String?) ?? '',
              isUserMessage: (data['isUser'] as bool?) ?? false,
            );
          }),
        );
      notifyListeners();
    }, onError: (e) {
      setError(e.toString());
    });
  }

  void _assertReady() {
    if (_uid == null || _chatService == null) {
      throw StateError(
        'ChatProvider not attached to a user. Call attachUser(uid) first.',
      );
    }
  }

  // ===== File picker APIs (kept for UploadScreen) =====

  Future<void> pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
      );

      if (result != null && result.files.single.bytes != null) {
        _uploadedFileName = result.files.single.name;
        _uploadedFileBytes = result.files.single.bytes;
        setError(null);
      } else {
        _uploadedFileName = null;
        _uploadedFileBytes = null;
      }
    } catch (e) {
      setError("Failed to pick file: ${e.toString()}");
      _uploadedFileName = null;
      _uploadedFileBytes = null;
    } finally {
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>?> pickFileForSection() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
        withData: true,
        allowMultiple: false,
      );

      if (result != null && result.files.single.bytes != null) {
        setError(null);
        return {
          'fileName': result.files.single.name,
          'fileBytes': result.files.single.bytes!,
        };
      } else {
        return null;
      }
    } catch (e) {
      setError("Failed to pick file: ${e.toString()}");
      return null;
    }
  }

  void clearUploadedFile() {
    _uploadedFileName = null;
    _uploadedFileBytes = null;
    notifyListeners();
  }

  // ===== Send message: server-enforced usage + model + persist assistant =====
  Future<void> sendMessage(
    String text, {
    String? filePath,
    Uint8List? fileBytes,
    String? relevantPages,
    String? slabPages,
    int filesCount = 0,
  }) async {
    setError(null);
    _assertReady();

    if (_currentChatId == null) {
      final id = await FunctionsService().createChat(title: 'New chat');
      await selectChat(id);
    }

    // Local-only UI counters (no longer used by Usage screen, but harmless)
    _userMessageCount++;
    if (filePath != null && fileBytes != null) _fileUploadCount++;

    _isLoading = true;
    notifyListeners();

    // ---- 1) Server-side quota & write user message (separate try/catch) ----
    try {
      final effectiveFilesCount = (filesCount > 0)
          ? filesCount
          : ((filePath != null && fileBytes != null) ? 1 : 0);

      await FunctionsService().sendMessage(
        chatId: _currentChatId!,
        text: text,
        filesCount: effectiveFilesCount,
      );
    } on FirebaseFunctionsException catch (e) {
      // Quota / auth / billing issue errors come from sendMessage()
      if (e.code == 'resource-exhausted') {
        setError('You have reached your period limit. Please upgrade your plan.');
      } else if (e.code == 'failed-precondition') {
        // Our backend uses this for billing issues (Option B)
        setError('Billing issue detected. Please update your payment method to continue.');
      } else if (e.code == 'unauthenticated') {
        setError('Please sign in again.');
      } else {
        setError('Server error: ${e.message ?? e.code}');
      }
      _isLoading = false;
      notifyListeners();
      return; // do not proceed to OpenAI call if send failed
    } catch (e) {
      setError("Failed to send your message: ${e.toString()}");
      _isLoading = false;
      notifyListeners();
      return;
    }

    // ---- 2) Get AI response & persist assistant message ----
    try {
      final aiText = await _openAIService.getChatCompletion([
        ..._messages,
        ChatMessage(text: text, isUserMessage: true),
      ]);

      if (aiText.trim().isEmpty) {
        setError('The assistant returned an empty response. Please try again.');
        _isLoading = false;
        notifyListeners();
        return;
      }

      await FunctionsService().addAssistantMessage(
        chatId: _currentChatId!,
        text: aiText,
      );
    } on FirebaseFunctionsException catch (e) {
      // Errors here are from callOpenAI/addAssistantMessage
      if (e.code == 'failed-precondition') {
        // e.g., missing OPENAI_API_KEY on the server
        setError('Service is not fully configured. Please try again later.');
      } else if (e.code == 'unauthenticated') {
        setError('Please sign in again.');
      } else {
        setError('Server error: ${e.message ?? e.code}');
      }
    } catch (e) {
      setError("Failed to get AI response: ${e.toString()}");
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Clears only local UI state (cloud history stays in Firestore).
  void clearChat() {
    _messages.clear();
    _error = null;
    _uploadedFileName = null;
    _uploadedFileBytes = null;
    _userMessageCount = 0;
    _fileUploadCount = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _messagesSub?.cancel();
    super.dispose();
  }
}