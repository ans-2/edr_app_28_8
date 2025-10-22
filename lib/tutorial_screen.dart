import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:math' as math;
import 'dart:ui' as ui show ImageFilter;

/// THEME
const Color kBg = Color(0xFF0E1116);
const Color kSurface = Color(0xFF151A21);
const Color kText = Colors.white;
const Color kPrimary = Color(0xFF22D3EE);
const Color kSuccess = Color(0xFF10B981);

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

  Future<void> _finish() async {
    await TutorialService.setTutorialShown();
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _confirmAndFinish() async {
    // If already accepted, skip the dialog.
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
        duration: const Duration(milliseconds: 340),
        curve: Curves.easeOutCubic,
      );
    } else {
      // On the last slide, require acceptance first.
      _confirmAndFinish();
    }
  }

  void _back() {
    HapticFeedback.selectionClick();
    if (_index > 0) {
      _controller.previousPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<bool> _showDisclaimerDialog() async {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false, // must tap "I Agree"
          builder: (ctx) {
            return WillPopScope(
              onWillPop: () async => false, // block system back
              child: AlertDialog(
                backgroundColor: kSurface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: Colors.white.withOpacity(0.14), width: 1),
                ),
                title: const Text(
                  'Important: Use as a Guide Only',
                  style: TextStyle(color: kText, fontWeight: FontWeight.w800),
                ),
                content: SingleChildScrollView(
                  child: Text(
                    "Welcome to ConcretePlans. This tool is designed to provide fast, budget-level estimates for planning and verification.\n\n"
                    "The app's calculations (85-95% accurate) MUST be independently verified against your project plans by a qualified professional before ordering materials or performing work.\n\n"
                    "The developer assumes no liability for errors, omissions, or financial losses resulting from the use of this software. By clicking 'Agree,' you accept full responsibility for verifying all calculations.",
                    style: const TextStyle(color: Colors.white70, height: 1.35),
                  ),
                ),
                actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                actions: [
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kSuccess,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        textStyle: const TextStyle(fontWeight: FontWeight.w900),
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
    final topInset = padding.top;

    // Let images extend behind the bottom bar; we'll give them a small bottom padding inside the slide.
    final barHeight = 66.0 + bottomInset;
    final reservedBottom = 0.0;

    final progress = (_index + 1) / _slides.length;

    return Scaffold(
      backgroundColor: kBg,
      body: Stack(
        children: [
          // Base gradient
          Positioned.fill(
            child: const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF0F141B), Color(0xFF0C1016), Color(0xFF0A0D12)],
                ),
              ),
            ),
          ),

          // Pages
          Padding(
            padding: EdgeInsets.only(top: topInset + 6, bottom: reservedBottom),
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

          // Page dots (centered above bottom bar)
          Positioned(
            left: 0,
            right: 0,
            bottom: barHeight + 10,
            child: IgnorePointer(
              child: Center(
                child: _PageDots(
                  count: _slides.length,
                  index: _index,
                ),
              ),
            ),
          ),

          // Bottom action bar (overlays content)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ClipRRect(
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                child: Container(
                  height: barHeight,
                  decoration: BoxDecoration(
                    color: kSurface.withOpacity(0.9),
                    border: Border(
                      top: BorderSide(color: Colors.white.withOpacity(0.08)),
                    ),
                  ),
                  padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + bottomInset),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: _index == 0 ? null : _back,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                        child: Text(
                          'Back',
                          style: TextStyle(
                            color: _index == 0 ? Colors.white.withOpacity(0.45) : Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Center(
                          child: Text(
                            'Step ${_index + 1} of ${_slides.length}',
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.75),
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
                          label: Text(_index == _slides.length - 1 ? 'Start App' : 'Next'),
                          style: ElevatedButton.styleFrom(
                            foregroundColor: Colors.black,
                            backgroundColor: _index == _slides.length - 1 ? kSuccess : kPrimary,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            textStyle: const TextStyle(fontWeight: FontWeight.w900),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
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

/// HERO slide (supports image OR a clean final state with no image)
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
    final padding = MediaQuery.of(context).padding;
    return LayoutBuilder(builder: (context, constraints) {
      // Make the heading + image feel closer and give more vertical room to the image.
      const double headHeight = -20; // tighter to free up more space
      const double bottomSafe = 0; // allow content to extend fully

      // Available height (kept for clarity)
      final double imageAreaH = math.max(140, constraints.maxHeight - headHeight - bottomSafe);

      // If we have an image, use the previous edge-fill style
      if (imagePath != null) {
        return Stack(
          children: [
            // Edge fill (lower blur + vignette for focus)
            Positioned.fill(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                    child: Image.asset(
                      imagePath!,
                      fit: BoxFit.cover,
                      alignment: Alignment.center,
                    ),
                  ),
                  // Vignette
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0.0, 0.2),
                        radius: 1.2,
                        colors: [
                          Colors.black.withOpacity(0.65),
                          Colors.black.withOpacity(0.90),
                        ],
                        stops: const [0.0, 1.0],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Heading pill
            Positioned(
              left: alignRight ? null : 10,
              right: alignRight ? 16 : null,
              top: math.max(0, padding.top - 2),
              child: _HeadingRow(
                icon: icon,
                title: title,
                subtitle: subtitle,
                tileSize: 51,
                iconSize: 27,
                fontSize: 24,
              ),
            ),

            // Foreground image: edge-to-edge, as big as possible, no cropping
            Positioned.fill(
              top: headHeight - 12,
              bottom: 0,
              child: SizedBox.expand(
                child: Image.asset(
                  imagePath!,
                  fit: BoxFit.contain,
                  alignment: Alignment.center,
                  filterQuality: FilterQuality.high,
                ),
              ),
            ),
          ],
        );
      }

      // No image: clean celebratory final slide
      return Stack(
        children: [
          // Soft spotlight background
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.25),
                  radius: 1.0,
                  colors: [
                    kPrimary.withOpacity(0.12),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 1.0],
                ),
              ),
            ),
          ),
          // Heading pill
          Positioned(
            left: alignRight ? null : 10,
            right: alignRight ? 16 : null,
            top: math.max(0, padding.top - 2),
            child: _HeadingRow(
              icon: icon,
              title: title,
              subtitle: subtitle,
              tileSize: 51,
              iconSize: 27,
              fontSize: 24,
            ),
          ),
          // Center card with check ring
          Positioned.fill(
            top: headHeight,
            bottom: 0,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.04),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white.withOpacity(0.10)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.45),
                        blurRadius: 22,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SuccessMark(),
                      const SizedBox(height: 14),
                      Text(
                        'All set!',
                        style: TextStyle(
                          color: kText,
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'You can start exploring features right away.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.75),
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    });
  }
}

/// Heading row (icon tile + bold title) with a higher-contrast pill + optional subtitle.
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
      padding: const EdgeInsets.only(right: 12, left: 6, top: 6, bottom: 6),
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
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.75),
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

/// Page indicator dots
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
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          height: 8,
          width: active ? 22 : 8,
          decoration: BoxDecoration(
            color: active ? kPrimary : Colors.white.withOpacity(0.22),
            borderRadius: BorderRadius.circular(99),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: kPrimary.withOpacity(0.35),
                      blurRadius: 12,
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
  @override
  State<_SuccessMark> createState() => _SuccessMarkState();
}

class _SuccessMarkState extends State<_SuccessMark> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..forward();
  late final Animation<double> _scale = CurvedAnimation(parent: _c, curve: Curves.easeOutBack);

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
            child: Icon(Icons.check_rounded, color: kSuccess, size: 44),
          ),
        ],
      ),
    );
  }
}