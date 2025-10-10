// lib/screens/auth_gate.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart'; // ← remove native splash when ready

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

  void _removeSplashOnce() {
    if (_removedSplash) return;
    _removedSplash = true;
    // Remove only after the current frame has built
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FlutterNativeSplash.remove();
    });
  }

  @override
  void initState() {
    super.initState();

    // Safety net: even if something odd happens, never let the splash stick forever.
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

    // When the first auth state is known (loading -> false), remove the splash once.
    if (!auth.isLoading) {
      _removeSplashOnce();
    }

    if (auth.isLoading) {
      // Keep the native splash showing underneath by not rendering an in-app loader UI.
      // This widget still builds a frame so post-frame callbacks can run.
      return const SizedBox.shrink();
    }

    if (auth.user == null) {
      return const LoginScreen(); // not signed in → go to login
    }

    return const HomeScreen(); // signed in → your existing app
  }
}