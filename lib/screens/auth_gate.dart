//lib/screens/auth_gate.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:edr_app/providers/auth_provider.dart';
import 'package:edr_app/screens/home_screen.dart';
import 'package:edr_app/screens/login_screen.dart'; // we'll add this next

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    if (auth.isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (auth.user == null) {
      return const LoginScreen(); // not signed in → go to login
    }

    return const HomeScreen(); // signed in → your existing app
  }
}
