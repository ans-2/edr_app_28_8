// lib/screens/home_screen.dart

import 'package:flutter/material.dart';
import 'package:curved_navigation_bar/curved_navigation_bar.dart';

import 'package:edr_app/screens/upload_screen.dart';
import 'package:edr_app/screens/chat_screen.dart';
import 'package:edr_app/screens/usage_screen.dart';
import 'package:edr_app/screens/profile_screen.dart';
import 'package:edr_app/screens/calculator_screen.dart'; // ← NEW

/// Main scaffold with a curved bottom navigation bar that matches the app's
/// black/white look (dark bar, white bump, black selected icon, white others).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedIndex = 0;

  // Palette to match your screenshot
  static const Color _screenBackdrop = Colors.black;           // page background

  final GlobalKey<CurvedNavigationBarState> _bottomNavKey =
      GlobalKey<CurvedNavigationBarState>();

  @override
  Widget build(BuildContext context) {
    // Build icons with dynamic colors so the selected one is highlighted.
    List<Widget> _navItems(int selected) => <Widget>[
          Icon(Icons.cloud_upload, size: 30, color: selected == 0 ? Colors.white : Colors.white70),
          Icon(Icons.forum,        size: 30, color: selected == 1 ? Colors.white : Colors.white70),
          Icon(Icons.calculate,    size: 30, color: selected == 2 ? Colors.white : Colors.white70), // ← NEW
          Icon(Icons.bar_chart,    size: 30, color: selected == 3 ? Colors.white : Colors.white70),
          Icon(Icons.person,       size: 30, color: selected == 4 ? Colors.white : Colors.white70),
        ];

    // Build pages here so we can pass a callback into UploadScreen
    final pages = <Widget>[
      UploadScreen(
        onSentNavigateToChat: () {
          setState(() => _selectedIndex = 1);
          _bottomNavKey.currentState?.setPage(1); // keep nav UI in sync
        },
      ),
      const ChatScreen(),
      const CalculatorScreen(), // ← NEW (center)
      const UsageScreen(),
      const ProfileScreen(),
    ];

    return Scaffold(
      extendBody: true,
      backgroundColor: _screenBackdrop,
      body: IndexedStack(index: _selectedIndex, children: pages),
      bottomNavigationBar: CurvedNavigationBar(
        key: _bottomNavKey,
        index: _selectedIndex,
        height: 65.0,
        items: _navItems(_selectedIndex),
        color: Colors.white.withOpacity(0.1),
        buttonBackgroundColor: Colors.white.withOpacity(0.00),
        backgroundColor: _screenBackdrop,
        animationCurve: Curves.easeInOut,
        animationDuration: const Duration(milliseconds: 400),
        onTap: (index) => setState(() => _selectedIndex = index),
      ),
    );
  }
}