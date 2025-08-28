// lib/widgets/chat_drawer.dart
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:edr_app/services/chat_service.dart';

class ChatDrawer extends StatelessWidget {
  final String? uid;
  final String? currentChatId;
  final Future<void> Function(String chatId) onSelectChat;
  final Future<void> Function() onNewChat;

  const ChatDrawer({
    super.key,
    required this.uid,
    required this.currentChatId,
    required this.onSelectChat,
    required this.onNewChat,
  });

  @override
  Widget build(BuildContext context) {
    if (uid == null) {
      return const Drawer(
          child: SafeArea(child: Center(child: CircularProgressIndicator())));
    }

    final service = ChatService(uid!);

    return Drawer(
      backgroundColor: const Color(0xFF1F1F1F),
      child: SafeArea(
        child: Column(
          children: [
            ListTile(
              leading:
                  const Icon(Icons.add_circle_outline, color: Colors.white),
              title: const Text('New Chat',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w700)),
              onTap: onNewChat,
            ),
            const Divider(color: Colors.white24, height: 1),
            Expanded(
              child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: service.chatsStream(),
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snap.hasError) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text('Error: ${snap.error}',
                            style: const TextStyle(color: Colors.redAccent)),
                      ),
                    );
                  }
                  final docs = snap.data?.docs ?? [];
                  if (docs.isEmpty) {
                    return const Center(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('No chats yet',
                            style: TextStyle(color: Colors.white70)),
                      ),
                    );
                  }
                  return ListView.separated(
                    itemCount: docs.length,
                    separatorBuilder: (_, __) =>
                        const Divider(color: Colors.white12, height: 1),
                    itemBuilder: (context, i) {
                      final doc = docs[i];
                      final data = doc.data();
                      final id = doc.id;
                      final title =
                          (data['title'] as String?)?.trim().isNotEmpty == true
                              ? data['title'] as String
                              : 'Untitled';
                      final last = data['lastMessage'] as String? ?? '';
                      final selected = id == currentChatId;

                      return ListTile(
                        selected: selected,
                        selectedTileColor: const Color(0xFF2A2A2A),
                        title: Text(title,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600)),
                        subtitle: last.isEmpty
                            ? null
                            : Text(
                                last,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white60),
                              ),
                        onTap: () => onSelectChat(id),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
