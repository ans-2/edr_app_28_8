// lib/screens/home_screen.dart

import 'package:flutter/material.dart';
import 'package:curved_navigation_bar/curved_navigation_bar.dart';

import 'package:edr_app/screens/upload_screen.dart';
import 'package:edr_app/screens/chat_screen.dart';
import 'package:edr_app/screens/usage_screen.dart';
import 'package:edr_app/screens/profile_screen.dart';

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
  static const Color _barColor = Color(0xFF1F1F1F);            // dark grey pill
  static const Color _bumpColor = Colors.white;                // selected bump
  static const Color _iconUnselected = Colors.white70;         // icons on dark
  static const Color _iconSelected = Colors.black;             // icon on white

  final GlobalKey<CurvedNavigationBarState> _bottomNavKey =
      GlobalKey<CurvedNavigationBarState>();

  @override
  Widget build(BuildContext context) {
    // Build icons with dynamic colors so the selected one is black on white.
    List<Widget> _navItems(int selected) => <Widget>[
          Icon(Icons.cloud_upload, size: 30, color: selected == 0 ? const Color.fromARGB(255, 255, 255, 255) : const Color.fromARGB(179, 255, 255, 255)),
          Icon(Icons.forum,        size: 30, color: selected == 1 ? const Color.fromARGB(255, 255, 255, 255) : const Color.fromARGB(179, 255, 255, 255)),
          Icon(Icons.bar_chart,    size: 30, color: selected == 2 ? const Color.fromARGB(255, 255, 255, 255) : const Color.fromARGB(179, 255, 255, 255)),
          Icon(Icons.person,       size: 30, color: selected == 3 ? const Color.fromARGB(255, 255, 255, 255) : const Color.fromARGB(179, 255, 255, 255)),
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
      const UsageScreen(),
      const ProfileScreen(),
    ];

    return Scaffold(
      extendBody: true, // lets the bar float nicely over the black bg
      backgroundColor: _screenBackdrop,
      body: IndexedStack(index: _selectedIndex, children: pages),
      bottomNavigationBar: CurvedNavigationBar(
        key: _bottomNavKey,
        index: _selectedIndex,
        height: 65.0,
        items: _navItems(_selectedIndex),
        color: Colors.white.withOpacity(0.1),                     // dark pill color
        buttonBackgroundColor: Colors.white.withOpacity(0.00),    // white bump
        backgroundColor: _screenBackdrop,     // full black behind
        animationCurve: Curves.easeInOut,
        animationDuration: const Duration(milliseconds: 400),
        onTap: (index) => setState(() => _selectedIndex = index),
      ),
    );
  }
}