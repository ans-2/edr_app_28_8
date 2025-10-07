// lib/screens/home_screen.dart

import 'package:flutter/material.dart';
// removed: curved_navigation_bar
import 'package:edr_app/screens/upload_screen.dart';
import 'package:edr_app/screens/chat_screen.dart';
import 'package:edr_app/screens/usage_screen.dart';
import 'package:edr_app/screens/profile_screen.dart';
import 'package:edr_app/screens/calculator_screen.dart'; // ← NEW

/// Main scaffold with a professional, minimal bottom navigation bar.
/// Uses PageView + BottomNavigationBar for smooth, native slide transitions.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedIndex = 0;
  late final PageController _pageController;

  static const Color _screenBackdrop = Colors.black;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _selectedIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      UploadScreen(
        onSentNavigateToChat: () {
          setState(() => _selectedIndex = 1);
          _pageController.animateToPage(
            1,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
          );
        },
      ),
      const ChatScreen(),
      const CalculatorScreen(),
      const UsageScreen(),
      const ProfileScreen(),
    ];

    return Scaffold(
      backgroundColor: _screenBackdrop,
      // Swipe left/right between tabs:
      body: PageView(
        controller: _pageController,
        physics: const PageScrollPhysics(),
        allowImplicitScrolling: true,
        onPageChanged: (index) => setState(() => _selectedIndex = index),
        children: pages,
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: _screenBackdrop,
          border: Border(
            top: BorderSide(
              color: Color.fromRGBO(255, 255, 255, 0.12), // subtle divider
              width: 1,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: BottomNavigationBar(
            currentIndex: _selectedIndex,
            onTap: (index) {
              setState(() => _selectedIndex = index);
              _pageController.animateToPage(
                index,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
              );
            },
            backgroundColor: Colors.transparent,
            type: BottomNavigationBarType.fixed,
            selectedItemColor: Colors.white,
            unselectedItemColor: Colors.white70,
            showSelectedLabels: true,
            showUnselectedLabels: false,
            items: const [
              BottomNavigationBarItem(
                icon: Icon(Icons.cloud_upload),
                label: 'Upload',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.forum),
                label: 'Chat',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.calculate),
                label: 'Calc',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.bar_chart),
                label: 'Usage',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.person),
                label: 'Profile',
              ),
            ],
          ),
        ),
      ),
    );
  }
}