// lib/screens/upload_screen.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:edr_app/providers/chat_provider.dart';
import 'package:edr_app/providers/auth_provider.dart';
import 'package:edr_app/widgets/chat_drawer.dart';
import 'dart:typed_data'; // Required for Uint8List
import 'dart:convert'; // <-- added for base64Encode
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart'; // Import PDF viewer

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

/// A dedicated screen for uploading files and providing initial context.
// at top of file (no change)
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

  final TextEditingController _integratedMessageController =
      TextEditingController();
  final FocusNode _integratedMessageFocusNode = FocusNode();

  // === Style aligned with UsageScreen ===
  static const Color _bg = Colors.black; // UsageScreen background
  static const Color _card = Color(0xFF1F1F1F); // UsageScreen card color
  static const Color _text = Colors.white;
  static const Color _textMuted = Colors.white70;
  static const Color _border = Colors.white;

  // Keep subtle accents but avoid overriding the overall UsageScreen look
  static const Color _errorRed = Color(0xFFD32F2F);

  // Preview height caps (prevents overflow on phones)
  static const double _maxPreviewHeightMobile = 455.0;
  static const double _maxPreviewHeightTablet = 540.0;

  // ScrollController for the horizontal document input sections
  final ScrollController _documentInputScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    // Initialize with the current number of sections, or 1 if empty
    _tabController =
        TabController(length: 1, vsync: this); // Always start with 1 tab
    _addDocumentSection(); // Add the first document section initially
    _tabController.addListener(_onTabChanged);

    // Attach ChatProvider to the signed-in user (so drawer actions work even from UploadScreen)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final auth = context.read<AuthProvider>();
      if (auth.user != null) {
        context.read<ChatProvider>().attachUser(auth.user!.uid);
      }
    });
  }

  void _onTabChanged() {
    if (!_tabController.indexIsChanging) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();

    for (var section in _documentSections) {
      section.dispose();
    }
    _pdfViewerController0.dispose();
    _pdfViewerController1.dispose();

    _integratedMessageController.dispose();
    _integratedMessageFocusNode.dispose();

    _documentInputScrollController.dispose();
    super.dispose();
  }

  // ---- Keyboard helpers ----
  void _dismissKeyboard() => FocusScope.of(context).unfocus();

  PdfViewerController? _getPdfViewerControllerForIndex(int index) {
    if (index == 0) return _pdfViewerController0;
    if (index == 1) return _pdfViewerController1;
    return null;
  }

  void _addDocumentSection() {
    if (_documentSections.length < 2) {
      setState(() {
        final newSection = _DocumentSection(
          relevantDocController: TextEditingController(),
          slabPgsController: TextEditingController(),
          additionalCommentsController: TextEditingController(),
        );
        _documentSections.add(newSection);
        _reinitializeTabController();

        // Scroll to the newly added section horizontally
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_documentInputScrollController.hasClients) {
            final double scrollOffset =
                (_documentSections.length - 1) * (_documentSectionWidth + 16.0);
            _documentInputScrollController.animateTo(
              scrollOffset,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          }
        });
      });
    }
  }

  void _removeDocumentSection(int index) {
    if (_documentSections.length > 1) {
      setState(() {
        _documentSections[index].dispose();
        _documentSections.removeAt(index);

        _getPdfViewerControllerForIndex(index)?.jumpToPage(1);
        _reinitializeTabController();

        if (_tabController.index >= _documentSections.length) {
          _tabController.animateTo(
            _documentSections.isNotEmpty ? _documentSections.length - 1 : 0,
          );
        }

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_documentInputScrollController.hasClients) {
            _documentInputScrollController.animateTo(
              0.0,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          }
        });
      });
    }
  }

  // Helper to reinitialize TabController
  void _reinitializeTabController() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _tabController = TabController(
      length: _documentSections.isEmpty ? 1 : _documentSections.length,
      vsync: this,
      initialIndex: _documentSections.isEmpty
          ? 0
          : (_tabController.index.clamp(0, _documentSections.length - 1)),
    );
    _tabController.addListener(_onTabChanged);
  }

  void _sendDocumentContext(ChatProvider chatProvider) async {
    if (chatProvider.isLoading) return;

      // ✅ Require all 3 fields when a file is attached (per section)
  for (int i = 0; i < _documentSections.length; i++) {
    final s = _documentSections[i];
    final hasFile = s.uploadedFileName != null && s.uploadedFileBytes != null;

    if (hasFile) {
      final rel  = s.relevantDocController.text.trim();
      final slab = s.slabPgsController.text.trim();
      final add  = s.additionalCommentsController.text.trim();

      if (rel.isEmpty || slab.isEmpty || add.isEmpty) {
        // Focus the user on the problematic doc tab and explain what's missing
        if (_tabController.length > i) {
          _tabController.animateTo(i);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Please fill Relevant pages, Slab pages, and Additional comments before uploading the Documents.',
            ),
          ),
        );
        return; // ⛔ stop send
      }
    }
  }
  
    String combinedMessage = "";
    bool hasContent = false;
    final List<Map<String, dynamic>> filesToSend = [];

    // Construct the combined message and gather files
    for (var i = 0; i < _documentSections.length; i++) {
      final section = _documentSections[i];
      if (section.uploadedFileName != null &&
          section.uploadedFileBytes != null) {
        filesToSend.add({
          'fileName': section.uploadedFileName!,
          'fileBytes': section.uploadedFileBytes!,
        });
      }

      final String relevantPages = section.relevantDocController.text.trim();
      final String slabPages = section.slabPgsController.text.trim();
      final String additionalComments =
          section.additionalCommentsController.text.trim();

      if (section.uploadedFileName != null ||
          relevantPages.isNotEmpty ||
          slabPages.isNotEmpty ||
          additionalComments.isNotEmpty) {
        combinedMessage +=
            hasContent ? "\n\n--- Document ${i + 1} ---" : "--- Document ${i + 1} ---";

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

    // Add initial message from the separate text field (if present)
    final String initialMessage = _integratedMessageController.text.trim();
    if (initialMessage.isNotEmpty) {
      combinedMessage +=
          hasContent ? "\n\n--- Initial Query ---" : "--- Initial Query ---";
      combinedMessage += "\nQuery: $initialMessage";
      hasContent = true;
    }

    if (!hasContent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Please upload a file or enter details before sending.')),
      );
      return;
    }

    // Prepare files for ChatProvider (filename + base64)
    final List<Map<String, String>> filesPayload = filesToSend.map((f) {
      final name = (f['fileName'] as String);
      final bytes = f['fileBytes'] as Uint8List;
      return {
        'filename': name,
        'base64': base64Encode(bytes),
      };
    }).toList();

    // Clear UI inputs and reset state *before* sending to AI
    _integratedMessageController.clear();
    for (var section in _documentSections) {
      section.relevantDocController.clear();
      section.slabPgsController.clear();
      section.additionalCommentsController.clear();
      section.uploadedFileName = null;
      section.uploadedFileBytes = null;
    }
    _pdfViewerController0.jumpToPage(1);
    _pdfViewerController1.jumpToPage(1);

    setState(() {
      if (_documentSections.length > 1) {
        _documentSections.clear();
        _addDocumentSection();
      }
      _reinitializeTabController();
    });

    // Send the message to the chat provider (multi-file aware)
    chatProvider.sendMessage(
      combinedMessage,
      files: filesPayload,
      filesCount: filesPayload.length,
    );

    // 👉 Immediately switch to Chat tab so the user sees the conversation
    widget.onSentNavigateToChat?.call();
    _integratedMessageFocusNode.requestFocus();
  }

  // Define a fixed width for each document section for horizontal scrolling
  static const double _documentSectionWidth = 420.0;

  Widget _buildDocumentSection(
      _DocumentSection section, ChatProvider chatProvider, int index) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        SizedBox(
          width: _documentSectionWidth,
          child: Container(
            margin:
                const EdgeInsets.symmetric(horizontal: 20.0, vertical: 20.0),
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
                // Left: three inputs stacked
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildStyledTextField(
                        controller: section.relevantDocController,
                        hintText: 'Relevant pages:',
                      ),
                      const Divider(
                          color: Colors.white24, height: 30, thickness: 1),
                      _buildStyledTextField(
                        controller: section.slabPgsController,
                        hintText: 'Slab pages:',
                      ),
                      const Divider(
                          color: Colors.white24, height: 30, thickness: 1),
                      _buildStyledTextField(
                        controller: section.additionalCommentsController,
                        hintText: 'Additional comments:',
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                // Right: upload tile
                GestureDetector(
                  onTap: chatProvider.isLoading
                      ? null
                      : () async {
                          await chatProvider.pickFile();
                          setState(() {
                            if (chatProvider.uploadedFileName != null &&
                                chatProvider.uploadedFileBytes != null) {
                              section.uploadedFileName =
                                  chatProvider.uploadedFileName;
                              section.uploadedFileBytes =
                                  chatProvider.uploadedFileBytes;

                              if (index < _tabController.length) {
                                _tabController.animateTo(index);
                              }

                              final String fileExtension = section
                                  .uploadedFileName!
                                  .split('.')
                                  .last
                                  .toLowerCase();
                              if (fileExtension == 'pdf') {
                                _getPdfViewerControllerForIndex(index)
                                    ?.jumpToPage(1);
                              }
                            } else {
                              section.uploadedFileName = null;
                              section.uploadedFileBytes = null;
                              _getPdfViewerControllerForIndex(index)
                                  ?.jumpToPage(1);
                            }
                          });
                        },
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
                            icon: const Icon(Icons.close,
                                color: Colors.redAccent, size: 22),
                            onPressed: () {
                              setState(() {
                                section.uploadedFileName = null;
                                section.uploadedFileBytes = null;
                                _getPdfViewerControllerForIndex(index)
                                    ?.jumpToPage(1);
                              });
                            },
                            tooltip: 'Clear uploaded file',
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Remove button (only for second doc when 2 exist)
        if (_documentSections.length > 1 && index == 1)
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              icon: const Icon(Icons.remove_circle,
                  color: Colors.redAccent, size: 24),
              onPressed: () => _removeDocumentSection(index),
              tooltip: 'Remove document section',
            ),
          ),
      ],
    );
  }

  // Helper function to convert dynamic type from pickFileForSection to Uint8List
  Uint8List? pickedToUint8List(dynamic bytes) {
    if (bytes is Uint8List) return bytes;
    if (bytes is List<int>) return Uint8List.fromList(bytes);
    return null;
  }

  Widget _buildStyledTextField({
    required TextEditingController controller,
    required String hintText,
  }) {
    return TextField(
      controller: controller,
      style: const TextStyle(color: _text, fontSize: 14),
      onTapOutside: (_) => _dismissKeyboard(),
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.zero,
        border: InputBorder.none,
      ).copyWith(
        hintText: hintText,
        hintStyle: const TextStyle(color: _textMuted),
      ),
    );
  }

  Widget _buildFilePreviewForSection(_DocumentSection section, int index) {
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
              Icon(Icons.description_outlined,
                  color: _textMuted.withValues(alpha: 0.7), size: 56),
              const SizedBox(height: 12),
              Text(
                'No file selected for Document ${index + 1}',
                style: const TextStyle(color: _textMuted, fontSize: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Upload PDF, JPG, or PNG for preview.',
                style: TextStyle(
                    color: _textMuted.withValues(alpha: 0.8), fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final String fileExtension =
        section.uploadedFileName!.split('.').last.toLowerCase();

    if (fileExtension == 'pdf') {
      final PdfViewerController? sectionPdfController =
          _getPdfViewerControllerForIndex(index);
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
              return Stack(
                children: [
                  SizedBox(
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    child: SfPdfViewer.memory(
                      section.uploadedFileBytes!,
                      controller: sectionPdfController,
                      scrollDirection: PdfScrollDirection.horizontal,
                      pageLayoutMode: PdfPageLayoutMode.single,
                      onPageChanged: (_) => setState(() {}),
                      onDocumentLoaded: (_) => setState(() {}),
                    ),
                  ),
                  // Navigation Arrows
                  Positioned.fill(
                    child: Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.only(left: 8),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.4),
                                shape: BoxShape.circle,
                              ),
                              child: IconButton(
                                icon: const Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    color: _text,
                                    size: 18),
                                onPressed: (sectionPdfController != null &&
                                        sectionPdfController.pageNumber > 1)
                                    ? () => sectionPdfController.previousPage()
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
                                color: Colors.black.withValues(alpha: 0.4),
                                shape: BoxShape.circle,
                              ),
                              child: IconButton(
                                icon: const Icon(
                                    Icons.arrow_forward_ios_rounded,
                                    color: _text,
                                    size: 18),
                                onPressed: (sectionPdfController != null &&
                                        sectionPdfController.pageCount > 0 &&
                                        sectionPdfController.pageNumber <
                                            sectionPdfController.pageCount)
                                    ? () => sectionPdfController.nextPage()
                                    : null,
                                tooltip: 'Next Page',
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Page Number Display
                  Positioned(
                    bottom: 10,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(
                          sectionPdfController != null &&
                                  sectionPdfController.pageCount > 0
                              ? '${sectionPdfController.pageNumber} / ${sectionPdfController.pageCount}'
                              : 'Loading...',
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
    } else if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'tiff']
        .contains(fileExtension)) {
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
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Text(
                          'Could not load image: $error',
                          style:
                              const TextStyle(color: _errorRed, fontSize: 14),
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
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.warning_amber_rounded,
                    color: _errorRed, size: 56),
                const SizedBox(height: 12),
                Text(
                  'Unsupported File Type: "${section.uploadedFileName}"',
                  style: const TextStyle(
                      color: _errorRed,
                      fontSize: 15,
                      fontWeight: FontWeight.w600),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                const Text(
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

  @override
  Widget build(BuildContext context) {
    final chatProvider = context.watch<ChatProvider>();
    final auth = context.watch<AuthProvider>();

    final size = MediaQuery.of(context).size;
    final bool isTablet = size.shortestSide >= 600;
    final double previewMaxHeight =
        isTablet ? _maxPreviewHeightTablet : _maxPreviewHeightMobile;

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
              FocusScope.of(ctx).unfocus();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                Scaffold.of(ctx).openDrawer();
              });
            },
            tooltip: 'Chats',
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
          Padding(
            padding: const EdgeInsets.only(right: 8.0),
            child: Center(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.add, size: 18, color: _text),
                label: const Text(
                  'New Chat',
                  style: TextStyle(
                    color: _text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: _border, width: 1),
                  shape: const StadiumBorder(),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  backgroundColor: Colors.transparent,
                  foregroundColor: _text,
                ),
                onPressed: () async {
                  FocusScope.of(context).unfocus();
                  try {
                    await context.read<ChatProvider>().newChat();
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('New chat created')),
                    );
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Could not create chat: $e')),
                    );
                  }
                },
              ),
            ),
          ),
        ],
      ),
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
      onDrawerChanged: (isOpen) {
        if (isOpen) {
          FocusScope.of(context).unfocus();
        }
      },
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _dismissKeyboard,
        onPanDown: (_) => _dismissKeyboard(),
        child: Column(
          children: [
            // Document Input Sections (Horizontal Scroll)
            Container(
              margin:
                  const EdgeInsets.symmetric(horizontal: 1.0, vertical: 8.0),
              padding: const EdgeInsets.all(12.0),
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
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 200),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      controller: _documentInputScrollController,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var entry
                              in _documentSections.asMap().entries)
                            _buildDocumentSection(
                                entry.value, chatProvider, entry.key),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (_documentSections.length < 2)
                        Container(
                          width: 120,
                          height: 38,
                          decoration: BoxDecoration(
                            border: Border.all(color: _border, width: 1.0),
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
                          child: TextButton.icon(
                            onPressed: _addDocumentSection,
                            icon: const Icon(Icons.add_circle_outline_rounded,
                                color: Colors.black, size: 20),
                            label: const Text(
                              'Add Doc',
                              style: TextStyle(
                                  color: Colors.black,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600),
                            ),
                            style: TextButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                            ),
                          ),
                        ),
                      const Spacer(),
                      Container(
                        width: 110,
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
                ],
              ),
            ),
            const SizedBox(height: 12),
            // File Preview Area (Tabbed for multiple documents)
            Flexible(
              fit: FlexFit.loose,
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
                          boxShadow: const [
                            BoxShadow(
                              color: Color.fromRGBO(0, 0, 0, 0.3),
                              spreadRadius: 1,
                              blurRadius: 8,
                              offset: Offset(0, 5),
                            ),
                          ],
                        ),
                        child: TabBar(
                          controller: _tabController,
                          labelColor: _text,
                          unselectedLabelColor: _textMuted,
                          indicatorColor: _border,
                          indicatorSize: TabBarIndicatorSize.tab,
                          indicatorWeight: 3.0,
                          labelStyle:
                              const TextStyle(fontWeight: FontWeight.w700),
                          unselectedLabelStyle:
                              const TextStyle(fontWeight: FontWeight.w500),
                          tabs: List.generate(
                            _documentSections.length,
                            (index) {
                              final _DocumentSection section =
                                  _documentSections[index];
                              String tabLabel = 'Doc ${index + 1}';
                              if (section.uploadedFileName != null) {
                                tabLabel =
                                    section.uploadedFileName!.length > 18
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
                        margin:
                            const EdgeInsets.fromLTRB(16.0, 0, 16.0, 16.0),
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
                          boxShadow: const [
                            BoxShadow(
                              color: Color.fromRGBO(0, 0, 0, 0.3),
                              spreadRadius: 1,
                              blurRadius: 8,
                              offset: Offset(0, 5),
                            ),
                          ],
                        ),
                        child: TabBarView(
                          controller: _tabController,
                          children: _documentSections.map((section) {
                            final int index =
                                _documentSections.indexOf(section);
                            return _buildFilePreviewForSection(section, index);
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
    );
  }
}