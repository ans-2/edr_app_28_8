// lib/screens/auth_gate.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart'; // ← remove native splash when ready

import 'package:edr_app/providers/auth_provider.dart';
import 'package:edr_app/screens/home_screen.dart';
import 'package:edr_app/screens/login_screen.dart';

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    if (auth.isLoading) {
      // Keep the native splash up; don't render an in-app loader.
      return const SizedBox.shrink();
    }

    // First frame after auth is ready — remove native splash.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FlutterNativeSplash.remove();
    });

    if (auth.user == null) {
      return const LoginScreen(); // not signed in → go to login
    }

    return const HomeScreen(); // signed in → your existing app
  }
}