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
    List<Map<String, String>> files = const [],
  }) async {
    await _ensureAuthFresh();
    final callable = _fx.httpsCallable(
      'sendMessage',
      options: HttpsCallableOptions(
        timeout: const Duration(seconds: 300),
      ),
    );
    final payload = <String, dynamic>{
      'chatId': chatId,
      'text': text,
      'filesCount': filesCount,
    };
    if (files.isNotEmpty) {
      payload['files'] = files;
    }
    final res = await callable.call(payload);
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

  /// 🔥 Server-side OpenAI proxy (UPDATED: supports chatId + files)
  ///
  /// - [messages]: same as before (we still send single-turn content upstream).
  /// - [chatId]: required so the server can remember and re-include prior file_ids.
  /// - [files]: optional list of `{ 'filename': 'x.pdf', 'base64': '...' }`.
  Future<String> callOpenAI({
    required List<Map<String, dynamic>> messages,
    required String chatId,
    List<Map<String, String>> files = const [],
  }) async {
    await _ensureAuthFresh();
    final callable = _fx.httpsCallable(
      'callOpenAI',
      options: HttpsCallableOptions(
        timeout: const Duration(seconds: 530),
      ),
    );
    final payload = <String, dynamic>{
      'messages': messages,
      'chatId': chatId,
    };
    if (files.isNotEmpty) {
      payload['files'] = files;
    }

    final res = await callable.call(payload);
    final data = res.data as Map<dynamic, dynamic>;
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

  /// 👍👎 Set or clear feedback on an assistant message.
  /// Cloud Function: setMessageFeedback({ chatId, messageId, feedback })
  /// - feedback: 'positive' | 'negative' | null (null clears = “No Feedback”)
  Future<void> setMessageFeedback({
    required String chatId,
    required String messageId,
    String? feedback,
  }) async {
    await _ensureAuthFresh();
    final callable = _fx.httpsCallable('setMessageFeedback');
    final res = await callable.call(<String, dynamic>{
      'chatId': chatId,
      'messageId': messageId,
      'feedback': feedback,
    });
    final data = res.data;
    if (data is Map && data['ok'] != true) {
      throw FirebaseFunctionsException(
        code: 'internal',
        message: 'setMessageFeedback failed: unexpected response',
        details: data,
      );
    }
  }

  /// 🧹 Delete the entire user account & data (App Store 5.1.1(v) compliance).
  /// Cloud Function: deleteAccount({ keepSubscription })
  ///
  /// [keepSubscription]  If true, we only delete app data and the Firebase
  ///                     account; we do NOT attempt to cancel an active
  ///                     store subscription (user can manage in App Store).
  ///                     Default false (we’ll still not cancel via server
  ///                     unless your backend explicitly supports it).
  Future<void> deleteAccount({bool keepSubscription = true}) async {
    await _ensureAuthFresh();
    final callable = _fx.httpsCallable(
      'deleteAccount',
      options: HttpsCallableOptions(
        timeout: const Duration(seconds: 230),
      ),
    );
    final res = await callable.call(<String, dynamic>{
      'keepSubscription': keepSubscription,
      // Feel free to add a 'confirm': true gate on the backend if desired
    });
    final data = res.data;
    if (data is Map && data['ok'] != true) {
      throw FirebaseFunctionsException(
        code: 'internal',
        message: 'deleteAccount failed: unexpected response',
        details: data,
      );
    }
  }
}
