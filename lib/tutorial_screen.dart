// lib/tutorial_screen.dart

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:math' as math; // for math.min

/// A utility class to manage the persistent state of the tutorial.
/// We embed this here for simplicity, but it logically belongs in a service file.
class TutorialService {
  static const String _kKey = 'tutorial_shown';

  /// Checks if the user has completed the tutorial before.
  static Future<bool> hasTutorialBeenShown() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kKey) ?? false;
  }

  /// Sets the flag to indicate the tutorial has been completed.
  static Future<void> setTutorialShown() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kKey, true);
  }
}

/// The main tutorial screen presented on first launch.
class AppTutorialScreen extends StatefulWidget {
  const AppTutorialScreen({super.key});

  @override
  State<AppTutorialScreen> createState() => _AppTutorialScreenState();
}

class _AppTutorialScreenState extends State<AppTutorialScreen> {
  // === Style aligned with the rest of the app ===
  static const Color _bg = Colors.black;
  static const Color _card = Color(0xFF1F1F1F);
  static const Color _text = Colors.white;
  static const Color _accentGreen = Color(0xFF00C853);
  static const Color _accentBlue = Color(0xFF2196F3);

  final PageController _pageController = PageController();
  int _currentPage = 0;

  // Tutorial pages content
  final List<Map<String, dynamic>> _pages = [
    {
      'icon': Icons.cloud_upload_rounded,
      'title': '1. Upload Screen',
      'body':
          'This is your starting point. Use this screen to upload PDFs. Provide specific text details (pages, comments) before submitting your initial query.',
    },
    {
      'icon': Icons.forum_rounded,
      'title': '2. Chat Screen',
      'body':
          'Your multi-turn conversation hub. Responses are shown in the top viewer, and your user history is in the console below. Use the menu (☰) to the top left to manage or start new conversation plans.',
    },
    {
      'icon': Icons.calculate_rounded,
      'title': '3. Calculator Screen',
      'body':
          'A dedicated tool for rapid estimation. Quickly calculate the volume and weight of concrete needed for slabs, columns, curbs, and stairs. Results automatically factor in waste allowance and material density.',
    },
    {
      'icon': Icons.bar_chart_rounded,
      'title': '4. Usage & Plans',
      'body':
          'Track your progress and limits. View your remaining usage for messages and file uploads for the current billing cycle. This screen is also where you can view and upgrade your subscription plan.',
    },
    {
      'icon': Icons.check_circle_rounded,
      'title': 'Ready to Go!',
      'body':
          "That's the basic tour! You're all set to begin. Tap 'Start App' to enter the application.",
      'isFinal': true,
    },
  ];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _onPageChanged(int index) {
    setState(() {
      _currentPage = index;
    });
  }

  void _nextPage() {
    if (_currentPage < _pages.length - 1) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    } else {
      _finishTutorial();
    }
  }

  void _finishTutorial() async {
    // 1. Set the persistent flag
    await TutorialService.setTutorialShown();
    // 2. Pop the tutorial screen and go to the main app
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Ensure we take up the full screen
    final size = MediaQuery.of(context).size;
    final double maxContentWidth = math.min(size.width, 600.0);

    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Center(
          child: SizedBox(
            width: maxContentWidth,
            child: Column(
              children: [
                Expanded(
                  child: PageView.builder(
                    controller: _pageController,
                    itemCount: _pages.length,
                    onPageChanged: _onPageChanged,
                    itemBuilder: (context, index) {
                      return _buildTutorialPage(_pages[index]);
                    },
                  ),
                ),
                _buildDotIndicator(),
                _buildActionButton(),
                SizedBox(height: 20 + MediaQuery.of(context).padding.bottom),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTutorialPage(Map<String, dynamic> page) {
    return Padding(
      padding: const EdgeInsets.all(32.0),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            page['icon'] as IconData,
            color: page['isFinal'] == true ? _accentGreen : _accentBlue,
            size: 80,
          ),
          const SizedBox(height: 30),
          Text(
            page['title'] as String,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _text,
              fontSize: 30,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: _card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white12, width: 1),
            ),
            child: Text(
              page['body'] as String,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 16,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDotIndicator() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(_pages.length, (index) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          margin: const EdgeInsets.symmetric(horizontal: 4.0),
          height: 8.0,
          width: _currentPage == index ? 24.0 : 8.0,
          decoration: BoxDecoration(
            color: _currentPage == index ? _accentGreen : Colors.white24,
            borderRadius: BorderRadius.circular(4),
          ),
        );
      }),
    );
  }

  Widget _buildActionButton() {
    final isFinalPage = _currentPage == _pages.length - 1;
    return Padding(
      padding: const EdgeInsets.only(top: 30.0, left: 32, right: 32),
      child: SizedBox(
        height: 55,
        width: double.infinity,
        child: ElevatedButton(
          onPressed: _nextPage,
          style: ElevatedButton.styleFrom(
            backgroundColor: _accentGreen,
            foregroundColor: _bg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            elevation: 8,
          ),
          child: Text(
            isFinalPage ? 'Start App' : 'Next',
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
        ),
      ),
    );
  }
}