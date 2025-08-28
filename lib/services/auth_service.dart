// lib/services/auth_service.dart

import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

class SignInResult {
  final bool success;
  final bool cancelled;
  final String? message;
  final User? user;

  const SignInResult._({
    required this.success,
    required this.cancelled,
    this.message,
    this.user,
  });

  factory SignInResult.success(User user) =>
      SignInResult._(success: true, cancelled: false, user: user);

  factory SignInResult.cancelled([String? reason]) =>
      SignInResult._(success: false, cancelled: true, message: reason);

  factory SignInResult.error(String message) =>
      SignInResult._(success: false, cancelled: false, message: message);
}

class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  final FirebaseAuth _auth = FirebaseAuth.instance;
  final GoogleSignIn _google = GoogleSignIn();

  Stream<User?> get authState => _auth.authStateChanges();
  User? get currentUser => _auth.currentUser;

  Future<SignInResult> signInWithGoogle() async {
    try {
      final GoogleSignInAccount? account = await _google.signIn();
      if (account == null) {
        return SignInResult.cancelled('Google sign-in was cancelled.');
      }
      final tokens = await account.authentication;
      final credential = GoogleAuthProvider.credential(
        idToken: tokens.idToken,
        accessToken: tokens.accessToken,
      );
      final uc = await _auth.signInWithCredential(credential);
      final user = uc.user;
      if (user == null) {
        return SignInResult.error('Google sign-in failed: no user returned.');
      }
      return SignInResult.success(user);
    } on FirebaseAuthException catch (e) {
      return SignInResult.error('Google sign-in failed: ${e.message ?? e.code}');
    } catch (e) {
      return SignInResult.error('Google sign-in failed: $e');
    }
  }

  Future<SignInResult> signInWithApple() async {
    try {
      if (!Platform.isIOS && !Platform.isMacOS) {
        return SignInResult.error(
            'Apple sign-in is only available on Apple platforms.');
      }

      final appleCred = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
      );

      final oauth = OAuthProvider('apple.com').credential(
        idToken: appleCred.identityToken,
        accessToken: appleCred.authorizationCode,
      );

      final uc = await _auth.signInWithCredential(oauth);
      final user = uc.user;
      if (user == null) {
        return SignInResult.error('Apple sign-in failed: no user returned.');
      }

      // Optionally set display name on first sign-in
      final display = [
        appleCred.givenName,
        appleCred.familyName,
      ].whereType<String>().join(' ').trim();
      if (display.isNotEmpty) {
        await user.updateDisplayName(display);
      }

      return SignInResult.success(user);
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled ||
          e.code == AuthorizationErrorCode.notHandled) {
        return SignInResult.cancelled('Apple sign-in was cancelled.');
      }
      return SignInResult.error('Apple sign-in failed: ${e.code.name}');
    } on FirebaseAuthException catch (e) {
      return SignInResult.error('Apple sign-in failed: ${e.message ?? e.code}');
    } catch (e) {
      return SignInResult.error('Apple sign-in failed: $e');
    }
  }

  Future<void> signOut() async {
    try {
      await _google.signOut();
    } catch (_) {}
    try {
      await _google.disconnect(); // optional revoke
    } catch (_) {}
    await _auth.signOut();
  }
}