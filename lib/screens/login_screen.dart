// lib/screens/login_screen.dart
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:concreteplans/providers/auth_provider.dart';
import 'package:concreteplans/ui/ui_loading.dart';
import 'package:flutter/services.dart'; // Clipboard for "Copy email"
import 'package:url_launcher/url_launcher.dart'; // open external legal/support URLs
import 'package:font_awesome_flutter/font_awesome_flutter.dart'; // Social icons

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(behavior: SnackBarBehavior.floating, content: Text(msg)),
      );
  }

  Future<void> _handleGoogle() async {
    final auth = context.read<AuthProvider>();
    await auth.signInWithGoogle();
    if (auth.error != null) _toast(auth.error!);
  }

  Future<void> _handleApple() async {
    final auth = context.read<AuthProvider>();
    await auth.signInWithApple();
    if (auth.error != null) _toast(auth.error!);
  }

  // ===== Simple external URL opener (legal/support) =====
  Future<void> _openUrl(String url) async {
    try {
      final uri = Uri.parse(url);
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        _toast('Could not open: $url');
      }
    } catch (_) {
      _toast('Could not open: $url');
    }
  }

  // ===== In-app Help & Support (no external apps) =====
  Future<void> _showSupportSheet() async {
    if (!mounted) return;
    const email = 'support@concretplans.com';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (ctx) {
        final topGap = MediaQuery.of(ctx).padding.top + 12; // space from status bar
        final bottom = MediaQuery.of(ctx).viewPadding.bottom;

        return Padding(
          padding: EdgeInsets.only(top: topGap),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            child: Material(
              color: const Color(0xFF1F1F1F),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, 12 + bottom),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Drag handle
                      Container(
                        width: 42,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Help & Support',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.2,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            icon: const Icon(Icons.close_rounded, color: Colors.white70),
                            onPressed: () => Navigator.of(ctx).maybePop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFF171717),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white, width: 1),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.35),
                              blurRadius: 10,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'For any issues or questions, email us:',
                              style: TextStyle(color: Colors.white70, height: 1.35),
                            ),
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.04),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: Colors.white.withOpacity(0.18)),
                              ),
                              child: Row(
                                children: [
                                  const SizedBox(width: 8),
                                  const Expanded(
                                    child: SelectableText(
                                      'support@concretplans.com',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const _CopyEmailButton(textToCopy: email),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // App theme colors (aligned with the rest of your app)
    const Color bg = Color(0xFF121212);
    const Color card = Color(0xFF1F1F1F);
    const Color border = Colors.white;
    const Color text = Colors.white;
    const Color textMuted = Colors.white70;
    const Color blue = Color(0xFF3B82F6);

    final size = MediaQuery.of(context).size;

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          // --- Ambient glows (pure Flutter, no assets) ---
          IgnorePointer(
            child: Container(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  radius: 1.1,
                  center: Alignment(-0.8, -0.9),
                  colors: [Color(0x33214BFF), Colors.transparent],
                  stops: [0.0, 1.0],
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: Container(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  radius: 1.0,
                  center: Alignment(0.9, 0.9),
                  colors: [Color(0x3327EF9A), Colors.transparent], // preserved
                  stops: [0.0, 1.0],
                ),
              ),
            ),
          ),

          // --- Content ---
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: ValueListenableBuilder<int>(
                  valueListenable: UiLoading.notifier,
                  builder: (context, loadCount, _) {
                    final busy = loadCount > 0;

                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Header / Brand lockup
                        const SizedBox(height: 24),

                        // Main card
                        Container(
                          width: double.infinity,
                          padding: EdgeInsets.fromLTRB(
                            22,
                            size.width < 420 ? 18 : 24,
                            22,
                            22,
                          ),
                          decoration: BoxDecoration(
                            color: card,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: border, width: 1),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.45),
                                blurRadius: 20,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                'Sign in to continue',
                                style: TextStyle(
                                  color: text,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                ),
                              ),
                              const SizedBox(height: 20),

                              // // Google
                              // _SignInButton(
                              //   onPressed: busy ? null : _handleGoogle,
                              //   icon: const _CircleGlyph(
                              //     child: Text(
                              //       'G',
                              //       style: TextStyle(
                              //         fontWeight: FontWeight.w800,
                              //         fontSize: 16,
                              //         color: Colors.black,
                              //       ),
                              //     ),
                              //   ),
                              //   label: 'Continue with Google',
                              //   background: blue,
                              //   foreground: Colors.white,
                              // ),
                              // const SizedBox(height: 12),

                              // Apple
                              _SignInButton(
                                onPressed: busy ? null : _handleApple,
                                icon: const _CircleGlyph(
                                  color: Colors.white,
                                  child: Icon(Icons.apple, color: Colors.black),
                                ),
                                label: 'Continue with Apple',
                                background: Colors.black,
                                foreground: Colors.white,
                                borderColor: Colors.white.withOpacity(0.15),
                              ),

                              const SizedBox(height: 18),

                              // Legal (opens public URLs only)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Flexible(
                                    child: Text.rich(
                                      TextSpan(
                                        style: const TextStyle(
                                          color: textMuted,
                                          fontSize: 12,
                                          height: 1.35,
                                        ),
                                        children: [
                                          const TextSpan(text: 'By continuing you agree to our '),
                                          _link(
                                            'Terms of Use',
                                            () => _openUrl('https://www.apple.com/legal/internet-services/itunes/dev/stdeula/'),
                                          ),
                                          const TextSpan(text: ' and '),
                                          _link(
                                            'Privacy Policy',
                                            () => _openUrl('https://concreteplans.github.io/Privacy-Policy/'),
                                          ),
                                          const TextSpan(text: '.'),
                                        ],
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 18),

                        // Footer/help
                        Opacity(
                          opacity: 0.85,
                          child: TextButton.icon(
                            onPressed: _showSupportSheet,
                            icon: const Icon(Icons.support_agent_rounded, size: 18, color: Colors.white70),
                            label: const Text(
                              'Need help? Contact support',
                              style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),

          // Social Icons (Fixed at bottom)
          Positioned(
            left: 0, 
            right: 0, 
            bottom: MediaQuery.of(context).padding.bottom + 20,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: const FaIcon(FontAwesomeIcons.instagram, color: Colors.white70),
                  onPressed: () => _openUrl('https://www.instagram.com/concreteplans_'),
                  tooltip: 'Instagram',
                ),
                const SizedBox(width: 20),
                IconButton(
                  icon: const FaIcon(FontAwesomeIcons.facebook, color: Colors.white70),
                  onPressed: () => _openUrl('https://www.facebook.com/ConcretePlans/'),
                  tooltip: 'Facebook',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  WidgetSpan _link(String text, VoidCallback onTap) {
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              decoration: TextDecoration.underline,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF242424),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white24, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: Colors.white70),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

class _SignInButton extends StatelessWidget {
  const _SignInButton({
    required this.onPressed,
    required this.icon,
    required this.label,
    this.background,
    this.foreground,
    this.borderColor,
  });

  final VoidCallback? onPressed;
  final Widget icon;
  final String label;
  final Color? background;
  final Color? foreground;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final bool disabled = onPressed == null;

    return SizedBox(
      height: 66,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: background ?? const Color(0xFF2A2A2A),
          foregroundColor: foreground ?? Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: borderColor ?? Colors.transparent,
              width: 1,
            ),
          ),
          disabledBackgroundColor: (background ?? const Color(0xFF2A2A2A)).withOpacity(0.7),
          disabledForegroundColor: (foreground ?? Colors.white).withOpacity(0.7),
          padding: const EdgeInsets.symmetric(horizontal: 14),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            icon,
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            // keep layout stable (centered label) by mirroring icon width
            const SizedBox(width: 24),
          ],
        ),
      ),
    );
  }
}

class _CircleGlyph extends StatelessWidget {
  const _CircleGlyph({
    super.key,
    this.color = Colors.white,
    required this.child,
  });

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white24, width: 1),
      ),
      child: child,
    );
  }
}

// ===== “✓ Copied” micro-interaction button =====
class _CopyEmailButton extends StatefulWidget {
  const _CopyEmailButton({required this.textToCopy});
  final String textToCopy;

  @override
  State<_CopyEmailButton> createState() => _CopyEmailButtonState();
}

class _CopyEmailButtonState extends State<_CopyEmailButton> {
  bool _copied = false;

  Future<void> _handleCopy() async {
    await Clipboard.setData(ClipboardData(text: widget.textToCopy));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future.delayed(const Duration(milliseconds: 950));
    if (!mounted) return;
    setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: _copied
            ? Container(
                key: const ValueKey('copied-pill'),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check_rounded, size: 16, color: Colors.white70),
                    SizedBox(width: 6),
                    Text(
                      'Copied',
                      style: TextStyle(
                        color: Colors.white70,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              )
            : TextButton.icon(
                key: const ValueKey('copy-button'),
                onPressed: _handleCopy,
                icon: const Icon(Icons.copy_rounded, size: 16, color: Colors.white),
                label: const Text('Copy', style: TextStyle(color: Colors.white)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
              ),
      ),
    );
  }
}