// lib/screens/chat_screen.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:edr_app/services/functions_service.dart';
import 'package:cloud_functions/cloud_functions.dart'; // for FirebaseFunctionsException messages
import 'package:cloud_firestore/cloud_firestore.dart'; // ← ADDED: to read current chat title
import 'package:edr_app/models/chat_message.dart';
import 'package:edr_app/providers/chat_provider.dart';
import 'package:edr_app/providers/auth_provider.dart';
import 'package:edr_app/widgets/chat_drawer.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:edr_app/ui/ui_loading.dart'; // ← ADDED: global loader

/// The main chat interface screen with a cutting-edge design,
/// including a display for the latest AI output and an integrated console-style chat display.
/// Now uses a left drawer for chat list (stored in Firestore per account).
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _integratedMessageController =
      TextEditingController();
  final FocusNode _integratedMessageFocusNode = FocusNode();

  final ScrollController _latestAiOutputScrollController = ScrollController();
  final ScrollController _conversationScrollController = ScrollController();

  // ==== Palette/typography aligned with Usage/Upload ====
  static const Color _bg = Colors.black; // app background
  static const Color _card = Color(0xFF1F1F1F); // card containers
  static const Color _text = Colors.white;
  static const Color _textMuted = Colors.white70;
  static const Color _border = Colors.white;

  // Keep your accents
  static const Color _accentGreen = Color(0xFF00C853);
  static const Color _accentBlue = Color(0xFF2196F3);
  static const Color _errorRed = Color(0xFFD32F2F);

  @override
  void initState() {
    super.initState();
    // Attach the signed-in user to ChatProvider after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final auth = context.read<AuthProvider>();
      if (auth.user != null) {
        context.read<ChatProvider>().attachUser(auth.user!.uid);
      }
    });
  }

  @override
  void dispose() {
    _integratedMessageController.dispose();
    _integratedMessageFocusNode.dispose();
    _latestAiOutputScrollController.dispose();
    _conversationScrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom(ScrollController controller) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (controller.hasClients) {
        controller.animateTo(
          controller.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _sendChatMessage(ChatProvider chatProvider) {
    final messageText = _integratedMessageController.text.trim();

    if (messageText.isEmpty) {
      chatProvider.setError("Please type a message to send.");
      Future.delayed(
        const Duration(seconds: 3),
        () => chatProvider.setError(null),
      );
      return;
    }

    if (!chatProvider.isLoading) {
      chatProvider.sendMessage(messageText);
      _integratedMessageController.clear();
      _integratedMessageFocusNode.requestFocus();
    }
  }

  void _dismissKeyboard() => FocusScope.of(context).unfocus();

  // ----- create / rename / delete helpers with global loader -----

  Future<void> _renameCurrentChat(String chatId) async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Rename chat', style: TextStyle(color: Colors.white)),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              hintText: 'Enter a new name',
              hintStyle: TextStyle(color: Colors.white70),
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
          TextButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.of(ctx).pop(true);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (ok != true) return;

    final newTitle = controller.text.trim();
    if (newTitle.isEmpty) return;

    try {
      await UiLoading.wrap(() async {
        await FunctionsService().renameChat(chatId: chatId, title: newTitle);
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Chat renamed')),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Rename failed: ${e.message ?? e.code}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Rename failed: $e')),
      );
    }
  }

  Future<void> _confirmAndDeleteChat() async {
    final chatProvider = context.read<ChatProvider>();
    if (chatProvider.currentChatId == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: _card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Delete this chat?', style: TextStyle(color: Colors.white)),
        content: const Text(
          'This will delete the chat and all its messages. This action cannot be undone.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await UiLoading.wrap(() async {
        final id = chatProvider.currentChatId!;
        await FunctionsService().deleteChat(chatId: id);

        // create a fresh chat and open it
        final newId = await FunctionsService().createChat(title: 'New chat');
        await context.read<ChatProvider>().selectChat(newId);
      });

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Chat deleted. New chat started.')),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Delete failed: ${e.message ?? e.code}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Delete failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final chatProvider = context.watch<ChatProvider>();
    final auth = context.watch<AuthProvider>();

    // Auto-scroll when messages change
    _scrollToBottom(_latestAiOutputScrollController);
    _scrollToBottom(_conversationScrollController);

    // Latest AI response for the top pane
    ChatMessage? latestAiResponse;
    for (int i = chatProvider.messages.length - 1; i >= 0; i--) {
      if (!chatProvider.messages[i].isUserMessage) {
        latestAiResponse = chatProvider.messages[i];
        break;
      }
    }

    // Only user messages for the bottom console list
    final userMessagesForConsole =
        chatProvider.messages.where((m) => m.isUserMessage).toList();

    return Scaffold(
      backgroundColor: _bg,
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        backgroundColor: _bg,
        elevation: 0,
        leading: Builder(
          builder: (ctx) => IconButton(
            icon: const Icon(Icons.menu_rounded, color: _text, size: 28),
            onPressed: () {
              // Unfocus first to prevent keyboard popping when opening drawer
              FocusScope.of(ctx).unfocus();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                Scaffold.of(ctx).openDrawer();
              });
            },
          ),
        ),
        // ← live chat title (falls back to "CHAT"/"Untitled")
        title: (chatProvider.currentChatId != null && auth.user != null)
            ? StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('users')
                    .doc(auth.user!.uid)
                    .collection('chats')
                    .doc(chatProvider.currentChatId)
                    .snapshots(),
                builder: (context, snap) {
                  final raw = snap.data?.data()?['title'];
                  final title = (raw is String && raw.trim().isNotEmpty)
                      ? raw.trim()
                      : 'Untitled';
                  return Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _text,
                      fontWeight: FontWeight.w700,
                      fontSize: 24,
                      letterSpacing: 0.5,
                    ),
                  );
                },
              )
            : const Text(
                'CHAT',
                style: TextStyle(
                  color: _text,
                  fontWeight: FontWeight.w700,
                  fontSize: 24,
                  letterSpacing: 0.5,
                ),
              ),
        centerTitle: true,
        actions: [
          // Rename chat (disabled while busy or no chat)
          IconButton(
            tooltip: 'Rename chat',
            icon: const Icon(Icons.edit, color: _text),
            onPressed: (chatProvider.currentChatId == null || chatProvider.isLoading)
                ? null
                : () => _renameCurrentChat(chatProvider.currentChatId!),
          ),
          // Delete chat (already guarded by busy/null)
          IconButton(
            icon: const Icon(Icons.delete_forever_rounded, color: _textMuted),
            tooltip: 'Delete chat',
            onPressed: chatProvider.isLoading || chatProvider.currentChatId == null
                ? null
                : _confirmAndDeleteChat,
          ),
        ],
      ),

      // Left drawer
      drawer: ChatDrawer(
        uid: auth.user?.uid,
        currentChatId: chatProvider.currentChatId,
        isBusy: chatProvider.isLoading, // ← DISABLES switching/new chat while busy
        onSelectChat: (id) async {
          Navigator.of(context).pop();
          await context.read<ChatProvider>().selectChat(id);
        },
        onNewChat: () async {
          Navigator.of(context).pop();
          await context.read<ChatProvider>().newChat();
        },
      ),

      // Dismiss keyboard when drawer opens
      onDrawerChanged: (isOpen) {
        if (isOpen) _dismissKeyboard();
      },

      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _dismissKeyboard,
        onPanDown: (_) => _dismissKeyboard(),
        child: Column(
          children: [
            // Top: AI Output
            Container(
              height: MediaQuery.of(context).size.height * 0.45,
              margin: const EdgeInsets.symmetric(horizontal: 0.0),
              padding: const EdgeInsets.all(16.0),
              decoration: BoxDecoration(
                color: _card,
                borderRadius: BorderRadius.circular(0.0),
                border: Border.all(color: _border, width: 1),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.5),
                    spreadRadius: 3,
                    blurRadius: 15,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Divider(color: _card, thickness: 0.0, height: 20),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _latestAiOutputScrollController,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        transitionBuilder: (child, anim) =>
                            FadeTransition(opacity: anim, child: child),
                        child: MarkdownBody(
                          key: ValueKey(latestAiResponse?.text ?? 'initial'),
                          data: latestAiResponse?.text ?? "Responses will be displayed here...",
                          selectable: true,
                          softLineBreak: true,
                          onTapLink: (text, href, title) {
                            if (href != null) {
                              launchUrl(Uri.parse(href),
                                  mode: LaunchMode.externalApplication);
                            }
                          },
                          styleSheet:
                              MarkdownStyleSheet.fromTheme(Theme.of(context))
                                  .copyWith(
                            p: const TextStyle(
                                fontSize: 15.5, height: 1.45, color: _text),
                            h1: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: _text),
                            h2: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                                color: _text),
                            h3: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: _text),
                            em: const TextStyle(
                                fontStyle: FontStyle.italic, color: _text),
                            strong: const TextStyle(
                                fontWeight: FontWeight.w800, color: _text),
                            code: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 13,
                                color: _text),
                            codeblockPadding: const EdgeInsets.all(10),
                            codeblockDecoration: BoxDecoration(
                              color: const Color(0xFF151515),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.white24),
                            ),
                            blockquotePadding: const EdgeInsets.all(10),
                            blockquoteDecoration: const BoxDecoration(
                              color: Color(0xFF151515),
                              border: Border(
                                  left: BorderSide(
                                      color: Colors.white54, width: 3)),
                            ),
                            horizontalRuleDecoration: const BoxDecoration(
                              border: Border(
                                  top: BorderSide(
                                      color: Colors.white24, width: 1)),
                            ),
                            listBullet: const TextStyle(color: _text),
                            tableBorder:
                                TableBorder.all(color: Colors.white24),
                            tableHead: const TextStyle(
                                fontWeight: FontWeight.w700, color: _text),
                            tableBody: const TextStyle(color: _text),
                            a: const TextStyle(
                              color: _accentBlue,
                              decoration: TextDecoration.underline,
                              decorationColor: _accentBlue,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (chatProvider.error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12.0),
                      child: Text(
                        'Error: ${chatProvider.error!}',
                        style: const TextStyle(
                          color: _errorRed,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Bottom: console-style history + live input
            Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 8.0),
                padding: const EdgeInsets.all(3.0),
                child: ListView.builder(
                  controller: _conversationScrollController,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount:
                      userMessagesForConsole.length + 1, // +1 for live input row
                  itemBuilder: (context, index) {
                    if (index < userMessagesForConsole.length) {
                      final message = userMessagesForConsole[index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6.0),
                        child: RichText(
                          text: TextSpan(
                            style: const TextStyle(
                              fontSize: 16,
                              color: _text,
                              fontFamily: 'monospace',
                              height: 1.4,
                            ),
                            children: <TextSpan>[
                              TextSpan(
                                text: '[INPUT]: ',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: _accentGreen,
                                ),
                              ),
                              TextSpan(text: message.text),
                            ],
                          ),
                        ),
                      );
                    } else {
                      // Live input line
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6.0),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Text(
                              chatProvider.isLoading ? '' : '[INPUT]: ',
                              style: TextStyle(
                                color: chatProvider.isLoading
                                    ? _accentBlue
                                    : _accentGreen,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                                fontFamily: 'monospace',
                              ),
                            ),
                            Expanded(
                              child: TextField(
                                controller: _integratedMessageController,
                                focusNode: _integratedMessageFocusNode,
                                maxLines: 1,
                                minLines: 1,
                                style: const TextStyle(
                                  color: _text,
                                  fontSize: 16,
                                  fontFamily: 'monospace',
                                ),
                                decoration: InputDecoration(
                                  hintText: chatProvider.isLoading
                                      ? ''
                                      : 'Type your message here.....',
                                  hintStyle: TextStyle(
                                    color: _textMuted.withValues(alpha: 0.3),
                                    fontSize: 16,
                                    fontFamily: 'monospace',
                                  ),
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                                onTapOutside: (_) => _dismissKeyboard(),
                                onSubmitted: (text) =>
                                    _sendChatMessage(chatProvider),
                                enabled: !chatProvider.isLoading &&
                                    chatProvider.currentChatId != null,
                                cursorColor: _accentGreen,
                              ),
                            ),
                            if (chatProvider.isLoading)
                              const Padding(
                                padding: EdgeInsets.only(left: 8.0),
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      _accentBlue,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    }
                  },
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}