// lib/widgets/chat_drawer.dart
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart'; // ← for FirebaseFunctionsException
import 'package:edr_app/services/chat_service.dart';
import 'package:edr_app/services/functions_service.dart'; // ← for rename/delete callables
import 'package:edr_app/ui/ui_loading.dart'; // ← global loader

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
        child: SafeArea(child: Center(child: CircularProgressIndicator())),
      );
    }

    final service = ChatService(uid!);

    return Drawer(
      backgroundColor: const Color(0xFF1F1F1F),
      child: SafeArea(
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.add_circle_outline, color: Colors.white),
              title: const Text(
                'New Chat',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
              ),
              onTap: () async {
                await UiLoading.wrap(() async {
                  await onNewChat();
                });
              },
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
                        child: Text(
                          'Error: ${snap.error}',
                          style: const TextStyle(color: Colors.redAccent),
                        ),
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
                      final title = (data['title'] as String?)?.trim().isNotEmpty == true
                          ? data['title'] as String
                          : 'Untitled';
                      final last = data['lastMessage'] as String? ?? '';
                      final selected = id == currentChatId;

                      return ListTile(
                        selected: selected,
                        selectedTileColor: const Color(0xFF2A2A2A),
                        title: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: last.isEmpty
                            ? null
                            : Text(
                                last,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white60),
                              ),
                        onTap: () => onSelectChat(id),

                        // Quick actions: Edit + Delete
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Rename',
                              icon: const Icon(Icons.edit, color: Colors.white70, size: 20),
                              onPressed: () async {
                                await _showRenameDialog(context, id, title);
                              },
                            ),
                            IconButton(
                              tooltip: 'Delete',
                              icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                              onPressed: () async {
                                await _confirmDelete(context, id, title);
                              },
                            ),
                          ],
                        ),
                        onLongPress: () async {
                          // Long press also opens rename for convenience
                          await _showRenameDialog(context, id, title);
                        },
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

  Future<void> _showRenameDialog(
      BuildContext context, String chatId, String currentTitle) async {
    final controller = TextEditingController(text: currentTitle);
    final formKey = GlobalKey<FormState>();

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1F1F1F),
          title: const Text('Rename chat', style: TextStyle(color: Colors.white)),
          content: Form(
            key: formKey,
            child: TextFormField(
              controller: controller,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                hintText: 'Enter a name',
                hintStyle: TextStyle(color: Colors.white54),
              ),
              maxLength: 60,
              validator: (v) {
                final t = (v ?? '').trim();
                if (t.isEmpty) return 'Name cannot be empty';
                return null;
              },
              onFieldSubmitted: (_) => Navigator.of(ctx).pop(true),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(ctx).pop(true);
                }
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    if (result == true) {
      final newTitle = controller.text.trim();
      if (newTitle.isNotEmpty && newTitle != currentTitle) {
        try {
          await UiLoading.wrap(() async {
            await FunctionsService().renameChat(chatId: chatId, title: newTitle);
          });
          _toast(context, 'Chat renamed');
        } on FirebaseFunctionsException catch (e) {
          _toast(context, 'Rename failed: ${e.message ?? e.code}');
        } catch (e) {
          _toast(context, 'Rename failed: $e');
        }
      }
    }
  }

  Future<void> _confirmDelete(
      BuildContext context, String chatId, String title) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1F1F1F),
          title: const Text('Delete chat', style: TextStyle(color: Colors.white)),
          content: Text(
            'Delete "$title"? This action cannot be undone.',
            style: const TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (ok == true) {
      try {
        await UiLoading.wrap(() async {
          await FunctionsService().deleteChat(chatId: chatId);

          // If we deleted the currently selected chat, auto-select the newest remaining one.
          if (currentChatId == chatId && uid != null) {
            await _selectNewestChatAfterDelete(context, uid!);
          }
        });

        _toast(context, 'Chat deleted');
      } on FirebaseFunctionsException catch (e) {
        _toast(context, 'Delete failed: ${e.message ?? e.code}');
      } catch (e) {
        _toast(context, 'Delete failed: $e');
      }
    }
  }

  /// After deleting the current chat, pick the most recently updated chat if any.
  Future<void> _selectNewestChatAfterDelete(
      BuildContext context, String uid) async {
    try {
      final qs = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('chats')
          .orderBy('updatedAt', descending: true)
          .limit(1)
          .get();

      if (qs.docs.isNotEmpty) {
        final nextId = qs.docs.first.id;
        await onSelectChat(nextId);
      } else {
        // No chats left → do nothing; UI will show empty state.
      }
    } catch (e) {
      // Non-fatal: just log to a snackbar to help debug if needed.
      _toast(context, 'Could not select next chat: $e');
    }
  }

  void _toast(BuildContext context, String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(msg)),
      );
  }
}