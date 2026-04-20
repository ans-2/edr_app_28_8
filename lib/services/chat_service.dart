// lib/services/chat_service.dart
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

class ChatService {
  ChatService(this.uid);
  final String uid;

  final _db = FirebaseFirestore.instance;
  // Use same region as your deployed functions
  final FirebaseFunctions _functions =
      FirebaseFunctions.instanceFor(region: 'us-central1');

  CollectionReference<Map<String, dynamic>> get _chats =>
      _db.collection('users').doc(uid).collection('chats');

  // ----- Streams -----
  Stream<QuerySnapshot<Map<String, dynamic>>> chatsStream() {
    return _chats.orderBy('updatedAt', descending: true).snapshots();
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> chatStream(String chatId) {
    return _chats.doc(chatId).snapshots();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> messagesStream(String chatId) {
    return _chats
        .doc(chatId)
        .collection('messages')
        .orderBy('createdAt')
        .snapshots();
  }

  // ----- Callables -----
  Future<String> createChat({String title = 'New chat'}) async {
    final callable = _functions.httpsCallable('createChat');
    final result = await callable.call(<String, dynamic>{'title': title});
    final data = result.data as Map<dynamic, dynamic>;
    return data['chatId'] as String;
  }

  Future<void> sendUserMessageCallable({
    required String chatId,
    required String text,
    int filesCount = 0,
  }) async {
    final callable = _functions.httpsCallable('sendMessage');
    await callable.call(<String, dynamic>{
      'chatId': chatId,
      'text': text,
      'filesCount': filesCount,
    });
  }

  Future<void> addAssistantMessageCallable({
    required String chatId,
    required String text,
  }) async {
    final callable = _functions.httpsCallable('addAssistantMessage');
    await callable.call(<String, dynamic>{
      'chatId': chatId,
      'text': text,
    });
  }
}
