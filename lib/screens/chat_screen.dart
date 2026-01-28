// lib/screens/chat_screen.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:concreteplans/services/functions_service.dart';
import 'package:cloud_functions/cloud_functions.dart'; // for FirebaseFunctionsException messages
import 'package:cloud_firestore/cloud_firestore.dart'; // ← read current chat title
import 'package:concreteplans/models/chat_message.dart';
import 'package:concreteplans/providers/chat_provider.dart';
import 'package:concreteplans/providers/auth_provider.dart';
import 'package:concreteplans/widgets/chat_drawer.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:concreteplans/ui/ui_loading.dart'; // ← global loader
import 'package:flutter/services.dart'; // ← for SmartDashesType/SmartQuotesType
import 'package:concreteplans/ui/loading_overlay.dart'; // ← ArcChaseSpinner

/// The main chat interface screen with a cutting-edge design.
/// Top: page-like viewer of assistant responses (swipe left/right).
/// Bottom: console-style list of user inputs + live input line.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _integratedMessageController =
      TextEditingController();
  final FocusNode _integratedMessageFocusNode = FocusNode();

  final ScrollController _conversationScrollController = ScrollController();

  // Page-like responses
  late final PageController _responsesPager;
  int _currentRespIndex = 0;
  int _lastAssistantCount = 0;

  // ==== Palette/typography aligned with Usage/Upload ====
  static const Color _bg = Colors.black; // app background
  static const Color _card = Color(0xFF1F1F1F); // card containers
  static const Color _text = Colors.white;
  static const Color _textMuted = Colors.white70;
  static const Color _border = Colors.white;

  static const Color _accentGreen = Color(0xFF00C853);
  static const Color _accentBlue = Color(0xFF2196F3);
  static const Color _errorRed = Color(0xFFD32F2F);

  @override
  void initState() {
    super.initState();
    _responsesPager = PageController();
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
    _conversationScrollController.dispose();
    _responsesPager.dispose();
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

  void _dismissKeyboard() {
    // Stronger unfocus to defeat focus restoration across routes/tabs
    FocusScope.of(context).unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  // ----- create / rename / delete helpers with global loader -----

  Future<void> _renameCurrentChat(String chatId) async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: EdgeInsets.fromLTRB(
          16,
          MediaQuery.of(ctx).padding.top + 12, // match Profile dialog
          16,
          16,
        ),
        backgroundColor: _card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text(
          'Rename plan',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: 'Enter a new name',
              hintStyle: const TextStyle(color: Colors.white70),
              filled: true,
              fillColor: const Color(0xFF171717),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                borderRadius: BorderRadius.circular(10),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide:
                    BorderSide(color: Colors.white.withOpacity(0.35), width: 1.2),
                borderRadius: BorderRadius.circular(10),
              ),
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
        const SnackBar(content: Text('Plan renamed')),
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
      builder: (ctx) => AlertDialog(
        insetPadding: EdgeInsets.fromLTRB(
          16,
          MediaQuery.of(ctx).padding.top + 12, // match Profile dialog
          16,
          16,
        ),
        backgroundColor: _card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text(
          'Delete this plan?',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: const Text(
          'This will delete the plan and all its messages. This action cannot be undone.',
          style: TextStyle(color: Colors.white70, height: 1.35),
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
      ),
    );

    if (confirm != true) return;

    try {
      await UiLoading.wrap(() async {
        final id = chatProvider.currentChatId!;
        await FunctionsService().deleteChat(chatId: id);

        // create a fresh chat and open it
        final newId = await FunctionsService().createChat(title: 'New plan');
        await context.read<ChatProvider>().selectChat(newId);
      });

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Plan deleted. New plan started.')),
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

    // Auto-scroll when user messages change
    _scrollToBottom(_conversationScrollController);

    // Build assistant-only list for the top pager
    final List<ChatMessage> assistantOnly = chatProvider.messages
        .where((m) => !m.isUserMessage)
        .toList(growable: false);

    // If a new assistant message arrived, jump to the newest page
    if (assistantOnly.length != _lastAssistantCount) {
      _lastAssistantCount = assistantOnly.length;
      if (assistantOnly.isNotEmpty) {
        final lastIndex = assistantOnly.length - 1;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _responsesPager.jumpToPage(lastIndex);
            setState(() => _currentRespIndex = lastIndex);
          }
        });
      } else {
        _currentRespIndex = 0;
      }
    }

    // Only user messages for the bottom console list
    final userMessagesForConsole =
        chatProvider.messages.where((m) => m.isUserMessage).toList();

    // Current assistant message for feedback bar
    final ChatMessage? currentAssistant =
        (assistantOnly.isNotEmpty &&
                _currentRespIndex >= 0 &&
                _currentRespIndex < assistantOnly.length)
            ? assistantOnly[_currentRespIndex]
            : null;

    return Scaffold(
      backgroundColor: _bg,
      // 🔧 Prevent layout jumps when keyboard shows/hides
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        backgroundColor: _bg,
        elevation: 0,
        leading: Builder(
          builder: (ctx) => IconButton(
            icon: const Icon(Icons.menu_rounded, color: _text, size: 28),
            onPressed: () {
              // Hard-unfocus before opening the drawer to stop focus restoration
              FocusManager.instance.primaryFocus?.unfocus();
              FocusScope.of(ctx).unfocus();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                Scaffold.of(ctx).openDrawer();
              });
            },
          ),
        ),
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
                'PLAN',
                style: TextStyle(
                  color: _text,
                  fontWeight: FontWeight.w700,
                  fontSize: 24,
                  letterSpacing: 0.5,
                ),
              ),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Rename plan',
            icon: const Icon(Icons.edit, color: _text),
            onPressed: (chatProvider.currentChatId == null || chatProvider.isLoading)
                ? null
                : () => _renameCurrentChat(chatProvider.currentChatId!),
          ),
          IconButton(
            icon: const Icon(Icons.delete_forever_rounded, color: _textMuted),
            tooltip: 'Delete plan',
            onPressed: chatProvider.isLoading || chatProvider.currentChatId == null
                ? null
                : _confirmAndDeleteChat,
          ),
        ],
      ),

      drawer: ChatDrawer(
        uid: auth.user?.uid,
        currentChatId: chatProvider.currentChatId,
        isBusy: chatProvider.isLoading,
        onSelectChat: (id) async {
          Navigator.of(context).pop();
          await context.read<ChatProvider>().selectChat(id);
          setState(() {
            _currentRespIndex = 0;
            _lastAssistantCount = 0;
          });
        },
        onNewChat: () async {
          Navigator.of(context).pop();
          await context.read<ChatProvider>().newChat();
          setState(() {
            _currentRespIndex = 0;
            _lastAssistantCount = 0;
          });
        },
      ),

      // 🔧 Clear focus both on open and on close, plus a post-frame nudge
      onDrawerChanged: (_) {
        _dismissKeyboard();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          FocusManager.instance.primaryFocus?.unfocus();
        });
      },

      body: GestureDetector(
        behavior: HitTestBehavior.deferToChild,
        onTap: _dismissKeyboard,
        child: Column(
          children: [
            // Top: Page-like AI Output
            RepaintBoundary(
              child: Container(
                height: MediaQuery.of(context).size.height * 0.45,
                margin: const EdgeInsets.symmetric(horizontal: 0.0),
                padding: const EdgeInsets.all(16.0),
                decoration: BoxDecoration(
                  color: _card,
                  borderRadius: BorderRadius.circular(0.0),
                  border: Border.all(color: _border, width: 1),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.5),
                      spreadRadius: 3,
                      blurRadius: 15,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                // ✨ Footer keeps controls out of the flow; overlay dims without blocking reading.
                child: Column(
                  children: [
                    // Scrollable content + optional side arrows inside this area.
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: assistantOnly.isEmpty
                                ? _placeholderMarkdown(context)
                                : PageView.builder(
                                    controller: _responsesPager,
                                    physics: const PageScrollPhysics(),
                                    onPageChanged: (i) {
                                      setState(() => _currentRespIndex = i);
                                    },
                                    itemCount: assistantOnly.length,
                                    itemBuilder: (context, index) {
                                      final resp = assistantOnly[index].text;
                                      return SingleChildScrollView(
                                        keyboardDismissBehavior:
                                            ScrollViewKeyboardDismissBehavior.onDrag,
                                        child: MarkdownBody(
                                          data: resp,
                                          selectable: true,
                                          softLineBreak: true,
                                          onTapLink: chatProvider.isLoading
                                              ? null // disable links while loading
                                              : (text, href, title) {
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
                                                    color: Colors.white54, width: 3),
                                              ),
                                            ),
                                            horizontalRuleDecoration: const BoxDecoration(
                                              border: Border(
                                                top: BorderSide(
                                                    color: Colors.white24, width: 1),
                                              ),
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
                                      );
                                    },
                                  ),
                          ),

                          // Left/Right arrows over content only (ENABLED while loading)
                          if (assistantOnly.length > 1) ...[
                            Positioned(
                              left: -18,
                              top: 0,
                              bottom: 0,
                              child: Center(
                                child: IconButton(
                                  tooltip: 'Previous response',
                                  icon: const Icon(Icons.chevron_left, size: 32, color: _text),
                                  onPressed: _currentRespIndex > 0
                                      ? () => _responsesPager.previousPage(
                                            duration: const Duration(milliseconds: 250),
                                            curve: Curves.easeOut,
                                          )
                                      : null,
                                ),
                              ),
                            ),
                            Positioned(
                              right: -18,
                              top: 0,
                              bottom: 0,
                              child: Center(
                                child: IconButton(
                                  tooltip: 'Next response',
                                  icon: const Icon(Icons.chevron_right, size: 32, color: _text),
                                  onPressed: _currentRespIndex < assistantOnly.length - 1
                                      ? () => _responsesPager.nextPage(
                                            duration: const Duration(milliseconds: 250),
                                            curve: Curves.easeOut,
                                          )
                                      : null,
                                ),
                              ),
                            ),
                          ],

                          // ✨ Dim overlay that DOES NOT block gestures (users can still read/scroll)
                          Positioned.fill(
                            child: AnimatedOpacity(
                              opacity: chatProvider.isLoading ? 1.0 : 0.0,
                              duration: const Duration(milliseconds: 150),
                              child: IgnorePointer(
                                // allow reading/scrolling/swiping through
                                ignoring: true,
                                child: Container(
                                  color: Colors.black.withOpacity(0.15),
                                  alignment: Alignment.center,
                                  child: chatProvider.isLoading
                                      ? const ArcChaseSpinner(size: 40)
                                      : const SizedBox.shrink(),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Error banner (if any) just above the footer
                    if (chatProvider.error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 6),
                        child: Text(
                          'Error: ${chatProvider.error!}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: _errorRed,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),

                    // 🔻 Compact footer bar: page indicator + "Rate the output" + Good / Bad
                    _buildOutputFooter(
                      pageLabel: assistantOnly.isEmpty
                          ? '0 / 0'
                          : '${_currentRespIndex + 1} / ${assistantOnly.length}',
                      chatProvider: chatProvider,
                      currentAssistant: currentAssistant,
                    ),
                  ],
                ),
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
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: userMessagesForConsole.length + 1, // +1 for live input row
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
                              chatProvider.isLoading ? '' : !chatProvider.hasFileUploaded ? '' : '[INPUT]: ',
                              style: TextStyle(
                                color: chatProvider.isLoading ? _accentBlue : _accentGreen,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                                fontFamily: 'monospace',
                              ),
                            ),
                            Expanded(
                              child: TextField(
                                controller: _integratedMessageController,
                                focusNode: _integratedMessageFocusNode,
                                minLines: 1,
                                maxLines: 2,
                                style: const TextStyle(
                                  color: _text,
                                  fontSize: 16,
                                  fontFamily: 'monospace',
                                ),
                                decoration: InputDecoration(
                                  hintText: chatProvider.isLoading 
                                      ? '' 
                                      : !chatProvider.hasFileUploaded 
                                          ? 'Please upload a PDF file to start chatting'
                                          : 'Type your message here.....',
                                  hintStyle: TextStyle(
                                    color: _textMuted.withOpacity(0.3),
                                    fontSize: 16,
                                    fontFamily: 'monospace',
                                  ),
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                                autocorrect: false,
                                enableSuggestions: false,
                                smartDashesType: SmartDashesType.disabled,
                                smartQuotesType: SmartQuotesType.disabled,
                                keyboardType: TextInputType.multiline,
                                textInputAction: TextInputAction.send,
                                onTapOutside: (_) => _dismissKeyboard(),
                                onSubmitted: (text) => _sendChatMessage(chatProvider),
                                enabled: !chatProvider.isLoading && chatProvider.currentChatId != null && chatProvider.hasFileUploaded,
                                cursorColor: _accentGreen,
                              ),
                            ),
                            // ⛔️ No tiny spinner in the input row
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

  Widget _placeholderMarkdown(BuildContext context) {
    return SingleChildScrollView(
      child: MarkdownBody(
        data: "Responses will be displayed here...",
        selectable: true,
        softLineBreak: true,
        styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
          p: const TextStyle(fontSize: 15.5, height: 1.45, color: _text),
        ),
      ),
    );
  }

  /// Compact footer row with page indicator (left), "Rate the output" (center-right),
  /// and Good/Bad actions (far right).
  Widget _buildOutputFooter({
    required String pageLabel,
    required ChatProvider chatProvider,
    required ChatMessage? currentAssistant,
  }) {
    final bool disabled = chatProvider.isLoading || currentAssistant?.id == null;
    final String? messageId = currentAssistant?.id;
    final bool isPositive = currentAssistant?.feedback == 'positive';
    final bool isNegative = currentAssistant?.feedback == 'negative';

    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF141414),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24, width: 1),
      ),
      child: Row(
        children: [
          // Page indicator (left)
          Text(
            pageLabel,
            style: const TextStyle(
              color: _text,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
          const Spacer(),
          // Label
          Text(
            'Rate the output?',
            style: TextStyle(
              color: _textMuted.withOpacity(0.85),
              fontSize: 14,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(width: 40),
          // Good
          InkWell(
            onTap: disabled
                ? null
                : () => chatProvider.toggleMessageFeedback(messageId!, 'positive'),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                children: [
                  Icon(
                    isPositive ? Icons.thumb_up : Icons.thumb_up_outlined,
                    size: 16,
                    color: disabled
                        ? _textMuted.withOpacity(0.5)
                        : (isPositive ? _accentGreen : _text),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Good',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: disabled
                          ? _textMuted.withOpacity(0.5)
                          : (isPositive ? _accentGreen : _text),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Bad
          InkWell(
            onTap: disabled
                ? null
                : () => chatProvider.toggleMessageFeedback(messageId!, 'negative'),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                children: [
                  Icon(
                    isNegative ? Icons.thumb_down : Icons.thumb_down_outlined,
                    size: 16,
                    color: disabled
                        ? _textMuted.withOpacity(0.5)
                        : (isNegative ? _errorRed : _text),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Bad',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: disabled
                          ? _textMuted.withOpacity(0.5)
                          : (isNegative ? _errorRed : _text),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Legacy compact thumbs-only (kept but unused now).
  Widget _buildFeedbackBar({
    required ChatProvider chatProvider,
    required ChatMessage message,
  }) {
    final String? messageId = message.id;
    if (messageId == null) return const SizedBox.shrink();

    final bool isPositive = message.feedback == 'positive';
    final bool isNegative = message.feedback == 'negative';

    return Container(
      margin: const EdgeInsets.only(right: 0, bottom: 0),
      padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 0),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.25),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: isPositive ? 'Clear Positive' : 'Mark as Positive',
            iconSize: 18,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            splashRadius: 16,
            color: isPositive ? _accentGreen : _textMuted.withOpacity(0.65),
            icon: Icon(isPositive ? Icons.thumb_up : Icons.thumb_up_outlined),
            onPressed: (chatProvider.isLoading)
                ? null
                : () => chatProvider.toggleMessageFeedback(messageId, 'positive'),
          ),
          const SizedBox(width: 2),
          IconButton(
            tooltip: isNegative ? 'Clear Negative' : 'Mark as Negative',
            iconSize: 18,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            splashRadius: 16,
            color: isNegative ? _errorRed : _textMuted.withOpacity(0.65),
            icon: Icon(isNegative ? Icons.thumb_down : Icons.thumb_down_outlined),
            onPressed: (chatProvider.isLoading)
                ? null
                : () => chatProvider.toggleMessageFeedback(messageId, 'negative'),
          ),
        ],
      ),
    );
  }
}