// lib/providers/auth_provider.dart
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/auth_service.dart'; // contains AuthService + SignInResult
import '../services/purchase_service.dart'; // RevenueCat wrapper
import 'package:concrete_plans/ui/ui_loading.dart'; // ← use global loader

class AuthProvider extends ChangeNotifier {
  // Use the singleton instance
  final AuthService _service = AuthService.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  User? _user;
  bool _isLoading = true; // keep for initial boot/auth stream only
  String? _error;

  AuthProvider() {
    // Listen to Firebase auth state changes
    _auth.authStateChanges().listen((u) async {
      _user = u;
      _isLoading = false;
      _error = null;

      // Keep RevenueCat in sync with the signed-in Firebase user.
      try {
        if (u != null) {
          await PurchaseService.instance.init();
          await PurchaseService.instance.logIn(u.uid);
        } else {
          await PurchaseService.instance.logOut();
        }
      } catch (_) {
        // Swallow RC errors; UI auth state should not be blocked by purchases
      }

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
    _error = null;
    notifyListeners();

    await UiLoading.wrap(() async {
      final SignInResult res = await _service.signInWithGoogle();

      if (!res.success) {
        _error = res.message ??
            (res.cancelled ? 'Google sign-in cancelled.' : 'Google sign-in failed.');
        return;
      }

      if (res.user != null) {
        try {
          await PurchaseService.instance.init();
          await PurchaseService.instance.logIn(res.user!.uid);
        } catch (_) {}
      }
    });

    notifyListeners();
  }

  Future<void> signInWithApple() async {
    _error = null;
    notifyListeners();

    await UiLoading.wrap(() async {
      final SignInResult res = await _service.signInWithApple();

      if (!res.success) {
        _error = res.message ??
            (res.cancelled ? 'Apple sign-in cancelled.' : 'Apple sign-in failed.');
        return;
      }

      if (res.user != null) {
        try {
          await PurchaseService.instance.init();
          await PurchaseService.instance.logIn(res.user!.uid);
        } catch (_) {}
      }
    });

    notifyListeners();
  }

  Future<void> signOut() async {
    _error = null;
    notifyListeners();

    await UiLoading.wrap(() async {
      try {
        await _service.signOut();
        try {
          await PurchaseService.instance.logOut();
        } catch (_) {}
      } catch (e) {
        _error = e.toString();
      }
    });

    notifyListeners();
  }
}