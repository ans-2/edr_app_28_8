// lib/screens/upload_screen.dart
import 'package:concreteplans/ui/ui_loading.dart'; // ← global loading overlay (if you use it elsewhere)
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:concreteplans/providers/chat_provider.dart';
import 'package:concreteplans/providers/auth_provider.dart';
import 'package:concreteplans/widgets/chat_drawer.dart';
import 'dart:typed_data'; // Required for Uint8List
import 'dart:convert'; // Required for base64Encode
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart'; // Import PDF viewer
import 'dart:async';

/// A class to hold the state for each document upload section.
class _DocumentSection {
  final TextEditingController relevantDocController;
  final TextEditingController slabPgsController;
  final TextEditingController additionalCommentsController;

  String? uploadedFileName;
  Uint8List? uploadedFileBytes; // Store the file bytes directly in the section

  _DocumentSection({
    required this.relevantDocController,
    required this.slabPgsController,
    required this.additionalCommentsController,
  });

  void dispose() {
    relevantDocController.dispose();
    slabPgsController.dispose();
    additionalCommentsController.dispose();
  }
}

/* ──────────────────────────────────────────────────────────────
   Per-chat draft cache (in-memory, session-only)
   ────────────────────────────────────────────────────────────── */
class _UploadDraft {
  final List<_SectionDraft> sections;
  final String initialMessage;
  const _UploadDraft({required this.sections, this.initialMessage = ''});
}

class _SectionDraft {
  final String relevant;
  final String slab;
  final String comments;
  final String? fileName;
  final Uint8List? fileBytes;

  const _SectionDraft({
    this.relevant = '',
    this.slab = '',
    this.comments = '',
    this.fileName,
    this.fileBytes,
  });
}

/// A dedicated screen for uploading files and providing initial context.
class UploadScreen extends StatefulWidget {
  const UploadScreen({super.key, this.onSentNavigateToChat});

  /// When user presses Send, call this to switch to Chat tab.
  final VoidCallback? onSentNavigateToChat;

  @override
  State<UploadScreen> createState() => _UploadScreenState();
}

class _UploadScreenState extends State<UploadScreen>
    with TickerProviderStateMixin {
  final List<_DocumentSection> _documentSections = [];

  // Use dedicated PdfViewerControllers for max 2 documents
  final PdfViewerController _pdfViewerController0 = PdfViewerController();
  final PdfViewerController _pdfViewerController1 = PdfViewerController();

  late TabController _tabController;
  // NEW: PageController for the responsive document input section
  late PageController _pageController;

  final TextEditingController _integratedMessageController =
      TextEditingController();
  final FocusNode _integratedMessageFocusNode = FocusNode();

  // === Style aligned with UsageScreen ===
  static const Color _bg = Colors.black;
  static const Color _card = Color(0xFF1F1F1F);
  static const Color _text = Colors.white;
  static const Color _textMuted = Colors.white70;
  static const Color _border = Colors.white;
  static const Color _errorRed = Color(0xFFD32F2F);

  // Preview height caps (prevents overflow on phones)
  static const double _maxPreviewHeightMobile = 455.0;
  static const double _maxPreviewHeightTablet = 540.0;

  // ── per-chat drafts
  String? _activeChatId;
  final Map<String, _UploadDraft> _drafts = {};

  // Debounce for lightweight draft saves when typing/pasting
  Timer? _draftDebounce;
  void _onFieldChangedDebounced() {
    _draftDebounce?.cancel();
    _draftDebounce = Timer(const Duration(milliseconds: 250), _saveCurrentDraft);
  }

  // ========= Minimal validation UI (like Calculator) =========
  final Map<TextEditingController, String?> _errors = {};
  void _setError(TextEditingController c, String? msg) {
    if (_errors[c] != msg) setState(() => _errors[c] = msg);
  }

  void _markRequiredIfEmpty(TextEditingController c) {
    if (c.text.trim().isEmpty) {
      _setError(c, 'Required');
    } else {
      _setError(c, null);
    }
  }

  void _clearErrorsForSection(_DocumentSection s) {
    _setError(s.relevantDocController, null);
    _setError(s.slabPgsController, null);
    _setError(s.additionalCommentsController, null);
  }

  void _showFixSnack() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Please fill all the parameters')),
      );
  }

  @override
  void initState() {
    super.initState();
    // Initialize with one section
    _addDocumentSection(isInitial: true);

    // Initialize PageController
    _pageController = PageController();

    // Initialize TabController
    _tabController = TabController(length: 1, vsync: this);
    _syncControllers(); // Link controllers

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final auth = context.read<AuthProvider>();
      if (auth.user != null) {
        context.read<ChatProvider>().attachUser(auth.user!.uid);
      }
    });
  }

  // Syncs TabController and PageController
  void _syncControllers() {
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) {
        _pageController.animateToPage(
          _tabController.index,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
    _pageController.addListener(() {
      final page = _pageController.page;
      if (page != null && page.round() != _tabController.index) {
        _tabController.index = page.round();
      }
    });
  }

  @override
  void dispose() {
    _draftDebounce?.cancel();
    _tabController.dispose();
    _pageController.dispose();

    for (var section in _documentSections) {
      section.dispose();
    }
    _pdfViewerController0.dispose();
    _pdfViewerController1.dispose();

    _integratedMessageController.dispose();
    _integratedMessageFocusNode.dispose();

    super.dispose();
  }

  // ⬇️ Stronger unfocus to defeat framework focus restoration
  void _dismissKeyboard() {
    FocusScope.of(context).unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  PdfViewerController? _getPdfViewerControllerForIndex(int index) {
    if (index == 0) return _pdfViewerController0;
    if (index == 1) return _pdfViewerController1;
    return null;
  }

  // draft helpers
  void _saveCurrentDraft() {
    if (_activeChatId == null) return;
    final sections = _documentSections
        .map((s) => _SectionDraft(
              relevant: s.relevantDocController.text,
              slab: s.slabPgsController.text,
              comments: s.additionalCommentsController.text,
              fileName: s.uploadedFileName,
              fileBytes: s.uploadedFileBytes,
            ))
        .toList();
    _drafts[_activeChatId!] = _UploadDraft(
      sections: sections,
      initialMessage: _integratedMessageController.text,
    );
  }

  void _loadDraftForChat(String chatId) {
    final d = _drafts[chatId];
    // reset to either stored draft or one empty section
    for (var s in _documentSections) s.dispose();
    _documentSections.clear();

    if (d == null || d.sections.isEmpty) {
      _addDocumentSection(isInitial: true);
      _integratedMessageController.text = '';
    } else {
      for (final sd in d.sections) {
        final sec = _DocumentSection(
          relevantDocController: TextEditingController(text: sd.relevant),
          slabPgsController: TextEditingController(text: sd.slab),
          additionalCommentsController: TextEditingController(text: sd.comments),
        );
        sec.uploadedFileName = sd.fileName;
        sec.uploadedFileBytes = sd.fileBytes;
        _documentSections.add(sec);
      }
      _integratedMessageController.text = d.initialMessage;
    }
    _reinitializeTabController();
    setState(() {});
  }

  void _maybeSwapDraftForCurrentChat(String? newId) {
    if (newId == null || newId == _activeChatId) return;
    _saveCurrentDraft();
    _loadDraftForChat(newId);
    _activeChatId = newId;
  }

  void _addDocumentSection({bool isInitial = false}) {
    // RESTRICTION: Only 1 section allowed
    if (_documentSections.isNotEmpty && !isInitial) return;

    if (_documentSections.length < 1) { // Forced to 1
      setState(() {
        final newSection = _DocumentSection(
          relevantDocController: TextEditingController(),
          slabPgsController: TextEditingController(),
          additionalCommentsController: TextEditingController(),
        );
        _documentSections.add(newSection);

        if (!isInitial) {
          _reinitializeTabController();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _pageController.animateToPage(
              _documentSections.length - 1,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          });
        }
      });
      _saveCurrentDraft();
    }
  }

  void _removeDocumentSection(int index) {
    if (_documentSections.length > 1) {
      setState(() {
        _documentSections[index].dispose();
        _documentSections.removeAt(index);

        _getPdfViewerControllerForIndex(index)?.jumpToPage(1);
        _reinitializeTabController();
      });
      _saveCurrentDraft();
    }
  }

  void _reinitializeTabController() {
    final oldIndex = _tabController.index;
    _tabController.dispose();

    _tabController = TabController(
      length: _documentSections.length,
      vsync: this,
      initialIndex:
          (oldIndex < _documentSections.length) ? oldIndex : _documentSections.length - 1,
    );
    _syncControllers();
  }

  // NEW: minimal "New Plan" — just create a new chat (no manual clearing).
  Future<void> _startNewPlan() async {
    final chatProvider = context.read<ChatProvider>();
    await UiLoading.wrap(() async {
      await chatProvider.newChat();
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Started a new plan.')),
      );
    }
  }

  void _sendDocumentContext(ChatProvider chatProvider) async {
    if (chatProvider.isLoading) return;

    // Validation logic remains the same — only UI feedback added.
    for (int i = 0; i < _documentSections.length; i++) {
      final s = _documentSections[i];
      final hasFile = s.uploadedFileName != null && s.uploadedFileBytes != null;

      if (hasFile) {
        final rel = s.relevantDocController.text.trim();
        final slab = s.slabPgsController.text.trim();
        final add = s.additionalCommentsController.text.trim();

        if (rel.isEmpty || slab.isEmpty || add.isEmpty) {
          // Mark empties like calculator: red underline + "Required"
          _markRequiredIfEmpty(s.relevantDocController);
          _markRequiredIfEmpty(s.slabPgsController);
          _markRequiredIfEmpty(s.additionalCommentsController);

          _tabController.animateTo(i);
          _showFixSnack(); // exact message per your request
          return;
        } else {
          _clearErrorsForSection(s);
        }
      } else {
        // If no file in this section, clear any lingering errors
        _clearErrorsForSection(s);
      }
    }

    String combinedMessage = "";
    bool hasContent = false;
    final List<Map<String, dynamic>> filesToSend = [];

    // Message construction logic remains the same
    for (var i = 0; i < _documentSections.length; i++) {
      final section = _documentSections[i];
      if (section.uploadedFileName != null && section.uploadedFileBytes != null) {
        filesToSend.add({
          'fileName': section.uploadedFileName!,
          'fileBytes': section.uploadedFileBytes!,
        });
      }

      final String relevantPages = section.relevantDocController.text.trim();
      final String slabPages = section.slabPgsController.text.trim();
      final String additionalComments = section.additionalCommentsController.text.trim();

      if (section.uploadedFileName != null ||
          relevantPages.isNotEmpty ||
          slabPages.isNotEmpty ||
          additionalComments.isNotEmpty) {
        combinedMessage += hasContent ? "\n\n--- Document ${i + 1} ---" : "--- Document ${i + 1} ---";
        if (section.uploadedFileName != null) {
          combinedMessage += "\nFile: ${section.uploadedFileName}";
        }
        if (relevantPages.isNotEmpty) {
          combinedMessage += "\nRelevant Pages: $relevantPages";
        }
        if (slabPages.isNotEmpty) {
          combinedMessage += "\nSlab Pages: $slabPages";
        }
        if (additionalComments.isNotEmpty) {
          combinedMessage += "\nAdditional Comments: $additionalComments";
        }
        hasContent = true;
      }
    }

    // Enforce local single-file selection before sending (clear message, no silent trimming)
    if (filesToSend.length > 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only one file per plan is allowed. Please keep a single file before sending.'),
        ),
      );
      return;
    }

    // New Restriction: Must have at least one file (and exactly one, enforced above)
    if (filesToSend.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please upload a PDF file to start.')),
      );
      return;
    }

    final String initialMessage = _integratedMessageController.text.trim();
    if (initialMessage.isNotEmpty) {
      combinedMessage += hasContent ? "\n\n--- Initial Query ---" : "--- Initial Query ---";
      combinedMessage += "\nQuery: $initialMessage";
      hasContent = true;
    }

    if (!hasContent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please upload a file or enter details before sending.')),
      );
      return;
    }

    final List<Map<String, String>> filesPayload = filesToSend.map((f) {
      return {
        'filename': f['fileName'] as String,
        'base64': base64Encode(f['fileBytes'] as Uint8List),
      };
    }).toList();

    // keep per-chat state
    _saveCurrentDraft();

    chatProvider.sendMessage(
      combinedMessage,
      files: filesPayload,
      filesCount: filesPayload.length,
    );

    widget.onSentNavigateToChat?.call();
    _integratedMessageFocusNode.requestFocus();
  }

  Widget _buildDocumentSection(
      _DocumentSection section, ChatProvider chatProvider, int index) {
    // Fills the PageView's viewport
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 20.0),
          padding: const EdgeInsets.all(16.0),
          decoration: BoxDecoration(
            color: _card,
            borderRadius: BorderRadius.circular(12.0),
            border: Border.all(color: _border, width: 1.0),
            boxShadow: const [
              BoxShadow(
                color: Color.fromRGBO(0, 0, 0, 0.4),
                spreadRadius: 1,
                blurRadius: 8,
                offset: Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            children: [
          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildStyledTextField(
                    controller: section.relevantDocController,
                    hintText: 'Relevant pages:',
                    minLines: 1,
                    maxLines: 1,
                  ),
                  const Divider(color: Colors.white24, height: 30, thickness: 1),
                  _buildStyledTextField(
                    controller: section.slabPgsController,
                    hintText: 'Slab pages:',
                    minLines: 1,
                    maxLines: 1,
                  ),
                  const Divider(color: Colors.white24, height: 30, thickness: 1),
                  _buildStyledTextField(
                    controller: section.additionalCommentsController,
                    hintText: 'Additional comments:',
                    minLines: 1,
                    maxLines: 1,
                  ),
                ],
              ),
            ),
          ),
              const SizedBox(width: 12),
              GestureDetector(
                onTap: chatProvider.isLoading
                    ? null
                    : () async {
                        // 👉 Pick without enforcing the "one file per chat" policy here.
                        final picked = await chatProvider.pickFileForSection();
                        if (picked != null) {
                          setState(() {
                            section.uploadedFileName = picked['fileName'] as String;
                            section.uploadedFileBytes = picked['fileBytes'] as Uint8List;

                            _tabController.animateTo(index);

                            final String fileExtension = section.uploadedFileName!
                                .split('.')
                                .last
                                .toLowerCase();
                            if (fileExtension == 'pdf') {
                              _getPdfViewerControllerForIndex(index)?.jumpToPage(1);
                            }
                          });
                          _saveCurrentDraft();
                        }
                        // If the user cancelled, do nothing (preserve current section state).
                      },
                child: Opacity(
                  opacity: chatProvider.isLoading ? 0.5 : 1.0,
                  child: Container(
                    width: 120,
                    height: 145,
                    decoration: BoxDecoration(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(12.0),
                      border: Border.all(color: _border, width: 1.0),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          section.uploadedFileName != null
                              ? Icons.check_circle
                              : Icons.add_circle_outline,
                          color: _text,
                          size: 34,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          section.uploadedFileName != null
                              ? (section.uploadedFileName!.length > 12
                                  ? '${section.uploadedFileName!.substring(0, 9)}...'
                                  : section.uploadedFileName!)
                              : 'Upload File',
                          style: const TextStyle(color: _text, fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                        if (section.uploadedFileName != null)
                          IconButton(
                            icon: const Icon(Icons.close, color: Colors.redAccent, size: 22),
                            onPressed: chatProvider.isLoading
                                ? null
                                : () {
                                    setState(() {
                                      section.uploadedFileName = null;
                                      section.uploadedFileBytes = null;
                                      _getPdfViewerControllerForIndex(index)?.jumpToPage(1);
                                      _clearErrorsForSection(section);
                                    });
                                    _saveCurrentDraft();
                                  },
                            tooltip: 'Clear uploaded file',
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_documentSections.length > 1 && index == 1)
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              icon: const Icon(Icons.remove_circle, color: Colors.redAccent, size: 24),
              onPressed: () => _removeDocumentSection(index),
              tooltip: 'Remove document section',
            ),
          ),
      ],
    );
  }

  Uint8List? pickedToUint8List(dynamic bytes) {
    if (bytes is Uint8List) return bytes;
    if (bytes is List<int>) return Uint8List.fromList(bytes);
    return null;
  }

  // LAG-FREE, MULTILINE-AWARE, LIGHTWEIGHT TEXTFIELD
  Widget _buildStyledTextField({
    required TextEditingController controller,
    required String hintText,
    int minLines = 1,
    int? maxLines,
  }) {
    final String? err = _errors[controller];

    return TextField(
      controller: controller,
      style: const TextStyle(color: _text, fontSize: 14),
      onChanged: (_) {
        _onFieldChangedDebounced(); // debounced draft save
        // allow clearing the error as soon as user types something
        if (err != null && controller.text.trim().isNotEmpty) {
          _setError(controller, null);
        }
      },
      onTapOutside: (_) => _dismissKeyboard(),
      autocorrect: false,
      enableSuggestions: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      minLines: minLines,
      maxLines: maxLines,
      scrollPhysics: const BouncingScrollPhysics(),
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.zero,
        border: InputBorder.none,
      ).copyWith(
        hintText: hintText,
        hintStyle: const TextStyle(color: _textMuted),
        enabledBorder: err == null
            ? InputBorder.none
            : const UnderlineInputBorder(
                borderSide: BorderSide(color: _errorRed, width: 1.5),
              ),
        focusedBorder: err == null
            ? InputBorder.none
            : const UnderlineInputBorder(
                borderSide: BorderSide(color: _errorRed, width: 1.5),
              ),
        errorText: err,
        errorStyle: const TextStyle(color: _errorRed, fontSize: 11, height: 1.0),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chatProvider = context.watch<ChatProvider>();
    final auth = context.watch<AuthProvider>();

    // when the selected chat changes, swap drafts
    final newChatId = chatProvider.currentChatId;
    if (newChatId != null && newChatId != _activeChatId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeSwapDraftForCurrentChat(newChatId);
      });
    }

    final size = MediaQuery.of(context).size;
    final bool isTablet = size.shortestSide >= 600;
    final double previewMaxHeight =
        isTablet ? _maxPreviewHeightTablet : _maxPreviewHeightMobile;

    return Scaffold(
      backgroundColor: _bg,
      // 🐛 FIX: Set to false to prevent the screen from resizing when the keyboard opens,
      // forcing the keyboard to act as a full overlay.
      resizeToAvoidBottomInset: false, // <--- MODIFIED HERE
      appBar: AppBar(
        backgroundColor: _bg,
        elevation: 0,
        leading: Builder(
          builder: (ctx) => IconButton(
            icon: const Icon(Icons.menu_rounded, color: _text, size: 28),
            onPressed: () {
              // Hard-unfocus before opening the drawer to stop focus restoration
              FocusScope.of(ctx).unfocus();
              FocusManager.instance.primaryFocus?.unfocus();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                // Nudge once more after the frame, then open
                FocusManager.instance.primaryFocus?.unfocus();
                Scaffold.of(ctx).openDrawer();
              });
            },
            tooltip: 'Plans',
          ),
        ),
        title: const Text(
          'UPLOAD',
          style: TextStyle(
            color: _text,
            fontWeight: FontWeight.w700,
            fontSize: 24,
            letterSpacing: 0.5,
          ),
        ),
        centerTitle: true,
        actions: [
          // New Plan button (per-chat)
          Padding(
            padding: const EdgeInsets.only(right: 8.0),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.add, size: 18, color: _text),
              label: Text(
                'New Plan',
                style: TextStyle(
                  color: chatProvider.isLoading ? Colors.white38 : _textMuted,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(
                  color: chatProvider.isLoading ? Colors.white24 : _border,
                  width: 1,
                ),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                backgroundColor: Colors.transparent,
                foregroundColor: _text,
              ),
              onPressed: chatProvider.isLoading ? null : _startNewPlan,
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(right: 8.0),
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
        },
        onNewChat: () async {
          Navigator.of(context).pop();
          await context.read<ChatProvider>().newChat();
        },
      ),
      // 🔧 Clear focus both on open and on close, plus a post-frame nudge
      onDrawerChanged: (_) {
        _dismissKeyboard();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          FocusManager.instance.primaryFocus?.unfocus();
        });
      },
      // IMPORTANT: remove onPanDown; only dismiss keyboard on empty-area taps
      body: GestureDetector(
        behavior: HitTestBehavior.deferToChild,
        onTap: _dismissKeyboard,
        child: SafeArea(
          child: Column(
            children: [
              // Document Input Sections (RESPONSIVE)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 0.0, vertical: 0.0),
                padding: const EdgeInsets.all(5.0),
                decoration: BoxDecoration(
                  color: _card,
                  borderRadius: BorderRadius.circular(1.0),
                  border: Border.all(color: _border, width: 1.0),
                  boxShadow: const [
                    BoxShadow(
                      color: Color.fromRGBO(158, 158, 158, 0.4),
                      spreadRadius: 2,
                      blurRadius: 10,
                      offset: Offset(0, 5),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Swipeable PageView for the input cards
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 200),
                      child: PageView.builder(
                        controller: _pageController,
                        itemCount: _documentSections.length,
                        itemBuilder: (context, index) {
                          return _buildDocumentSection(
                              _documentSections[index], chatProvider, index);
                        },
                      ),
                    ),
                    // 👇 MODIFIED ROW/PADDING START: Adjusts Send button alignment
                    Padding(
                      padding: const EdgeInsets.only(right: 10.0),
                      child: Row(
                        children: [
                          const Spacer(),
                          Container(
                            width: 120,
                            height: 38,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8.0),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color.fromRGBO(0, 0, 0, 0.35),
                                  blurRadius: 6,
                                  offset: Offset(0, 4),
                                ),
                              ],
                            ),
                            child: TextButton(
                              onPressed: chatProvider.isLoading
                                  ? null
                                  : () => _sendDocumentContext(chatProvider),
                              child: chatProvider.isLoading
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        color: Colors.black,
                                      ),
                                    )
                                  : const Text(
                                      'Send',
                                      style: TextStyle(
                                        color: Colors.black,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 👆 MODIFIED ROW/PADDING END
                    const SizedBox(height: 4),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              // Preview Pane
              Expanded(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: 220.0,
                    maxHeight: previewMaxHeight,
                  ),
                  child: Column(
                    children: [
                      if (_documentSections.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 16.0),
                          decoration: BoxDecoration(
                            color: _card,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(12.0),
                            ),
                            border: Border(
                              top: BorderSide(color: _border, width: 1.0),
                              left: BorderSide(color: _border, width: 1.0),
                              right: BorderSide(color: _border, width: 1.0),
                              bottom: BorderSide.none,
                            ),
                          ),
                          child: TabBar(
                            controller: _tabController,
                            labelColor: _text,
                            unselectedLabelColor: _textMuted,
                            indicatorColor: _border,
                            indicatorSize: TabBarIndicatorSize.tab,
                            indicatorWeight: 3.0,
                            labelStyle: const TextStyle(fontWeight: FontWeight.w700),
                            unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500),
                            tabs: List.generate(
                              _documentSections.length,
                              (index) {
                                final _DocumentSection section = _documentSections[index];
                                String tabLabel = 'Doc ${index + 1}';
                                if (section.uploadedFileName != null) {
                                  tabLabel = section.uploadedFileName!.length > 18
                                      ? '${section.uploadedFileName!.substring(0, 15)}...'
                                      : section.uploadedFileName!;
                                }
                                return Tab(text: tabLabel);
                              },
                            ),
                          ),
                        ),
                      Expanded(
                        child: Container(
                          margin: const EdgeInsets.fromLTRB(16.0, 0, 16.0, 16.0),
                          decoration: BoxDecoration(
                            color: _card,
                            borderRadius: const BorderRadius.vertical(
                              bottom: Radius.circular(12.0),
                            ),
                            border: Border(
                              top: BorderSide.none,
                              left: BorderSide(color: _border, width: 1.0),
                              right: BorderSide(color: _border, width: 1.0),
                              bottom: BorderSide(color: _border, width: 1.0),
                            ),
                          ),
                          child: TabBarView(
                            controller: _tabController,
                            children: _documentSections.map((section) {
                              final int index = _documentSections.indexOf(section);
                              return _FilePreviewForSection(
                                section: section,
                                index: index,
                                controller: _getPdfViewerControllerForIndex(index),
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/* ──────────────────────────────────────────────────────────────
   Isolated preview widgets (don’t rebuild the whole screen)
   ────────────────────────────────────────────────────────────── */

class _FilePreviewForSection extends StatelessWidget {
  const _FilePreviewForSection({
    required this.section,
    required this.index,
    required this.controller,
  });

  final _DocumentSection section;
  final int index;
  final PdfViewerController? controller;

  static const Color _card = Color(0xFF1F1F1F);
  static const Color _text = Colors.white;
  static const Color _textMuted = Colors.white70;
  static const Color _border = Colors.white;
  static const Color _errorRed = Color(0xFFD32F2F);

  @override
  Widget build(BuildContext context) {
    if (section.uploadedFileBytes == null || section.uploadedFileName == null) {
      return Container(
        height: double.infinity,
        margin: const EdgeInsets.all(16.0),
        decoration: BoxDecoration(
          color: _card,
          borderRadius: BorderRadius.circular(12.0),
          border: Border.all(color: _border, width: 1),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.description_outlined, color: _textMuted.withOpacity(0.7), size: 56),
              const SizedBox(height: 12),
              Text(
                'No file selected for Document ${index + 1}',
                style: const TextStyle(color: _textMuted, fontSize: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Upload PDF for preview.',
                style: TextStyle(color: _textMuted.withOpacity(0.8), fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final String fileExtension = section.uploadedFileName!.split('.').last.toLowerCase();

    if (fileExtension == 'pdf') {
      return _PdfPreviewPane(
        bytes: section.uploadedFileBytes!,
        controller: controller,
      );
    } else if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'tiff'].contains(fileExtension)) {
      return Container(
        margin: const EdgeInsets.all(16.0),
        decoration: BoxDecoration(
          border: Border.all(color: _border, width: 1),
          borderRadius: BorderRadius.circular(12.0),
          boxShadow: const [
            BoxShadow(
              color: Color.fromRGBO(0, 0, 0, 0.35),
              blurRadius: 8,
              offset: Offset(0, 5),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10.0),
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SizedBox(
                width: constraints.maxWidth,
                height: constraints.maxHeight,
                child: Image.memory(
                  section.uploadedFileBytes!,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) {
                    return const Center(
                      child: Padding(
                        padding: EdgeInsets.all(16.0),
                        child: Text(
                          'Could not load image.',
                          style: TextStyle(color: _errorRed, fontSize: 14),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      );
    } else {
      return Container(
        height: double.infinity,
        margin: const EdgeInsets.all(16.0),
        decoration: BoxDecoration(
          color: _card,
          borderRadius: BorderRadius.circular(12.0),
          border: Border.all(color: _errorRed, width: 1),
        ),
        child: const Center(
          child: Padding(
            padding: EdgeInsets.all(16.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.warning_amber_rounded, color: _errorRed, size: 56),
                SizedBox(height: 12),
                Text(
                  'Unsupported File Type',
                  style: TextStyle(
                      color: _errorRed,
                      fontSize: 15,
                      fontWeight: FontWeight.w600),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: 6),
                Text(
                  'Please upload a PDF, JPG, or PNG file for preview.',
                  style: TextStyle(color: _textMuted, fontSize: 12),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
    }
  }
}

class _PdfPreviewPane extends StatefulWidget {
  const _PdfPreviewPane({
    required this.bytes,
    required this.controller,
  });

  final Uint8List bytes;
  final PdfViewerController? controller;

  @override
  State<_PdfPreviewPane> createState() => _PdfPreviewPaneState();
}

class _PdfPreviewPaneState extends State<_PdfPreviewPane> {
  static const Color _text = Colors.white;

  int _pageNumber = 1;
  int _pageCount = 0;

  @override
  void initState() {
    super.initState();
    // If controller already knows counts, pick them up
    final c = widget.controller;
    if (c != null) {
      _pageNumber = c.pageNumber;
      _pageCount = c.pageCount;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(16.0),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.white, width: 1),
        borderRadius: BorderRadius.circular(12.0),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.35),
            blurRadius: 8,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10.0),
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Stack(
              children: [
                SizedBox(
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                  child: SfPdfViewer.memory(
                    widget.bytes,
                    controller: widget.controller,
                    scrollDirection: PdfScrollDirection.horizontal,
                    pageLayoutMode: PdfPageLayoutMode.single,
                    onPageChanged: (d) {
                      setState(() {
                        _pageNumber = d.newPageNumber;
                        // controller can lag giving pageCount before doc loaded
                        _pageCount = widget.controller?.pageCount ?? _pageCount;
                      });
                    },
                    onDocumentLoaded: (_) {
                      setState(() {
                        _pageCount = widget.controller?.pageCount ?? _pageCount;
                        _pageNumber = widget.controller?.pageNumber ?? _pageNumber;
                      });
                    },
                  ),
                ),
                // Prev/Next buttons
                Positioned.fill(
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.only(left: 8),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.4),
                              shape: BoxShape.circle,
                            ),
                            child: IconButton(
                              icon: const Icon(Icons.arrow_back_ios_new_rounded, color: _text, size: 18),
                              onPressed: (widget.controller != null && _pageNumber > 1)
                                  ? () => widget.controller!.previousPage()
                                  : null,
                              tooltip: 'Previous Page',
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            margin: const EdgeInsets.only(right: 8),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.4),
                              shape: BoxShape.circle,
                            ),
                            child: IconButton(
                              icon: const Icon(Icons.arrow_forward_ios_rounded, color: _text, size: 18),
                              onPressed: (widget.controller != null && _pageCount > 0 && _pageNumber < _pageCount)
                                  ? () => widget.controller!.nextPage()
                                  : null,
                              tooltip: 'Next Page',
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // Page indicator
                Positioned(
                  bottom: 10,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.7),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        (_pageCount > 0) ? '$_pageNumber / $_pageCount' : 'Loading...',
                        style: const TextStyle(
                          color: _text,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}