// lib/screens/home_screen.dart

import 'dart:ui';
import 'package:flutter/material.dart';

// Screens
import 'package:concreteplans/screens/upload_screen.dart';
import 'package:concreteplans/screens/chat_screen.dart';
import 'package:concreteplans/screens/usage_screen.dart';
import 'package:concreteplans/screens/profile_screen.dart';
import 'package:concreteplans/screens/calculator_screen.dart';
import 'package:concreteplans/screens/mapper_screen.dart';

// Tutorial
import 'package:concreteplans/tutorial_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const Color _screenBackdrop = Colors.black;

  late final PageController _pageController;
  int _index = 0;

  // NEW: which tab index is the Mapper tab
  static const int _mapperTabIndex = 3;

  // Tutorial state
  bool _hasCheckedTutorial = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _index);
    _checkAndShowTutorial();
  }

  Future<void> _checkAndShowTutorial() async {
    final bool shown = await TutorialService.hasTutorialBeenShown();

    if (!shown && mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute<bool>(
          builder: (context) => const AppTutorialScreen(),
          fullscreenDialog: true,
        ),
      );
    }

    if (mounted) {
      setState(() {
        _hasCheckedTutorial = true;
      });
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goTo(int i) {
    if (_index == i) return;
    setState(() => _index = i);
    _pageController.animateToPage(
      i,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasCheckedTutorial) {
      return const Scaffold(
        backgroundColor: _screenBackdrop,
        body: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }

    // Pages: Upload, Chat, Mapper, Calculator, Usage, Profile
    final pages = <Widget>[
      UploadScreen(onSentNavigateToChat: () => _goTo(1)),
      const ChatScreen(),
      const CalculatorScreen(),
      const MapperScreen(), // NEW: Mapper tab at index 2
      const UsageScreen(),
      const ProfileScreen(),
    ];

    // ↓ use viewInsets to detect the keyboard
    final mq = MediaQuery.of(context);
    final bottomInset = mq.padding.bottom;
    final bool keyboardOpen = mq.viewInsets.bottom > 0;

    // Decide scroll physics:
    // • When on Mapper tab → disable horizontal swipe (NeverScrollableScrollPhysics)
    // • Else → normal PageScrollPhysics
    final ScrollPhysics pagePhysics = (_index == _mapperTabIndex)
        ? const NeverScrollableScrollPhysics()
        : const PageScrollPhysics();

    return Scaffold(
      backgroundColor: _screenBackdrop,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          // Reserve space for the floating bar ONLY when keyboard is closed.
          Padding(
            padding: EdgeInsets.only(
              bottom: keyboardOpen
                  ? 0
                  : _FloatingIconBar.reservedSpace(bottomInset) - 25,
            ),
            child: PageView(
              controller: _pageController,
              physics: pagePhysics, // ← KEY LINE
              allowImplicitScrolling: true,
              onPageChanged: (i) => setState(() => _index = i),
              children: pages,
            ),
          ),

          // Glassy floating bottom bar
          Positioned(
            left: 10,
            right: 10,
            bottom: _FloatingIconBar.bottomOffset(bottomInset) + 15,
            child: MediaQuery.removeViewInsets(
              removeBottom: true,
              context: context,
              child: _FloatingIconBar(
                index: _index,
                onTap: _goTo,
                // 6 icons to match 6 pages
                icons: const [
                  Icons.cloud_upload_rounded,
                  Icons.forum_rounded,
                  Icons.calculate_rounded,
                  Icons.map_rounded,         // NEW: Mapper icon
                  Icons.bar_chart_rounded,
                  Icons.person_rounded,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FloatingIconBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;
  final List<IconData> icons;

  const _FloatingIconBar({
    required this.index,
    required this.onTap,
    required this.icons,
  });

  // Layout constants
  static const double _barHeight = 56;
  static const double _itemSize = 44;
  static const double _outerVMargin = 10; // space around the bar
  static const Duration _anim = Duration(milliseconds: 200);

  // How much space pages should reserve so nothing gets overlapped.
  static double reservedSpace(double bottomInset) {
    return _barHeight + _outerVMargin + (bottomInset > 0 ? 6 : 0);
  }

  // How low to place the bar.
  static double bottomOffset(double bottomInset) {
    return (bottomInset - 12).clamp(6.0, 18.0);
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          height: _barHeight,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.07),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: Colors.white.withOpacity(0.14),
              width: 1,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color.fromRGBO(0, 0, 0, 0.45),
                blurRadius: 16,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: Stack(
            children: [
              // subtle top hairline
              Positioned.fill(
                top: 0,
                child: IgnorePointer(
                  child: Container(
                    alignment: Alignment.topCenter,
                    child: Container(
                      height: 0.6,
                      margin: const EdgeInsets.symmetric(horizontal: 14),
                      color: Colors.white.withOpacity(0.10),
                    ),
                  ),
                ),
              ),

              LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final slot = width / icons.length;

                  return Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      // small active dot
                      AnimatedPositioned(
                        duration: _anim,
                        curve: Curves.easeOut,
                        left: (slot * index) + (slot / 2) - 2.5,
                        bottom: 8,
                        child: Container(
                          height: 5,
                          width: 5,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.95),
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.white.withOpacity(0.35),
                                blurRadius: 10,
                                spreadRadius: 0.8,
                              ),
                            ],
                          ),
                        ),
                      ),

                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: List.generate(icons.length, (i) {
                          final active = i == index;
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onTap(i),
                            child: Container(
                              width: slot,
                              alignment: Alignment.center,
                              child: AnimatedContainer(
                                duration: _anim,
                                curve: Curves.easeOut,
                                height: _itemSize,
                                width: _itemSize,
                                decoration: BoxDecoration(
                                  color: active
                                      ? Colors.white.withOpacity(0.08)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: active
                                        ? Colors.white.withOpacity(0.18)
                                        : Colors.white.withOpacity(0.06),
                                    width: active ? 1.1 : 1,
                                  ),
                                ),
                                child: AnimatedScale(
                                  duration: _anim,
                                  scale: active ? 1.06 : 1.0,
                                  curve: Curves.easeOut,
                                  child: Icon(
                                    icons[i],
                                    size: 24,
                                    color: active ? Colors.white : Colors.white70,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}