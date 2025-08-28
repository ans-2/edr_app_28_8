// lib/providers/auth_provider.dart
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/auth_service.dart'; // contains AuthService + SignInResult

class AuthProvider extends ChangeNotifier {
  // Use the singleton instance
  final AuthService _service = AuthService.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  User? _user;
  bool _isLoading = true;
  String? _error;

  AuthProvider() {
    // Listen to Firebase auth state changes instead of a non-existent authState
    _auth.authStateChanges().listen((u) {
      _user = u;
      _isLoading = false;
      _error = null;
      notifyListeners();
    }, onError: (e) {
      _error = e.toString();
      _isLoading = false;
      notifyListeners();
    });
  }

  User? get user => _user;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> signInWithGoogle() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    final SignInResult res = await _service.signInWithGoogle();

    if (!res.success) {
      _error = res.message ?? (res.cancelled ? 'Google sign-in cancelled.' : 'Google sign-in failed.');
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> signInWithApple() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    final SignInResult res = await _service.signInWithApple();

    if (!res.success) {
      _error = res.message ?? (res.cancelled ? 'Apple sign-in cancelled.' : 'Apple sign-in failed.');
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> signOut() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      await _service.signOut();
    } catch (e) {
      _error = e.toString();
    }

    _isLoading = false;
    notifyListeners();
  }
}