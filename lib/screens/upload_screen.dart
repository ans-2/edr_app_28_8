// lib/screens/upload_screen.dart
import 'package:edr_app/ui/ui_loading.dart'; // ← NEW: global loading overlay
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:edr_app/providers/chat_provider.dart';
import 'package:edr_app/providers/auth_provider.dart';
import 'package:edr_app/widgets/chat_drawer.dart';
import 'dart:typed_data'; // Required for Uint8List
import 'dart:convert'; // Required for base64Encode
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

  @override
  void initState() {
    super.initState();
    // Initialize with one section
    _addDocumentSection(isInitial: true);

    // NEW: Initialize PageController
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

  // NEW: Syncs TabController and PageController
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
      if (_pageController.page?.round() != _tabController.index) {
        _tabController.index = _pageController.page!.round();
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _pageController.dispose(); // NEW

    for (var section in _documentSections) {
      section.dispose();
    }
    _pdfViewerController0.dispose();
    _pdfViewerController1.dispose();

    _integratedMessageController.dispose();
    _integratedMessageFocusNode.dispose();

    super.dispose();
  }

  void _dismissKeyboard() => FocusScope.of(context).unfocus();

  PdfViewerController? _getPdfViewerControllerForIndex(int index) {
    if (index == 0) return _pdfViewerController0;
    if (index == 1) return _pdfViewerController1;
    return null;
  }

  void _addDocumentSection({bool isInitial = false}) {
    if (_documentSections.length < 2) {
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
    }
  }

  void _reinitializeTabController() {
    // Save the old index before disposing
    final oldIndex = _tabController.index;
    _tabController.dispose();

    _tabController = TabController(
      length: _documentSections.length,
      vsync: this,
      initialIndex: (oldIndex < _documentSections.length) ? oldIndex : _documentSections.length - 1,
    );
    _syncControllers(); // Re-link the new TabController
  }
  
  void _sendDocumentContext(ChatProvider chatProvider) async {
    if (chatProvider.isLoading) return;

    // Validation logic remains the same
    for (int i = 0; i < _documentSections.length; i++) {
      final s = _documentSections[i];
      final hasFile = s.uploadedFileName != null && s.uploadedFileBytes != null;

      if (hasFile) {
        final rel = s.relevantDocController.text.trim();
        final slab = s.slabPgsController.text.trim();
        final add = s.additionalCommentsController.text.trim();

        if (rel.isEmpty || slab.isEmpty || add.isEmpty) {
          _tabController.animateTo(i);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Please fill all three text fields for the uploaded document.',
              ),
            ),
          );
          return;
        }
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
        _addDocumentSection(isInitial: true);
        _reinitializeTabController();
      }
    });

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
    // MODIFIED: Removed the fixed-width SizedBox. The PageView now controls the width.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          // This container now fills the PageView's viewport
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildStyledTextField(
                      controller: section.relevantDocController,
                      hintText: 'Relevant pages:',
                    ),
                    const Divider(color: Colors.white24, height: 30, thickness: 1),
                    _buildStyledTextField(
                      controller: section.slabPgsController,
                      hintText: 'Slab pages:',
                    ),
                    const Divider(color: Colors.white24, height: 30, thickness: 1),
                    _buildStyledTextField(
                      controller: section.additionalCommentsController,
                      hintText: 'Additional comments:',
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              GestureDetector(
                onTap: chatProvider.isLoading
                    ? null
                    : () async {
                        await chatProvider.pickFile();
                        setState(() {
                          if (chatProvider.uploadedFileName != null &&
                              chatProvider.uploadedFileBytes != null) {
                            section.uploadedFileName = chatProvider.uploadedFileName;
                            section.uploadedFileBytes = chatProvider.uploadedFileBytes;

                            _tabController.animateTo(index);

                            final String fileExtension = section.uploadedFileName!
                                .split('.')
                                .last
                                .toLowerCase();
                            if (fileExtension == 'pdf') {
                              _getPdfViewerControllerForIndex(index)?.jumpToPage(1);
                            }
                          } else {
                            section.uploadedFileName = null;
                            section.uploadedFileBytes = null;
                            _getPdfViewerControllerForIndex(index)?.jumpToPage(1);
                          }
                        });
                      },
                child: Opacity(
                  opacity: chatProvider.isLoading ? 0.5 : 1.0, // ← dim while busy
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
                                    });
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
  
  // The rest of your helper widgets (_buildStyledTextField, _buildFilePreviewForSection)
  // do not need changes as they are already adaptive. I'm including them for completeness.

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
              Icon(Icons.description_outlined, color: _textMuted.withOpacity(0.7), size: 56),
              const SizedBox(height: 12),
              Text(
                'No file selected for Document ${index + 1}',
                style: const TextStyle(color: _textMuted, fontSize: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Upload PDF, JPG, or PNG for preview.',
                style: TextStyle(color: _textMuted.withOpacity(0.8), fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final String fileExtension = section.uploadedFileName!.split('.').last.toLowerCase();
    
    // PDF Viewer and Image Viewer logic is unchanged
    if (fileExtension == 'pdf') {
      final PdfViewerController? sectionPdfController = _getPdfViewerControllerForIndex(index);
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
                                color: Colors.black.withOpacity(0.4),
                                shape: BoxShape.circle,
                              ),
                              child: IconButton(
                                icon: const Icon(Icons.arrow_forward_ios_rounded, color: _text, size: 18),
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
                          sectionPdfController != null && sectionPdfController.pageCount > 0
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
                          style: const TextStyle(color: _errorRed, fontSize: 14),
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
                const Icon(Icons.warning_amber_rounded, color: _errorRed, size: 56),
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
    
    // The AppBar and Drawer are updated to respect busy state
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
                icon: chatProvider.isLoading
                    ? const SizedBox(
                        width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add, size: 18, color: _text),
                label: Text(
                  'New Chat',
                  style: TextStyle(
                    color: chatProvider.isLoading ? Colors.white38 : _text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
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
                onPressed: chatProvider.isLoading
                    ? null
                    : () async {
                        FocusScope.of(context).unfocus();
                        try {
                          await UiLoading.wrap(() async {
                            await context.read<ChatProvider>().newChat();
                          });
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
        isBusy: chatProvider.isLoading, // ← disable inside drawer while busy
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
        child: SafeArea(
        child: Column(
          children: [
            // Document Input Sections (NOW RESPONSIVE)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 0.0, vertical: 0.0),
              padding: const EdgeInsets.all(10.0),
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
                  // REPLACED: SingleChildScrollView with a PageView for a responsive, swipeable UI.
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
                    // const SizedBox(height: 8),
                  // The "Add Doc" and "Send" buttons are unchanged
                  Row(
                    children: [   

                                           // if (_documentSections.length < 2)
                      //   Container(
                      //     width: 120,
                      //     height: 38,
                      //     decoration: BoxDecoration(
                      //       border: Border.all(color: _border, width: 1.0),
                      //       color: Colors.white,
                      //       borderRadius: BorderRadius.circular(8.0),
                      //       boxShadow: const [
                      //         BoxShadow(
                      //           color: Color.fromRGBO(0, 0, 0, 0.35),
                      //           blurRadius: 6,
                      //           offset: Offset(0, 4),
                      //         ),
                      //       ],
                      //     ),
                      //     child: TextButton.icon(
                      //       onPressed: _addDocumentSection,
                      //       icon: const Icon(Icons.add_circle_outline_rounded,
                      //           color: Colors.black, size: 20),
                      //       label: const Text(
                      //         'Add Doc',
                      //         style: TextStyle(
                      //             color: Colors.black,
                      //             fontSize: 14,
                      //             fontWeight: FontWeight.w600),
                      //       ),
                      //       style: TextButton.styleFrom(
                      //         padding: const EdgeInsets.symmetric(horizontal: 10),
                      //       ),
                      //     ),
                      //   ),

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
                const SizedBox(height: 4),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // REPLACED: Flexible with Expanded to ensure it fills all remaining space.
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
    ),
    );
  }
}