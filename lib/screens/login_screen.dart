// lib/screens/login_screen.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

// NOTE: removed HomeScreen import. AuthGate will handle navigation.

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _busy = false;

  // ---------- small helpers ----------
  Future<void> _withBusy(Future<void> Function() fn) async {
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await fn();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(msg),
        ),
      );
  }

  Future<void> _goHomeWithToast(User user) async {
    _toast('Welcome, ${user.displayName ?? 'user'}');
    // Do not navigate; AuthGate reacts to authStateChanges() and shows Home.
  }

  // ---------- GOOGLE ----------
  Future<void> _signInWithGoogle() async {
    await _withBusy(() async {
      try {
        final googleSignIn = GoogleSignIn();
        final account = await googleSignIn.signIn();
        if (account == null) {
          _toast('Google sign-in canceled');
          return;
        }

        final auth = await account.authentication;
        final credential = GoogleAuthProvider.credential(
          accessToken: auth.accessToken,
          idToken: auth.idToken,
        );

        final result =
            await FirebaseAuth.instance.signInWithCredential(credential);
        await _goHomeWithToast(result.user!);
      } on FirebaseAuthException catch (e) {
        _toast('Google sign-in failed: ${e.message ?? e.code}');
      } catch (e) {
        final msg = e.toString();
        if (msg.toLowerCase().contains('sign_in_canceled') ||
            msg.toLowerCase().contains('canceled')) {
          _toast('Google sign-in canceled');
        } else {
          _toast('Google sign-in error: $e');
        }
      }
    });
  }

  // ---------- APPLE ----------
  String _appleErrorToMessage(AuthorizationErrorCode code) {
    switch (code) {
      case AuthorizationErrorCode.canceled:
      case AuthorizationErrorCode.notHandled:
        return 'Apple sign-in canceled';
      case AuthorizationErrorCode.invalidResponse:
        return 'Invalid response from Apple. Please try again.';
      case AuthorizationErrorCode.failed:
        return 'Apple sign-in failed. Please try again.';
      case AuthorizationErrorCode.unknown:
      default:
        return 'Apple sign-in canceled';
    }
  }

  Future<void> _signInWithApple() async {
    await _withBusy(() async {
      try {
        if (!Platform.isIOS) {
          _toast('Apple sign-in is available on iOS only');
          return;
        }

        final available = await SignInWithApple.isAvailable();
        if (!available) {
          _toast('Apple sign-in not available on this device');
          return;
        }

        final apple = await SignInWithApple.getAppleIDCredential(
          scopes: [
            AppleIDAuthorizationScopes.email,
            AppleIDAuthorizationScopes.fullName,
          ],
        );

        final oauth = OAuthProvider('apple.com');
        final credential = oauth.credential(
          idToken: apple.identityToken,
          accessToken: apple.authorizationCode,
        );

        final result =
            await FirebaseAuth.instance.signInWithCredential(credential);
        await _goHomeWithToast(result.user!);
      } on SignInWithAppleAuthorizationException catch (e) {
        _toast(_appleErrorToMessage(e.code));
      } on FirebaseAuthException catch (e) {
        _toast('Apple sign-in failed: ${e.message ?? e.code}');
      } catch (e) {
        final msg = e.toString().toLowerCase();
        if (msg.contains('authorizationerror') ||
            msg.contains('unknown') ||
            msg.contains('canceled')) {
          _toast('Apple sign-in canceled');
        } else {
          _toast('Apple sign-in error: $e');
        }
      }
    });
  }

  // ---------- UI ----------
  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF121212);
    const card = Color(0xFF1F1F1F);
    const blue = Color(0xFF3B82F6);
    const white = Colors.white;

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 28),
              padding: const EdgeInsets.fromLTRB(28, 28, 28, 24),
              decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.45),
                    blurRadius: 24,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              width: 560,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Welcome',
                    style: TextStyle(
                      color: white,
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 22),

                  // Google
                  SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: ElevatedButton.icon(
                      onPressed: _busy ? null : _signInWithGoogle,
                      icon:
                          const Icon(Icons.g_mobiledata, color: white, size: 28),
                      label: const Text(
                        'Continue with Google',
                        style:
                            TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: blue,
                        foregroundColor: white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        elevation: 0,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Apple
                  SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: ElevatedButton.icon(
                      onPressed: _busy ? null : _signInWithApple,
                      icon: const Icon(Icons.apple, color: white, size: 24),
                      label: const Text(
                        'Continue with Apple',
                        style:
                            TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.black,
                        foregroundColor: white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        elevation: 0,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Busy overlay
          if (_busy)
            Container(
              color: Colors.black.withOpacity(0.35),
              child: const Center(
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: CircularProgressIndicator(strokeWidth: 3),
                ),
              ),
            ),
        ],
      ),
    );
  }
}