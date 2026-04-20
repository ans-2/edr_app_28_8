// lib/providers/chat_provider.dart
import 'dart:async';
import 'dart:typed_data';
import 'dart:convert'; // base64

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import 'package:concreteplans/models/chat_message.dart';
import 'package:concreteplans/services/chat_service.dart';
import 'package:concreteplans/services/functions_service.dart';

/// Manages chat state, streams history from Firestore,
/// and uses Cloud Functions for ALL writes (usage-enforced).
class ChatProvider extends ChangeNotifier {
  // UI / local state
  final List<ChatMessage> _messages = [];
  bool _isLoading = false;
  String? _localError;
  String? _remoteError;

  // Local counters (UI-only)
  int _userMessageCount = 0;
  int _fileUploadCount = 0;

  // File picker state (single quick-pick convenience)
  // NOTE: kept for backward compatibility; UploadScreen now uses section-local state.
  String? _uploadedFileName;
  Uint8List? _uploadedFileBytes;

  // Firestore/session state
  String? _uid;
  ChatService? _chatService;
  String? _currentChatId;
  bool _hasFileUploaded = false; // Checks if current chat has a file

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _messagesSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _chatSub;

  // ===== Getters =====
  List<ChatMessage> get messages => _messages;
  // Assistant-only messages (helpful for page-like UI over responses)
  List<ChatMessage> get assistantResponses =>
      _messages.where((m) => !m.isUserMessage).toList(growable: false);

  bool get isLoading => _isLoading;
  String? get error => _localError ?? _remoteError;
  bool get hasFileUploaded => _hasFileUploaded; // Expose state

  int get userMessageCount => _userMessageCount;
  int get fileUploadCount => _fileUploadCount;

  String? get uploadedFileName => _uploadedFileName;
  Uint8List? get uploadedFileBytes => _uploadedFileBytes;

  String? get currentChatId => _currentChatId;

  // ===== Error helper =====
  void setError(String? message) {
    _localError = message;
    notifyListeners();
  }

  void _setRemoteError(String? message) {
    _remoteError =
        (message != null && message.trim().isNotEmpty) ? message : null;
  }

  void _clearErrors() {
    _localError = null;
    _remoteError = null;
  }

  bool _isBusyStatus(String? status) {
    switch ((status ?? '').trim().toLowerCase()) {
      case 'queued':
      case 'running':
        return true;
      default:
        return false;
    }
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
    return await FunctionsService().createChat(title: 'New plan');
  }

  Future<void> newChat() async {
    _assertReady();
    try {
      final id = await FunctionsService().createChat(title: 'New plan');
      await selectChat(id);
    } catch (e) {
      setError(_friendlyError(e));
    }
  }

  Future<void> selectChat(String chatId) async {
    _assertReady();
    _currentChatId = chatId;
    _clearErrors();
    _isLoading = false;

    // Check if this chat already has a file (async)
    _hasFileUploaded = await hasExistingFileInChat();

    // Cancel previous stream, clear local list
    await _chatSub?.cancel();
    await _messagesSub?.cancel();
    _messages.clear();
    notifyListeners();

    _chatSub = _chatService!.chatStream(chatId).listen((snap) {
      final data = snap.data();
      _isLoading = _isBusyStatus(data?['aiStatus'] as String?);
      _setRemoteError(data?['lastAiError'] as String?);
      notifyListeners();
    }, onError: (e) {
      setError(_friendlyError(e));
    });

    _messagesSub = _chatService!.messagesStream(chatId).listen((snap) {
      _messages
        ..clear()
        ..addAll(
          snap.docs.map((d) {
            return ChatMessage.fromFirestore(d.id, d.data());
          }),
        );
      notifyListeners();
    }, onError: (e) {
      setError(_friendlyError(e));
    });
  }

  void _assertReady() {
    if (_uid == null || _chatService == null) {
      throw StateError(
        'ChatProvider not attached to a user. Call attachUser(uid) first.',
      );
    }
  }

  // ===== Single-file-per-chat policy helpers =====

  /// Checks Firestore for any previously uploaded files in this chat.
  Future<bool> hasExistingFileInChat() async {
    if (_uid == null || _currentChatId == null) return false;
    final qs = await FirebaseFirestore.instance
        .collection('users')
        .doc(_uid)
        .collection('chats')
        .doc(_currentChatId)
        .collection('files')
        .limit(1)
        .get();
    return qs.docs.isNotEmpty;
  }

  bool get _hasLocalPickedFile =>
      _uploadedFileName != null && _uploadedFileBytes != null;

  Future<void> _showSingleFileDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F1F),
        title: const Text('One file per plan',
            style: TextStyle(color: Colors.white)),
        content: const Text(
          'This plan already has a file attached. '
          'To upload another file, please start a new plan.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await newChat();
            },
            child: const Text('Start new plan'),
          ),
        ],
      ),
    );
  }

  /// Legacy helper used in older UIs; UploadScreen no longer uses this.
  /// Left in place for compatibility.
  Future<void> pickFileWithSingleFilePolicy(BuildContext context) async {
    _assertReady();
    final existsRemotely = await hasExistingFileInChat();
    if (existsRemotely || _hasLocalPickedFile) {
      await _showSingleFileDialog(context);
      return;
    }
    await pickFile();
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
      setError(_friendlyError(e));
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
        // Allow PDFs and common image types for preview compatibility
        allowedExtensions: ['pdf'],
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
      setError(_friendlyError(e));
      return null;
    }
  }

  void clearUploadedFile() {
    _uploadedFileName = null;
    _uploadedFileBytes = null;
    notifyListeners();
  }

  // ===== Server-owned send: callable writes the turn, backend trigger writes the assistant =====
  Future<void> sendMessage(
    String text, {
    // legacy single-file path (still supported)
    String? filePath,
    Uint8List? fileBytes,
    // new multi-file path: list of { filename, base64 }
    List<Map<String, String>> files = const [],
    int filesCount = 0, // optional override for usage (else uses files.length)
    String? relevantPages, // kept for future metadata usage
    String? slabPages, // kept for future metadata usage
  }) async {
    _clearErrors();
    _assertReady();

    if (_currentChatId == null) {
      final id = await FunctionsService().createChat(title: 'New plan');
      await selectChat(id);
    }

    // Determine actual files list we’ll send to server
    final List<Map<String, String>> filesPayload = [...files];
    if (filesPayload.isEmpty && fileBytes != null && fileBytes.isNotEmpty) {
      final fname = (filePath == null || filePath.trim().isEmpty)
          ? 'upload.pdf'
          : filePath.split('/').last;
      filesPayload.add({
        'filename': fname,
        'base64': base64Encode(fileBytes),
      });
    }

    // ❗ Enforce "one file per plan" at SEND TIME (no silent trimming).
    if (filesPayload.length > 1) {
      setError(
          'Only one file per plan is allowed. Please keep a single file before sending.');
      notifyListeners();
      return;
    }

    // If the chat already has a stored file and the user tries to send another, block now.
    if (filesPayload.isNotEmpty) {
      final existsRemotely = await hasExistingFileInChat();
      if (existsRemotely) {
        setError(
            'This plan already has a file attached. Start a new plan to attach a different file.');
        notifyListeners();
        return;
      }
    }

    // Update local counter for UI (only if we are proceeding to send)
    _userMessageCount++;
    _fileUploadCount += filesPayload.length;

    _isLoading = true;
    notifyListeners();

    try {
      final effectiveFilesCount =
          (filesCount > 0) ? filesCount : filesPayload.length;

      await FunctionsService().sendMessage(
        chatId: _currentChatId!,
        text: text,
        filesCount: effectiveFilesCount,
        files: filesPayload,
      );

      if (effectiveFilesCount > 0) {
        _hasFileUploaded = true;
      }
    } catch (e) {
      setError(_friendlyError(e));
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Maps technical errors to user-friendly messages
  String _friendlyError(dynamic e) {
    if (e is FirebaseFunctionsException) {
      final message = (e.message ?? '').toLowerCase();
      switch (e.code) {
        case 'resource-exhausted':
          return 'You have reached your period limit. Please upgrade your plan.';
        case 'failed-precondition':
          if (message.contains('billing issue')) {
            return 'Billing issue detected. Please check your account.';
          }
          return e.message ?? 'This request could not be completed.';
        case 'unauthenticated':
          return 'Your session has expired. Please sign in again.';
        case 'already-exists':
          return 'This plan already has a file attached. Please start a new plan.';
        case 'not-found':
          return 'Requested resource was not found.';
        case 'aborted':
          return 'This plan is already generating a response. Please wait for it to finish.';
        case 'deadline-exceeded':
          return 'The model took too long to respond. Please try again.';
        case 'unavailable':
          return 'Service is temporarily unavailable. Please try again later.';
        default:
          // Fallback for other Cloud Function errors
          return e.message ?? 'Something went wrong. Please try again.';
      }
    } else if (e is FirebaseException) {
      // Firestore or Auth specific
      if (e.code == 'unavailable' || e.code == 'network-request-failed') {
        return 'Network error. Please check your connection.';
      }
      return e.message ?? 'A database error occurred.';
    }

    // Generic catch-all
    final s = e.toString().toLowerCase();
    if (s.contains('network') ||
        s.contains('connection') ||
        s.contains('socket')) {
      return 'Network error. Please check your internet connection.';
    }

    // Log real error to console for debugging if needed
    debugPrint('ChatProvider Error: $e');
    return 'Something went wrong. Please try again.';
  }

  /// NEW: Set or clear feedback on an assistant message.
  /// [feedback] should be 'positive', 'negative', or null to clear.
  Future<void> setMessageFeedback({
    required String messageId,
    required String? feedback,
  }) async {
    _assertReady();
    if (_currentChatId == null) return;

    final idx = _messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return;

    // Optimistic UI update
    final prev = _messages[idx];
    _messages[idx] = prev.copyWith(feedback: feedback);
    notifyListeners();

    try {
      await FunctionsService().setMessageFeedback(
        chatId: _currentChatId!,
        messageId: messageId,
        feedback: feedback, // 'positive' | 'negative' | null
      );
    } catch (e) {
      _messages[idx] = prev;
      notifyListeners();
      setError(_friendlyError(e));
    }
  }

  /// NEW: Convenience for tap-to-toggle UX.
  /// If the same value is tapped again, we clear the feedback.
  Future<void> toggleMessageFeedback(String messageId, String value) async {
    final msg = _messages.firstWhere(
      (m) => m.id == messageId,
      orElse: () => ChatMessage(text: '', isUserMessage: false),
    );
    final next = (msg.feedback == value) ? null : value; // toggle
    await setMessageFeedback(messageId: messageId, feedback: next);
  }

  /// Clears only local UI state (cloud history stays in Firestore).
  void clearChat() {
    _messages.clear();
    _clearErrors();
    _isLoading = false;
    _uploadedFileName = null;
    _uploadedFileBytes = null;
    _userMessageCount = 0;
    _fileUploadCount = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _chatSub?.cancel();
    _messagesSub?.cancel();
    super.dispose();
  }
}
