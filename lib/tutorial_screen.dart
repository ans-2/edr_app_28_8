// lib/tutorial_screen.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:math' as math;
import 'package:url_launcher/url_launcher.dart';

/// THEME — match app screens (Upload/Usage)
const Color kBg = Color(0xFF1A1A1A);
const Color kCard = Color(0xFF1F1F1F);
const Color kText = Colors.white;
const Color kTextMuted = Colors.white70;
const Color kPrimary = Colors.blueAccent; // matches Material theme secondary
const Color kSuccess = Color(0xFF10B981);
const Color kBorder = Colors.white;
const double kRadius = 12.0;

/// Policy links (for Apple review)
const String kPrivacyUrl = 'https://concreteplans.github.io/Privacy-Policy/';
const String kTermsUrl =
    'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/';

/// Persist tutorial completion (optional)
class TutorialService {
  static const String _kKey = 'tutorial_shown';
  static const String _kDisclaimerKey = 'disclaimer_accepted';

  /// Only considered "shown" if the disclaimer has also been accepted.
  static Future<bool> hasTutorialBeenShown() async {
    final prefs = await SharedPreferences.getInstance();
    final shown = prefs.getBool(_kKey) ?? false;
    final accepted = prefs.getBool(_kDisclaimerKey) ?? false;
    return shown && accepted;
  }

  static Future<void> setTutorialShown() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kKey, true);
  }

  static Future<bool> hasAcceptedDisclaimer() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kDisclaimerKey) ?? false;
  }

  static Future<void> setDisclaimerAccepted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDisclaimerKey, true);
  }
}

class AppTutorialScreen extends StatefulWidget {
  const AppTutorialScreen({super.key});
  @override
  State<AppTutorialScreen> createState() => _AppTutorialScreenState();
}

class _AppTutorialScreenState extends State<AppTutorialScreen> {
  final PageController _controller = PageController();
  int _index = 0;

  // ⬇️ Slides (last slide has NO image on purpose)
  final List<_Slide> _slides = const [
    _Slide(
      id: 'upload',
      title: '1. Upload',
      subtitle: 'Bring PDFs.',
      icon: Icons.cloud_upload_rounded,
      image: 'assets/images/upload_screen.png',
      hero: true,
    ),
    _Slide(
      id: 'chat',
      title: '2. Chat',
      subtitle: 'Ask questions.',
      icon: Icons.forum_rounded,
      image: 'assets/images/chat_screen.png',
      hero: true,
    ),
    _Slide(
      id: 'calc',
      title: '3. Calculator',
      subtitle: 'Math & units, built-in.',
      icon: Icons.calculate_rounded,
      image: 'assets/images/calculator_screen.png',
      hero: true,
    ),
    _Slide(
      id: 'usage',
      title: '4. Usage & Plans',
      subtitle: 'Track usage, pick a plan.',
      icon: Icons.bar_chart_rounded,
      image: 'assets/images/usage_screen.png',
      hero: true,
    ),
    _Slide(
      id: 'final',
      title: 'You’re all set',
      subtitle: 'Everything’s ready. Let’s go!',
      icon: Icons.rocket_launch_rounded,
      image: null, // ✅ no image on the last slide
      hero: true,
      isFinal: true,
    ),
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _confirmAndFinish() async {
    final alreadyAccepted = await TutorialService.hasAcceptedDisclaimer();
    if (!alreadyAccepted) {
      final agreed = await _showDisclaimerDialog();
      if (agreed != true) return; // hard block until user agrees
      await TutorialService.setDisclaimerAccepted();
    }
    await TutorialService.setTutorialShown();
    if (mounted) Navigator.of(context).pop(true);
  }

  void _next() {
    HapticFeedback.selectionClick();
    if (_index < _slides.length - 1) {
      _controller.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    } else {
      _confirmAndFinish();
    }
  }

  void _back() {
    HapticFeedback.selectionClick();
    if (_index > 0) {
      _controller.previousPage(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _openUrl(String url) async {
    try {
      final uri = Uri.parse(url);
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<bool> _showDisclaimerDialog() async {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false, // must tap "I Agree"
          builder: (ctx) {
            return WillPopScope(
              onWillPop: () async => false, // block system back
              child: AlertDialog(
                backgroundColor: kCard,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(kRadius),
                  side: const BorderSide(color: kBorder, width: 1),
                ),
                title: const Text(
                  'Important: Use as a Guide Only',
                  style: TextStyle(color: kText, fontWeight: FontWeight.w800),
                ),
                content: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "Welcome to ConcretePlans. This tool is designed to provide fast, budget-level estimates for planning and verification.\n\n"
                        "The app's calculations (85-95% accurate) MUST be independently verified against your project plans by a qualified professional before ordering materials or performing work.\n\n"
                        "The developer assumes no liability for errors, omissions, or financial losses resulting from the use of this software. By clicking 'Agree', you accept full responsibility for verifying all calculations, also to our terms of service and privacy policy.",
                        style: TextStyle(color: kTextMuted, height: 1.35),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        children: [
                          OutlinedButton(
                            onPressed: () => _openUrl(kPrivacyUrl),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: kBorder),
                              foregroundColor: kText,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            child: const Text('Privacy Policy'),
                          ),
                          OutlinedButton(
                            onPressed: () => _openUrl(kTermsUrl),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: kBorder),
                              foregroundColor: kText,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            child: const Text('Terms of Use'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                actions: [
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        textStyle:
                            const TextStyle(fontWeight: FontWeight.w900),
                      ),
                      child: const Text('I Agree'),
                    ),
                  ),
                ],
              ),
            );
          },
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.of(context).padding;
    final bottomInset = padding.bottom;

    final barHeight = 66.0 + bottomInset;

    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Column(
          children: [
            // Top heading — match other screens
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                children: const [
                  Icon(Icons.menu_book_outlined, color: kText),
                  SizedBox(width: 10),
                  Text(
                    'Welcome',
                    style: TextStyle(
                      color: kText,
                      fontWeight: FontWeight.w700,
                      fontSize: 24,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),

            // Slides
            Expanded(
              child: PageView.builder(
                controller: _controller,
                physics: const BouncingScrollPhysics(),
                itemCount: _slides.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (context, i) {
                  final s = _slides[i];
                  return _HeroSlide(
                    title: s.title,
                    subtitle: s.subtitle,
                    icon: s.icon,
                    imagePath: s.image, // may be null on final
                    alignRight: false,
                    isFinal: s.isFinal,
                  );
                },
              ),
            ),

            // Page dots + bottom actions (card-like bar)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Center(
                child: _PageDots(count: _slides.length, index: _index),
              ),
            ),
            Container(
              height: barHeight,
              decoration: BoxDecoration(
                color: kCard,
                border: const Border(
                  top: BorderSide(color: kBorder, width: 1),
                ),
              ),
              padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + bottomInset),
              child: Row(
                children: [
                  OutlinedButton(
                    onPressed: _index == 0 ? null : _back,
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                        color: _index == 0
                            ? Colors.white24
                            : kBorder,
                      ),
                      foregroundColor:
                          _index == 0 ? Colors.white38 : kText,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                    child: const Text(
                      'Back',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Center(
                      child: Text(
                        'Step ${_index + 1} of ${_slides.length}',
                        style: const TextStyle(
                          color: kTextMuted,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    height: 44,
                    child: ElevatedButton.icon(
                      onPressed: _next,
                      icon: Icon(
                        _index == _slides.length - 1
                            ? Icons.check_rounded
                            : Icons.arrow_forward_rounded,
                        size: 20,
                      ),
                      label: Text(
                          _index == _slides.length - 1
                              ? 'Start App'
                              : 'Next'),
                      style: ElevatedButton.styleFrom(
                        foregroundColor: Colors.black,
                        backgroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16),
                        textStyle:
                            const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// DATA
class _Slide {
  final String id;
  final String title;
  final String? subtitle;
  final IconData icon;
  final String? image;
  final bool hero;
  final bool isFinal;
  const _Slide({
    required this.id,
    required this.title,
    required this.icon,
    this.subtitle,
    this.image,
    this.hero = false,
    this.isFinal = false,
  });
}

/// HERO slide (card layout to match app)
class _HeroSlide extends StatelessWidget {
  final String title;
  final String? subtitle;
  final IconData icon;
  final String? imagePath; // can be null
  final bool alignRight;
  final bool isFinal;

  const _HeroSlide({
    required this.title,
    required this.icon,
    this.subtitle,
    this.imagePath,
    this.alignRight = false,
    this.isFinal = false,
  });

  @override
  Widget build(BuildContext context) {
    // Card container like Upload/Usage screens
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Container(
        padding: const EdgeInsets.all(16.0),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(kRadius),
          border: const Border.fromBorderSide(
            BorderSide(color: kBorder, width: 1.0),
          ),
          boxShadow: const [
            BoxShadow(
              color: Color.fromRGBO(0, 0, 0, 0.45),
              blurRadius: 10,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _HeadingRow(
              icon: icon,
              title: title,
              subtitle: subtitle,
              tileSize: 51,
              iconSize: 27,
              fontSize: 22,
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.20),
                    border: Border.all(color: Colors.white24, width: 1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: isFinal
                          ? const _SuccessCard()
                          : (imagePath != null
                              ? Image.asset(
                                  imagePath!,
                                  fit: BoxFit.contain,
                                  filterQuality: FilterQuality.high,
                                )
                              : const SizedBox.shrink()),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SuccessCard extends StatelessWidget {
  const _SuccessCard();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: const [
        _SuccessMark(),
        SizedBox(height: 14),
        Text(
          'All set!',
          style: TextStyle(
            color: kText,
            fontSize: 22,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.2,
          ),
        ),
        SizedBox(height: 6),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'You can start exploring features right away.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: kTextMuted,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}

/// Heading row (icon tile + bold title) with the same “pill” vibe
class _HeadingRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final double tileSize;
  final double iconSize;
  final double fontSize;

  const _HeadingRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.tileSize = 42,
    this.iconSize = 22,
    this.fontSize = 20,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding:
          const EdgeInsets.only(right: 12, left: 6, top: 6, bottom: 6),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.32),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withOpacity(0.12)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.35),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: tileSize,
            height: tileSize,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.06),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withOpacity(0.90)),
            ),
            child: Icon(icon, color: kPrimary, size: iconSize),
          ),
          const SizedBox(width: 2),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: kText,
                    fontSize: fontSize,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.2,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: kTextMuted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ]
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Page indicator dots (keep same language as rest of app)
class _PageDots extends StatelessWidget {
  final int count;
  final int index;
  const _PageDots({required this.count, required this.index});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: List.generate(count, (i) {
        final active = i == index;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          height: 8,
          width: active ? 22 : 8,
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.white.withOpacity(0.22),
            borderRadius: BorderRadius.circular(99),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: Colors.white.withOpacity(0.25),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    )
                  ]
                : null,
          ),
        );
      }),
    );
  }
}

/// Success check with glow ring (no external assets)
class _SuccessMark extends StatefulWidget {
  const _SuccessMark();

  @override
  State<_SuccessMark> createState() => _SuccessMarkState();
}

class _SuccessMarkState extends State<_SuccessMark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))
        ..forward();
  late final Animation<double> _scale =
      CurvedAnimation(parent: _c, curve: Curves.easeOutBack);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: _scale,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Glow ring
          Container(
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  kSuccess.withOpacity(0.25),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          // Solid badge
          Container(
            width: 86,
            height: 86,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.06),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withOpacity(0.20)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.35),
                  blurRadius: 14,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: const Icon(Icons.check_rounded, color: kSuccess, size: 44),
          ),
        ],
      ),
    );
  }
}