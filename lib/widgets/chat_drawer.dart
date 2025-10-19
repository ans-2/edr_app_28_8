// lib/widgets/chat_drawer.dart
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart'; // ← for FirebaseFunctionsException
import 'package:concrete_plans/services/chat_service.dart';
import 'package:concrete_plans/services/functions_service.dart'; // ← for rename/delete callables
import 'package:concrete_plans/ui/ui_loading.dart'; // ← global loader

class ChatDrawer extends StatelessWidget {
  final String? uid;
  final String? currentChatId;
  final Future<void> Function(String chatId) onSelectChat;
  final Future<void> Function() onNewChat;

  /// When true, all drawer actions are disabled & visually dimmed.
  final bool isBusy;

  const ChatDrawer({
    super.key,
    required this.uid,
    required this.currentChatId,
    required this.onSelectChat,
    required this.onNewChat,
    this.isBusy = false, // ← backward compatible default
  });

  // ---- Match ProfileScreen dialog look/feel ----
  static const Color _kCard = Color(0xFF1F1F1F);
  static const Color _kText = Colors.white;
  static const Color _kTextMuted = Colors.white70;
  static const Color _kBorder = Colors.white;
  static const double _kRadius = 12.0;

  @override
  Widget build(BuildContext context) {
    if (uid == null) {
      return const Drawer(
        child: SafeArea(child: Center(child: CircularProgressIndicator())),
      );
    }

    final service = ChatService(uid!);
    final Color _disabled = Colors.white38;

    return Drawer(
      backgroundColor: const Color(0xFF1F1F1F),
      child: SafeArea(
        child: Column(
          children: [
            // Optional slim banner while busy
            if (isBusy)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: const BoxDecoration(color: Color(0x2FFFFFFF)),
                child: const Text(
                  'Please wait...',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),

            Opacity(
              opacity: isBusy ? 0.6 : 1.0,
              child: ListTile(
                leading: Icon(
                  Icons.add_circle_outline,
                  color: isBusy ? _disabled : Colors.white,
                ),
                title: Text(
                  'New Plan', // ← renamed
                  style: TextStyle(
                    color: isBusy ? _disabled : Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onTap: isBusy
                    ? null
                    : () async {
                        await UiLoading.wrap(() async {
                          await onNewChat();
                        });
                      },
              ),
            ),

            const Divider(color: Colors.white24, height: 1),

            // The list of chats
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
                        child: Text('No plans yet',
                            style: TextStyle(color: Colors.white70)),
                      ),
                    );
                  }

                  // While busy, block interactions but keep visuals; also dim a bit.
                  return IgnorePointer(
                    ignoring: isBusy,
                    child: Opacity(
                      opacity: isBusy ? 0.85 : 1.0,
                      child: ListView.separated(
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
                            title: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isBusy ? _disabled : Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: last.isEmpty
                                ? null
                                : Text(
                                    last,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: isBusy
                                          ? _disabled
                                          : Colors.white60,
                                    ),
                                  ),
                            onTap: () => onSelectChat(id),

                            // Quick actions: Edit + Delete (disabled while busy)
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Rename',
                                  icon: Icon(
                                    Icons.edit,
                                    color:
                                        isBusy ? _disabled : Colors.white70,
                                    size: 20,
                                  ),
                                  onPressed: isBusy
                                      ? null
                                      : () async {
                                          await _showRenameDialog(
                                              context, id, title);
                                        },
                                ),
                                IconButton(
                                  tooltip: 'Delete',
                                  icon: Icon(
                                    Icons.delete_outline,
                                    color: isBusy
                                        ? _disabled
                                        : Colors.redAccent,
                                    size: 20,
                                  ),
                                  onPressed: isBusy
                                      ? null
                                      : () async {
                                          await _confirmDelete(
                                              context, id, title);
                                        },
                                ),
                              ],
                            ),
                            onLongPress: isBusy
                                ? null
                                : () async {
                                    await _showRenameDialog(
                                        context, id, title);
                                  },
                          );
                        },
                      ),
                    ),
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
          insetPadding: EdgeInsets.fromLTRB(
            16,
            MediaQuery.of(ctx).padding.top + 12, // match ProfileScreen spacing
            16,
            16,
          ),
          backgroundColor: _kCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_kRadius),
          ),
          title: const Text(
            'Rename plan',
            style: TextStyle(color: _kText, fontWeight: FontWeight.w800),
          ),
          content: Form(
            key: formKey,
            child: TextFormField(
              controller: controller,
              autofocus: true,
              style: const TextStyle(color: _kText),
              decoration: InputDecoration(
                hintText: 'Enter a name',
                hintStyle: const TextStyle(color: _kTextMuted),
                filled: true,
                fillColor: const Color(0xFF171717),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: _kBorder.withOpacity(0.18)),
                  borderRadius: BorderRadius.circular(10),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: _kBorder.withOpacity(0.35), width: 1.2),
                  borderRadius: BorderRadius.circular(10),
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                counterText: '',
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
              child: const Text('Cancel', style: TextStyle(color: Colors.white)),
            ),
            TextButton(
              onPressed: () {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(ctx).pop(true);
                }
              },
              child: const Text('Save', style: TextStyle(color: Colors.white)),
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
          if (!context.mounted) return; // ← guard
          _toast(context, 'Plan renamed');
        } on FirebaseFunctionsException catch (e) {
          if (!context.mounted) return; // ← guard
          _toast(context, 'Rename failed: ${e.message ?? e.code}');
        } catch (e) {
          if (!context.mounted) return; // ← guard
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
          insetPadding: EdgeInsets.fromLTRB(
            16,
            MediaQuery.of(ctx).padding.top + 12, // match ProfileScreen spacing
            16,
            16,
          ),
          backgroundColor: _kCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_kRadius),
          ),
          title: const Text(
            'Delete plan',
            style: TextStyle(color: _kText, fontWeight: FontWeight.w800),
          ),
          content: Text(
            'Delete "$title"? This action cannot be undone.',
            style: const TextStyle(color: _kTextMuted, height: 1.35),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel', style: TextStyle(color: Colors.white)),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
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

        if (!context.mounted) return; // ← guard
        _toast(context, 'Plan deleted');
      } on FirebaseFunctionsException catch (e) {
        if (!context.mounted) return; // ← guard
        _toast(context, 'Delete failed: ${e.message ?? e.code}');
      } catch (e) {
        if (!context.mounted) return; // ← guard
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
      if (!context.mounted) return; // ← guard
      _toast(context, 'Could not select next plan: $e');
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