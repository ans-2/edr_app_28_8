// lib/services/functions_service.dart
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

class FunctionsService {
  FunctionsService._();
  static final FunctionsService _i = FunctionsService._();
  factory FunctionsService() => _i;

  // Always use your deployed region
  final FirebaseFunctions _fx =
      FirebaseFunctions.instanceFor(region: 'us-central1');

  /// Ensure a signed-in user and force-refresh the ID token so callables
  /// always carry valid auth (prevents UNAUTHENTICATED on first call).
  Future<void> _ensureAuthFresh() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw FirebaseFunctionsException(
        code: 'unauthenticated',
        message: 'User not signed in',
        details: null,
      );
    }
    await user.getIdToken(true);
  }

  Future<String> createChat({String title = 'New chat'}) async {
    await _ensureAuthFresh();
    final callable = _fx.httpsCallable('createChat');
    final res = await callable.call<Map<String, dynamic>>({'title': title});
    final data = res.data;
    final chatId = data['chatId'] as String?;
    if (chatId == null || chatId.isEmpty) {
      throw FirebaseFunctionsException(
        code: 'invalid-response',
        message: 'createChat: missing chatId in response',
        details: data,
      );
    }
    return chatId;
  }

  Future<Map<String, dynamic>> sendMessage({
    required String chatId,
    required String text,
    int filesCount = 0,
  }) async {
    await _ensureAuthFresh();
    final callable = _fx.httpsCallable('sendMessage');
    final res = await callable.call(<String, dynamic>{
      'chatId': chatId,
      'text': text,
      'filesCount': filesCount,
    });
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<String> addAssistantMessage({
    required String chatId,
    required String text,
  }) async {
    await _ensureAuthFresh();
    final callable = _fx.httpsCallable('addAssistantMessage');
    final res = await callable.call(<String, dynamic>{
      'chatId': chatId,
      'text': text,
    });
    final data = res.data as Map<dynamic, dynamic>;
    return (data['messageId'] as String?) ?? '';
  }

  /// 🔥 Server-side OpenAI proxy
  Future<String> callOpenAI({
    required List<Map<String, dynamic>> messages,
  }) async {
    await _ensureAuthFresh();
    final callable = _fx.httpsCallable('callOpenAI');
    final res = await callable.call(<String, dynamic>{
      'messages': messages,
    });
    final data = res.data as Map<dynamic, dynamic>;
    // ⬅️ reads 'text' (matches your cloud function)
    return (data['text'] as String?) ?? '';
  }

  /// ✏️ Rename an existing chat.
  /// Cloud Function: renameChat({ chatId, title })
  Future<void> renameChat({
    required String chatId,
    required String title,
  }) async {
    await _ensureAuthFresh();
    final callable = _fx.httpsCallable('renameChat');
    final res = await callable.call(<String, dynamic>{
      'chatId': chatId,
      'title': title,
    });
    // Optional sanity check on `{ ok: true }`
    final data = res.data;
    if (data is Map && data['ok'] != true) {
      throw FirebaseFunctionsException(
        code: 'internal',
        message: 'renameChat failed: unexpected response',
        details: data,
      );
    }
  }

  /// 🗑️ Delete a chat and all its messages.
  /// Cloud Function: deleteChat({ chatId })
  Future<void> deleteChat({
    required String chatId,
  }) async {
    await _ensureAuthFresh();
    final callable = _fx.httpsCallable('deleteChat');
    final res = await callable.call(<String, dynamic>{
      'chatId': chatId,
    });
    // Optional sanity check on `{ ok: true }`
    final data = res.data;
    if (data is Map && data['ok'] != true) {
      throw FirebaseFunctionsException(
        code: 'internal',
        message: 'deleteChat failed: unexpected response',
        details: data,
      );
    }
  }
}