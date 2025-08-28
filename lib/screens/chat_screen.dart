// lib/screens/chat_screen.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:edr_app/models/chat_message.dart';
import 'package:edr_app/providers/chat_provider.dart';
import 'package:edr_app/providers/auth_provider.dart';
import 'package:edr_app/widgets/chat_drawer.dart';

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

  // Color constants for better readability and consistency
  static const Color _primaryDark = Color(0xFF121212); // Deep background
  static const Color _cardDark =
      Color(0xFF1F1F1F); // Slightly lighter for cards/sections
  static const Color _accentGreen =
      Color(0xFF00C853); // Vibrant green for console prompts/success
  static const Color _accentBlue =
      Color(0xFF2196F3); // Blue for loading indicators/AI emphasis
  static const Color _errorRed = Color(0xFFD32F2F); // Clear red for errors
  static const Color _textColor = Colors.white;
  static const Color _textMutedColor = Colors.white70;
  static const Color _borderColor =
      Color(0xFF333333); // Subtle border for input/cards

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
          const Duration(seconds: 3), () => chatProvider.setError(null));
      return;
    }

    if (!chatProvider.isLoading) {
      chatProvider.sendMessage(messageText);
      _integratedMessageController.clear();
      _integratedMessageFocusNode.requestFocus();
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
      backgroundColor: _primaryDark,
      appBar: AppBar(
        backgroundColor: _primaryDark,
        elevation: 0,
        leading: Builder(
          builder: (ctx) => IconButton(
            icon: const Icon(Icons.menu_rounded, color: _textColor, size: 28),
            onPressed: () => Scaffold.of(ctx).openDrawer(),
          ),
        ),
        title: const Text(
          'CHAT',
          style: TextStyle(
            color: _textColor,
            fontWeight: FontWeight.w700,
            fontSize: 24,
            letterSpacing: 1.0,
          ),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_forever_rounded,
                color: _textMutedColor),
            tooltip: 'Clear Chat (local view)',
            onPressed: () {
              chatProvider
                  .clearChat(); // clears local list; cloud history remains
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                    content: Text(
                        'Chat view cleared (cloud history is preserved).')),
              );
            },
          ),
        ],
      ),

      // Left drawer (separate widget/file)
      drawer: ChatDrawer(
        uid: auth.user?.uid,
        currentChatId: chatProvider.currentChatId,
        onSelectChat: (id) async {
          Navigator.of(context).pop();
          await context.read<ChatProvider>().selectChat(id);
        },
        onNewChat: () async {
          Navigator.of(context).pop();
          await context.read<ChatProvider>().newChat();
        },
      ),

      body: Column(
        children: [
          // Top: AI Output
          Container(
            height: MediaQuery.of(context).size.height * 0.45,
            margin: const EdgeInsets.symmetric(horizontal: 0.0),
            padding: const EdgeInsets.all(16.0),
            decoration: BoxDecoration(
              color: _cardDark,
              borderRadius: BorderRadius.circular(0.0),
              border: Border.all(color: _borderColor, width: 1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.5),
                  spreadRadius: 3,
                  blurRadius: 15,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Divider(color: _cardDark, thickness: 0.0, height: 20),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _latestAiOutputScrollController,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 300),
                      transitionBuilder: (child, anim) =>
                          FadeTransition(opacity: anim, child: child),
                      child: Text(
                        latestAiResponse?.text ??
                            "Responses will be displayed here...",
                        key: ValueKey(latestAiResponse?.text ?? 'initial'),
                        style: const TextStyle(
                          color: _textColor,
                          fontSize: 17,
                          fontWeight: FontWeight.w400,
                          height: 1.5,
                          fontFamily: 'monospace',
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
                          fontWeight: FontWeight.w500),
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
                            color: _textColor,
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
                                  color: _textColor,
                                  fontSize: 16,
                                  fontFamily: 'monospace'),
                              decoration: InputDecoration(
                                hintText: chatProvider.isLoading
                                    ? ''
                                    : 'Type your message here.....',
                                hintStyle: TextStyle(
                                  color: _textMutedColor.withOpacity(0.3),
                                  fontSize: 16,
                                  fontFamily: 'monospace',
                                ),
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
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
                                      _accentBlue),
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
    );
  }
}
