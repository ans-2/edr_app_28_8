// lib/screens/upload_screen.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:edr_app/providers/chat_provider.dart';
import 'dart:typed_data'; // Required for Uint8List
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
  const UploadScreen({super.key});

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

  // Color constants for better readability and consistency, matching ChatScreen
  static const Color _primaryDark = Color(0xFF121212); // Deep background
  static const Color _cardDark =
      Color(0xFF1F1F1F); // Slightly lighter for cards/sections
  static const Color _accentGreen =
      Color(0xFF00C853); // Vibrant green for prompts/success
  static const Color _accentBlue =
      Color(0xFF2196F3); // Blue for loading indicators/emphasis
  static const Color _errorRed = Color(0xFFD32F2F); // Clear red for errors
  static const Color _textColor = Colors.white;
  static const Color _textMutedColor = Colors.white70;
  static const Color _borderColor =
      Color(0xFF333333); // Subtle border for input/cards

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
  }

  void _onTabChanged() {
    if (!_tabController.indexIsChanging) {
      setState(() {
        // No specific state changes needed here beyond what's handled by TabController itself
        // if its length and index are managed correctly by _add/removeDocumentSection.
      });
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

        _reinitializeTabController(); // Reinitialize tab controller

        // Scroll to the newly added section horizontally
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_documentInputScrollController.hasClients) {
            double scrollOffset = (_documentSections.length - 1) *
                (_documentSectionWidth + 16.0); // 16.0 for horizontal padding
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

        // Clear the corresponding PDF viewer by jumping its fixed controller to page 1
        _getPdfViewerControllerForIndex(index)
            ?.jumpToPage(1); // Safely call jumpToPage

        _reinitializeTabController(); // Reinitialize tab controller

        // Adjust tab controller index if the removed tab was the active one
        if (_tabController.index >= _documentSections.length) {
          _tabController.animateTo(
            _documentSections.isNotEmpty ? _documentSections.length - 1 : 0,
          );
        }

        // Smooth scroll to the left (to the beginning) when a document is removed
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_documentInputScrollController.hasClients) {
            _documentInputScrollController.animateTo(
              0.0, // Scroll to the beginning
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

    String combinedMessage = "";
    bool hasContent = false;
    List<Map<String, dynamic>> filesToSend = [];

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

      String relevantPages = section.relevantDocController.text.trim();
      String slabPages = section.slabPgsController.text.trim();
      String additionalComments =
          section.additionalCommentsController.text.trim();

      if (section.uploadedFileName != null ||
          relevantPages.isNotEmpty ||
          slabPages.isNotEmpty ||
          additionalComments.isNotEmpty) {
        if (hasContent)
          combinedMessage += "\n\n--- Document ${i + 1} ---";
        else
          combinedMessage += "--- Document ${i + 1} ---";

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

    // Add initial message from the separate text field
    String initialMessage = _integratedMessageController.text.trim();
    if (initialMessage.isNotEmpty) {
      if (hasContent)
        combinedMessage += "\n\n--- Initial Query ---";
      else
        combinedMessage += "--- Initial Query ---";
      combinedMessage += "\nQuery: $initialMessage";
      hasContent = true;
    }

    if (!hasContent) {
      chatProvider
          .setError("Please upload a file or enter details before sending.");
      Future.delayed(const Duration(seconds: 3),
          () => chatProvider.setError(null)); // Clear error after delay
      return;
    }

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

    // After clearing, ensure we have at least one document section for new input
    // and reinitialize TabController correctly.
    setState(() {
      if (_documentSections.length > 1) {
        // If multiple docs were present, revert to one
        _documentSections.clear();
        _addDocumentSection(); // This will also reinitialize TabController
      }
      // If only one was present, it's already cleared above, so just ensure tab controller is correct
      _reinitializeTabController();
    });

    // Send the message to the chat provider
    // Now we pass filesCount so server-side usage increments correctly.
    chatProvider.sendMessage(
      combinedMessage,
      filePath: filesToSend.isNotEmpty ? filesToSend.first['fileName'] : null,
      fileBytes: filesToSend.isNotEmpty ? filesToSend.first['fileBytes'] : null,
      filesCount: filesToSend.length, // ← add this
    );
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
                const EdgeInsets.symmetric(horizontal: 20.0, vertical: 30.0),
            padding: const EdgeInsets.all(12.0),
            decoration: BoxDecoration(
              color: const Color(0xFF2C2C2C),
              borderRadius: BorderRadius.circular(6.0),
              border: Border.all(color: Colors.white, width: 1.0),
              boxShadow: const [
                BoxShadow(
                  color: Colors.transparent,
                  spreadRadius: 0,
                  blurRadius: 0,
                  offset: Offset(0, 0),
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
                        hintText: 'Relevant doc:',
                      ),
                      const Divider(color: Colors.grey, height: 20),
                      _buildStyledTextField(
                        controller: section.slabPgsController,
                        hintText: 'Slab pgs:',
                      ),
                      const Divider(color: Colors.grey, height: 20),
                      _buildStyledTextField(
                        controller: section.additionalCommentsController,
                        hintText: 'Additional comments:',
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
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
                    height: 140,
                    decoration: BoxDecoration(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(15.0),
                      border: Border.all(
                          color: const Color.fromARGB(255, 119, 119, 119),
                          width: 1.0),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          section.uploadedFileName != null
                              ? Icons.check_circle
                              : Icons.add_circle_outline,
                          color: section.uploadedFileName != null
                              ? Colors.greenAccent
                              : Colors.white,
                          size: 40,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          section.uploadedFileName != null
                              ? (section.uploadedFileName!.length > 10
                                  ? '${section.uploadedFileName!.substring(0, 7)}...'
                                  : section.uploadedFileName!)
                              : 'Upload File',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                        if (section.uploadedFileName != null)
                          IconButton(
                            icon: const Icon(Icons.close,
                                color: Colors.red, size: 30),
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

        // Positioned widget for the remove button
        // Display only if there are more than 1 document sections AND it's the second document (index 1)
        if (_documentSections.length > 1 && index == 1)
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              icon:
                  const Icon(Icons.remove_circle, color: Colors.red, size: 24),
              onPressed: () => _removeDocumentSection(index),
              tooltip: 'Remove document section',
            ),
          ),
      ],
    );
  }

  // Helper function to convert dynamic type from pickFileForSection to Uint8List
  Uint8List? pickedToUint8List(dynamic bytes) {
    if (bytes is Uint8List) {
      return bytes;
    } else if (bytes is List<int>) {
      return Uint8List.fromList(bytes);
    }
    return null;
  }

  Widget _buildStyledTextField({
    required TextEditingController controller,
    required String hintText,
  }) {
    return TextField(
      controller: controller,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: TextStyle(color: Colors.grey[600]),
        border: InputBorder.none,
        isDense: true,
        contentPadding: EdgeInsets.zero,
      ),
    );
  }

  Widget _buildFilePreviewForSection(_DocumentSection section, int index) {
    if (section.uploadedFileBytes == null || section.uploadedFileName == null) {
      return Container(
        height: double.infinity, // Fill available height
        margin: const EdgeInsets.all(16.0), // Consistent margin
        decoration: BoxDecoration(
          color: _cardDark, // Consistent card background
          borderRadius: BorderRadius.circular(12.0), // Rounded corners
          border: Border.all(color: _borderColor, width: 1), // Subtle border
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.description_outlined,
                  color: _textMutedColor.withOpacity(0.5), size: 60),
              const SizedBox(height: 16),
              Text(
                'No file selected for Document ${index + 1}',
                style: TextStyle(
                    color: _textMutedColor.withOpacity(0.7), fontSize: 16),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Upload PDF, JPG, or PNG for preview.',
                style: TextStyle(
                    color: _textMutedColor.withOpacity(0.5), fontSize: 13),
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
          border:
              Border.all(color: _accentBlue, width: 2), // Blue border for PDFs
          borderRadius: BorderRadius.circular(12.0),
          boxShadow: [
            BoxShadow(
              color: _accentBlue.withOpacity(0.2),
              blurRadius: 10,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius:
              BorderRadius.circular(10.0), // Match container border radius
          child: Stack(
            children: [
              SfPdfViewer.memory(
                section.uploadedFileBytes!,
                controller: sectionPdfController,
                scrollDirection: PdfScrollDirection.horizontal,
                pageLayoutMode: PdfPageLayoutMode.single,
                onPageChanged: (details) {
                  setState(() {});
                },
                onDocumentLoaded: (details) {
                  setState(() {});
                },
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
                            color: Colors.black.withOpacity(0.4),
                            shape: BoxShape.circle,
                          ),
                          child: IconButton(
                            icon: const Icon(Icons.arrow_back_ios_new_rounded,
                                color: _textColor, size: 20),
                            onPressed: (sectionPdfController != null &&
                                    sectionPdfController.pageNumber > 1)
                                ? () {
                                    sectionPdfController.previousPage();
                                  }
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
                            icon: const Icon(Icons.arrow_forward_ios_rounded,
                                color: _textColor, size: 20),
                            onPressed: (sectionPdfController != null &&
                                    sectionPdfController.pageCount > 0 &&
                                    sectionPdfController.pageNumber <
                                        sectionPdfController.pageCount)
                                ? () {
                                    sectionPdfController.nextPage();
                                  }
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
                bottom: 12,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.7),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      sectionPdfController != null &&
                              sectionPdfController.pageCount > 0
                          ? '${sectionPdfController.pageNumber} / ${sectionPdfController.pageCount}'
                          : 'Loading...',
                      style: const TextStyle(
                          color: _textColor,
                          fontSize: 13,
                          fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } else if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'tiff']
        .contains(fileExtension)) {
      return Container(
        margin: const EdgeInsets.all(16.0),
        decoration: BoxDecoration(
          border: Border.all(
              color: _accentGreen, width: 2), // Green border for images
          borderRadius: BorderRadius.circular(12.0),
          boxShadow: [
            BoxShadow(
              color: _accentGreen.withOpacity(0.2),
              blurRadius: 10,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10.0),
          child: Image.memory(
            section.uploadedFileBytes!,
            fit: BoxFit.contain, // Use contain to show entire image
            errorBuilder: (context, error, stackTrace) {
              return Center(
                child: Text(
                  'Could not load image: $error',
                  style: TextStyle(color: _errorRed, fontSize: 14),
                  textAlign: TextAlign.center,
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
          color: _cardDark,
          borderRadius: BorderRadius.circular(12.0),
          border: Border.all(
              color: _errorRed, width: 1), // Red border for unsupported types
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.warning_amber_rounded, color: _errorRed, size: 60),
                const SizedBox(height: 16),
                Text(
                  'Unsupported File Type: "${section.uploadedFileName}"',
                  style: TextStyle(
                      color: _errorRed,
                      fontSize: 16,
                      fontWeight: FontWeight.w500),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'Please upload a PDF, JPG, or PNG file for preview.',
                  style: TextStyle(
                      color: _textMutedColor.withOpacity(0.5), fontSize: 13),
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
    final chatProvider = Provider.of<ChatProvider>(context);

    return Scaffold(
      backgroundColor: _primaryDark,
      appBar: AppBar(
        backgroundColor: _primaryDark, // Consistent app bar background
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.menu_rounded, color: _textColor, size: 28),
          onPressed: () {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Navigation coming soon!')),
            );
          },
        ),
        title: const Text(
          'DOCUMENT UPLOAD', // More professional title
          style: TextStyle(
            color: _textColor,
            fontWeight: FontWeight.w700,
            fontSize: 24,
            letterSpacing: 1.0,
          ),
        ),
        centerTitle: true, // Align left
      ),
      body: Column(
        children: [
          // Document Input Sections (Horizontal Scroll)
          Container(
            margin: const EdgeInsets.symmetric(
                horizontal: 3.0, vertical: 0.0), // Consistent margin
            padding: const EdgeInsets.all(4.0), // Consistent padding
            decoration: BoxDecoration(
              color: _cardDark,
              borderRadius: BorderRadius.circular(12.0),
              border: Border.all(
                  color: const Color.fromARGB(255, 255, 255, 255), width: 1.0),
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
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(
                      maxHeight: 230), // Increased max height for inputs
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    controller: _documentInputScrollController,
                    child: Row(
                      crossAxisAlignment:
                          CrossAxisAlignment.start, // Align top of sections
                      children: [
                        for (var entry in _documentSections.asMap().entries)
                          _buildDocumentSection(
                              entry.value, chatProvider, entry.key),
                      ],
                    ),
                  ),
                ),

                // Buttons for Add Document and Send
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (_documentSections.length < 2)
                      Container(
                        width: 120, // Slightly wider button
                        height: 38, // Taller button
                        decoration: BoxDecoration(
                          border: Border.all(color: _borderColor, width: 1.0),
                          color: const Color.fromARGB(255, 255, 255, 255),
                          borderRadius: BorderRadius.circular(24.0),
                          boxShadow: [
                            BoxShadow(
                              color: _accentBlue.withOpacity(0.4),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ], // More rounded
                        ),
                        child: TextButton.icon(
                          onPressed: _addDocumentSection,
                          icon: const Icon(Icons.add_circle_outline_rounded,
                              color: Color.fromARGB(255, 0, 0, 0), size: 24),
                          label: const Text(
                            'Add Doc',
                            style: TextStyle(
                                color: Color.fromARGB(255, 0, 0, 0),
                                fontSize: 16),
                          ),
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero, // Remove default padding
                          ),
                        ),
                      ),
                    Container(
                      width: 100, // Wider send button
                      height: 38, // Taller send button
                      decoration: BoxDecoration(
                        color: const Color.fromARGB(255, 255, 255, 255),
                        borderRadius: BorderRadius.circular(24.0), // Pill shape
                        boxShadow: [
                          BoxShadow(
                            color: _accentBlue.withOpacity(0.4),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: TextButton(
                        onPressed: chatProvider.isLoading
                            ? null
                            : () => _sendDocumentContext(chatProvider),
                        child: chatProvider.isLoading
                            ? const SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(
                                    color: Color.fromARGB(255, 255, 255, 255),
                                    strokeWidth: 2.5),
                              )
                            : const Text(
                                'Send', // More descriptive
                                style: TextStyle(
                                    color: Color.fromARGB(255, 0, 0, 0),
                                    fontSize: 17,
                                    fontWeight: FontWeight.w600),
                              ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(
              height: 16), // Space between input and preview sections

          // File Preview Area (Tabbed for multiple documents)
          Expanded(
            child: Column(
              children: [
                if (_documentSections.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.symmetric(
                        horizontal: 16.0), // Match other margins
                    decoration: BoxDecoration(
                      color: _cardDark,
                      borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(
                              12.0)), // Only top corners rounded
                      border: Border(
                        // Custom border to only have top and sides
                        top: BorderSide(color: _borderColor, width: 1.0),
                        left: BorderSide(color: _borderColor, width: 1.0),
                        right: BorderSide(color: _borderColor, width: 1.0),
                        bottom: BorderSide
                            .none, // No bottom border here as it's part of the TabBarView container
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.3),
                          spreadRadius: 2,
                          blurRadius: 10,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: TabBar(
                      controller: _tabController,
                      labelColor: _textColor,
                      unselectedLabelColor: _textMutedColor,
                      indicatorColor: _accentBlue, // Accent blue indicator
                      indicatorSize: TabBarIndicatorSize.tab,
                      indicatorWeight: 3.0,
                      labelStyle: const TextStyle(
                          fontWeight: FontWeight.w600), // Bolder tab labels
                      unselectedLabelStyle:
                          const TextStyle(fontWeight: FontWeight.w400),
                      tabs: List.generate(
                        _documentSections.length,
                        (index) {
                          _DocumentSection section = _documentSections[index];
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
                    // Wrap TabBarView in a container for consistent styling
                    margin: const EdgeInsets.fromLTRB(16.0, 0, 16.0,
                        16.0), // Match horizontal margin, add bottom
                    decoration: BoxDecoration(
                      color: _cardDark, // Preview area background
                      borderRadius: const BorderRadius.vertical(
                          bottom: Radius.circular(
                              12.0)), // Only bottom corners rounded
                      border: Border(
                        // Custom border to only have bottom and sides
                        top: BorderSide.none, // No top border here
                        left: BorderSide(color: _borderColor, width: 1.0),
                        right: BorderSide(color: _borderColor, width: 1.0),
                        bottom: BorderSide(color: _borderColor, width: 1.0),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.3),
                          spreadRadius: 2,
                          blurRadius: 10,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: TabBarView(
                      controller: _tabController,
                      children: _documentSections.map((section) {
                        int index = _documentSections.indexOf(section);
                        return _buildFilePreviewForSection(section, index);
                      }).toList(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
