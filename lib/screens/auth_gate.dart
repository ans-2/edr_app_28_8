// lib/screens/auth_gate.dart
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';

import 'package:concrete_plans/providers/auth_provider.dart';
import 'package:concrete_plans/screens/home_screen.dart';
import 'package:concrete_plans/screens/login_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _removedSplash = false;
  bool _safetyTriggered = false;

  void _removeSplashOnce({bool withDelay = false}) {
    if (_removedSplash) return;
    _removedSplash = true;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (withDelay) {
        // wait a few frames to let first screen fully draw
        await Future.delayed(const Duration(milliseconds: 250));
      }
      FlutterNativeSplash.remove();
    });
  }

  @override
  void initState() {
    super.initState();

    // Safety net: ensure splash always goes away
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted && !_removedSplash && !_safetyTriggered) {
        _safetyTriggered = true;
        _removeSplashOnce();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    if (!auth.isLoading) {
      // Remove splash only after the next frame (not immediately)
      _removeSplashOnce(withDelay: true);
    }

    if (auth.isLoading) {
      // Keep native splash underneath — don't render loader UI
      return const SizedBox.shrink();
    }

    // Choose target screen
    final target = auth.user == null ? const LoginScreen() : const HomeScreen();

    // Still wrap in post-frame callback to guarantee first build before splash removal
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_removedSplash) _removeSplashOnce(withDelay: true);
    });

    return target;
  }
}