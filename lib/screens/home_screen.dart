// lib/screens/home_screen.dart

import 'package:flutter/material.dart';
import 'package:edr_app/screens/upload_screen.dart';
import 'package:edr_app/screens/chat_screen.dart';
import 'package:edr_app/screens/usage_screen.dart';
import 'package:edr_app/screens/profile_screen.dart';

/// The main scaffold for the application, providing a bottom navigation bar.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedIndex = 0;

  // Define color constants for the navigation bar, keeping your original colors
  static const Color _navBarBackground = Color(0xFF1F1F1F);
  static const Color _navBarSelectedItem = Colors.white; // Keeping white as this was your last direct instruction on color
  static const Color _navBarUnselectedItem = Color(0xFF808080);

  // Keep these as static const to ensure the same widget instances are reused
  // by IndexedStack, allowing it to correctly preserve their states.
  static const List<Widget> _widgetOptions = <Widget>[
    UploadScreen(),
    ChatScreen(),
    UsageScreen(),
    ProfileScreen(),
  ];

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: _widgetOptions,
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: _navBarBackground,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.5),
              spreadRadius: 0,
              blurRadius: 10,
              offset: const Offset(0, -3),
            ),
          ],
        ),
        child: BottomNavigationBar(
          items: const <BottomNavigationBarItem>[
            BottomNavigationBarItem(
              icon: Icon(Icons.cloud_upload), // Changed from Icons.upload_file to a solid cloud upload
              label: 'Upload',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.forum), // Changed from Icons.chat_bubble_outline to a solid forum icon
              label: 'Chat',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.bar_chart), // Changed from Icons.analytics_outlined to a solid bar chart icon
              label: 'Usage',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.person), // Changed from Icons.person_outline to a solid person icon
              label: 'Profile',
            ),
          ],
          currentIndex: _selectedIndex,
          selectedItemColor: _navBarSelectedItem,
          unselectedItemColor: _navBarUnselectedItem,
          onTap: _onItemTapped,
          backgroundColor: _navBarBackground, // Using the defined background color
          elevation: 0,
          type: BottomNavigationBarType.fixed,
          // Keeping previous label styles as you only asked to change icons
          selectedLabelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w400, fontSize: 12),
        ),
      ),
    );
  }
}