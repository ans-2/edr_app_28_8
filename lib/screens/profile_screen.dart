// lib/screens/profile_screen.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:flutter/services.dart'; // PlatformException + Clipboard
import 'dart:io' show Platform;
import 'package:url_launcher/url_launcher.dart';
import 'package:concreteplans/providers/auth_provider.dart' as app_auth; // avoid clash with firebase's AuthProvider
import 'package:concreteplans/ui/ui_loading.dart'; // global loading helper
import 'package:concreteplans/services/functions_service.dart'; // ← NEW for deleteAccount
import 'package:font_awesome_flutter/font_awesome_flutter.dart'; // Social icons

/* ---------- Shared style (aligned with Usage/Upload/Chat) ---------- */
const Color kBg = Colors.black;                 // same as Upload/Chat _bg
const Color kCard = Color(0xFF1F1F1F);          // same card color
const Color kText = Colors.white;
const Color kTextMuted = Colors.white70;
const Color kBorder = Colors.white;             // white stroke like Upload
const double kRadius = 12.0;

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  void _dismissKeyboard() => FocusScope.of(context).unfocus();

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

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

  Future<void> _manageSubscriptions(BuildContext context) async {
    try {
      final info = await Purchases.getCustomerInfo();

      // managementURL is String? in some SDK versions — parse it safely.
      final Uri? rcUrl =
          info.managementURL != null ? Uri.tryParse(info.managementURL!) : null;

      // Fallbacks
      final Uri iosFallback =
          Uri.parse('https://apps.apple.com/account/subscriptions');
      final Uri androidFallback =
          Uri.parse('https://play.google.com/store/account/subscriptions');

      final Uri toOpen = rcUrl ?? (Platform.isIOS ? iosFallback : androidFallback);

      final launched = await launchUrl(
        toOpen,
        mode: LaunchMode.externalApplication,
      );

      if (!launched && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't open subscription settings.")),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open manage subscriptions: $e')),
        );
      }
    }
  }

  // ↓↓↓ friendly dialog for explanations (with top inset spacing)
  Future<void> _showInfoDialog({
    required String title,
    required String message,
    bool showManageButton = false,
  }) async {
    if (!mounted) return;
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: EdgeInsets.fromLTRB(
          16,
          MediaQuery.maybeOf(ctx)?.viewInsets.top ??
              (MediaQuery.of(ctx).padding.top + 12),
          16,
          16,
        ),
        backgroundColor: kCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius)),
        title: Text(title, style: const TextStyle(color: kText, fontWeight: FontWeight.w800)),
        content: SingleChildScrollView(
          child: Text(
            message,
            style: const TextStyle(color: kTextMuted, height: 1.35),
          ),
        ),
        actions: [
          if (showManageButton)
            TextButton(
              onPressed: () {
                Navigator.of(ctx).maybePop();
                _manageSubscriptions(context);
              },
              child: const Text('Manage Subscriptions', style: TextStyle(color: Colors.white)),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).maybePop(),
            child: const Text('OK', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // Map RC errors to friendly copy
  String _friendlyRestoreMessage(PlatformException e) {
    final code = PurchasesErrorHelper.getErrorCode(e);
    switch (code) {
      case PurchasesErrorCode.receiptAlreadyInUseError:
        return
            'This Apple account already has an active subscription linked to a different Account. '
            'Sign into the original account to use it, or cancel it in the store and subscribe on this account after it expires.';
      case PurchasesErrorCode.purchaseCancelledError:
        return 'Restore cancelled. No changes were made.';
      case PurchasesErrorCode.networkError:
      case PurchasesErrorCode.storeProblemError:
        return 'The store is temporarily unavailable. Please try again in a moment.';
      default:
        return e.message ?? 'Something went wrong while restoring purchases.';
    }
  }

  Future<void> _restorePurchases(BuildContext context) async {
    try {
      await UiLoading.wrap(() async {
        await Purchases.restorePurchases();
        await Purchases.syncPurchases();
      });

      if (!mounted) return;

      await _showInfoDialog(
        title: 'Purchases Restored',
        message:
            'We restored any subscriptions available for this Apple account on this login. '
            'If you expected a subscription but do not see it, it may be linked to a different account.',
        showManageButton: true,
      );
    } on PlatformException catch (e) {
      final msg = _friendlyRestoreMessage(e);
      final showManage = PurchasesErrorHelper.getErrorCode(e) ==
          PurchasesErrorCode.receiptAlreadyInUseError;

      await _showInfoDialog(
        title: showManage ? 'Subscription Already In Use' : 'Restore Purchases',
        message: msg,
        showManageButton: showManage,
      );
    } catch (e) {
      if (!mounted) return;
      await _showInfoDialog(
        title: 'Restore Purchases',
        message: 'Something went wrong. Please try again.\n\nDetails: $e',
      );
    }
  }

  // ===== NEW: final confirm sheet requiring "DELETE" =====
  Future<bool> _finalDeleteConfirmSheet() async {
    if (!mounted) return false;
    final controller = TextEditingController();
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (ctx) {
        final topGap = MediaQuery.of(ctx).padding.top + 12;
        final bottom = MediaQuery.of(ctx).viewInsets.bottom + 16;
        return Padding(
          padding: EdgeInsets.only(top: topGap),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            child: Material(
              color: kCard,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 14, 16, bottom),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Drag handle
                      Container(
                        width: 42,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Type DELETE to confirm',
                          style: TextStyle(
                            color: kText,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: controller,
                        autofocus: true,
                        style: const TextStyle(color: kText),
                        decoration: InputDecoration(
                          hintText: 'DELETE',
                          hintStyle: const TextStyle(color: Colors.white38),
                          filled: true,
                          fillColor: const Color(0xFF171717),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Colors.white24),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Colors.white70),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              child: const Text('Cancel', style: TextStyle(color: Colors.white)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ElevatedButton.icon(
                              icon: const Icon(Icons.delete_forever_rounded),
                              label: const Text('Delete Account'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFB3261E),
                                foregroundColor: Colors.white,
                              ),
                              onPressed: () {
                                final ok = controller.text.trim().toUpperCase() == 'DELETE';
                                Navigator.of(ctx).pop(ok);
                              },
                            ),
                          ),
                        ],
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
    return result == true;
  }

  // ===== NEW: Orchestrates account deletion flow =====
  Future<void> _confirmAndDeleteAccount() async {
    final user = FirebaseAuth.instance.currentUser;
    final email = user?.email ?? 'your account';

    // Step 1: warning dialog
    await _showInfoDialog(
      title: 'Delete Account',
      message:
          'This will permanently delete $email, your chats, files, and usage history. '
          'This action cannot be undone.\n\n'
          'Subscriptions are managed by Apple/Google and are not cancelled automatically. '
          'If you have an active subscription, use "Manage Subscription" first.',
      showManageButton: true,
    );

    // Step 2: require explicit confirm
    final confirmed = await _finalDeleteConfirmSheet();
    if (!confirmed) return;

    try {
      await UiLoading.wrap(() async {
        // Call backend to erase data & auth user
        await FunctionsService().deleteAccount();

        // Best-effort: log out of RevenueCat SDK context
        try { await Purchases.logOut(); } catch (_) {}
      });

      if (!mounted) return;

      // Also sign out locally (the auth user is deleted server-side).
      try {
        await context.read<app_auth.AuthProvider>().signOut();
      } catch (_) {}

      if (!mounted) return;
      _toast('Your account has been deleted.');
    } catch (e) {
      if (!mounted) return;
      _toast('Failed to delete account: $e');
    }
  }

  // ===== NEW: Support sheet (no app launching) =====
  Future<void> _showSupportSheet() async {
    if (!mounted) return;
    const supportEmail = 'support@concretplans.com';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (ctx) {
        final topGap = MediaQuery.of(ctx).padding.top + 12;
        final bottom = MediaQuery.of(ctx).viewPadding.bottom;
        return Padding(
          padding: EdgeInsets.only(top: topGap),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            child: Material(
              color: kCard,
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
                                color: kText,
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
                          border: Border.all(color: kBorder, width: 1),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF000000).withValues(alpha: 0.35),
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
                              style: TextStyle(color: kTextMuted, height: 1.35),
                            ),
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.04),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                              ),
                              child: Row(
                                children: [
                                  const SizedBox(width: 8),
                                  const Expanded(
                                    child: SelectableText(
                                      'support@concretplans.com',
                                      style: TextStyle(
                                        color: kText,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  // not const: uses a local variable
                                  const _CopyEmailButton(textToCopy: supportEmail),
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

  // ===== Legal/About sheet (kept for local "About" only) =====
  Future<void> _showLegalSheet({
    required String title,
    required String body,
  }) async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (ctx) {
        final topGap = MediaQuery.of(ctx).padding.top + 62; // space under status bar
        final bottom = MediaQuery.of(ctx).viewPadding.bottom;

        return Padding(
          padding: EdgeInsets.only(top: topGap),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            child: Material(
              color: kCard,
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
                          Expanded(
                            child: Text(
                              title,
                              style: const TextStyle(
                                color: kText,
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
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF171717),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: kBorder, width: 1),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF000000).withValues(alpha: 0.35),
                                blurRadius: 10,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Scrollbar(
                              thumbVisibility: true,
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
                                child: SelectableText(
                                  body,
                                  style: const TextStyle(
                                    color: kTextMuted,
                                    height: 1.35,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ),
                          ),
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
    // final authProv = context.watch<app_auth.AuthProvider>(); // ← removed (unused)

    final user = FirebaseAuth.instance.currentUser;
    final String userName =
        user?.displayName ?? user?.email?.split('@').first ?? 'User';

    final double bottomPad = 20 + MediaQuery.of(context).viewPadding.bottom;

    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          'Account',
          style: TextStyle(
            color: kText,
            fontWeight: FontWeight.w700,
            fontSize: 24,
            letterSpacing: 0.5,
          ),
        ),
      ),
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _dismissKeyboard,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics()),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _WelcomeCard(userName: userName),
                const SizedBox(height: 28),

                const _SectionHeader('Preferences'),
                const SizedBox(height: 8),
                _CardBlock(
                  children: [
                    _SettingsTile(
                      icon: Icons.account_circle,
                      title: 'Account',
                      onTap: () => _showAccountDetailsDialog(context),
                    ),
                    const _Separator(),
                    _SettingsTile(
                      icon: Icons.manage_accounts_rounded,
                      title: 'Manage Subscription',
                      onTap: () => _manageSubscriptions(context),
                    ),
                    const _Separator(),
                    _SettingsTile(
                      icon: Icons.restore,
                      title: 'Restore Purchases',
                      onTap: () => _restorePurchases(context),
                    ),
                  ],
                ),

                const SizedBox(height: 28),
                const _SectionHeader('Information & Legal'),
                const SizedBox(height: 8),
                _CardBlock(
                  children: [
                    _SettingsTile(
                      icon: Icons.privacy_tip_outlined,
                      title: 'Privacy Policy',
                      onTap: () => _openUrl('https://concreteplans.github.io/Privacy-Policy/'),
                    ),
                    const _Separator(),
                    _SettingsTile(
                      icon: Icons.gavel_outlined,
                      title: 'Terms of Use',
                      onTap: () => _openUrl('https://www.apple.com/legal/internet-services/itunes/dev/stdeula/'),
                    ),
                    const _Separator(),
                    _SettingsTile(
                      icon: Icons.info_outline_rounded,
                      title: 'About This App',
                      onTap: () => _showLegalSheet(
                        title: 'About This App',
                        body: _aboutText,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 28),
                const _SectionHeader('Follow Us'),
                const SizedBox(height: 8),
                _CardBlock(
                  children: [
                    _SettingsTile(
                      icon: FontAwesomeIcons.instagram,
                      title: 'Instagram',
                      onTap: () => _openUrl('https://www.instagram.com/concreteplans_'),
                    ),
                    const _Separator(),
                    _SettingsTile(
                      icon: FontAwesomeIcons.facebook,
                      title: 'Facebook',
                      onTap: () => _openUrl('https://www.facebook.com/ConcretePlans/'),
                    ),
                  ],
                ),

                const SizedBox(height: 28),
                _HelpCard(onTap: _showSupportSheet), // ← in-app support sheet
                const SizedBox(height: 28),

                // ===== NEW: Danger Zone =====
                const _SectionHeader('Danger Zone'),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: kCard,
                    borderRadius: BorderRadius.circular(kRadius),
                    border: Border.all(color: const Color(0xFFB3261E), width: 1), // red stroke
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF000000).withValues(alpha: 0.35),
                        blurRadius: 10,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: _SettingsTile(
                    icon: Icons.delete_forever_rounded,
                    title: 'Delete Account',
                    onTap: _confirmAndDeleteAccount,
                  ),
                ),

                const SizedBox(height: 28),
                Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      try {
                        await context.read<app_auth.AuthProvider>().signOut();
                        if (!mounted) return;
                        _toast('Logged out successfully!');
                      } catch (e) {
                        if (!mounted) return;
                        _toast('Error logging out: $e');
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 40, vertical: 15),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                      elevation: 6,
                    ),
                    child: const Text(
                      'Log Out',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showAccountDetailsDialog(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          insetPadding: EdgeInsets.fromLTRB(
            16,
            MediaQuery.of(ctx).padding.top + 12, // ✅ fixed: MediaQuery
            16,
            16,
          ),
          backgroundColor: kCard,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius)),
          title: const Text('Account Details', style: TextStyle(color: kText)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Email: ${user?.email ?? "N/A"}',
                  style: const TextStyle(color: kTextMuted)),
              const SizedBox(height: 8),
              Text('Name: ${user?.displayName ?? "N/A"}',
                  style: const TextStyle(color: kTextMuted)),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Close', style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );
  }
}

/* ---------- UI Pieces ---------- */

class _WelcomeCard extends StatelessWidget {
  const _WelcomeCard({required this.userName});
  final String userName;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1C1C1C), Color(0xFF151515)],
        ),
        borderRadius: BorderRadius.circular(kRadius),
        border: Border.all(color: kBorder, width: 1),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF000000).withValues(alpha: 0.45),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
            ),
            child: const Icon(Icons.person, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Hi, $userName!',
                  style: const TextStyle(
                    color: kText,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 6),
                const Text('Welcome to your account.',
                    style: TextStyle(color: kTextMuted, fontSize: 16)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(
        color: kText,
        fontSize: 24,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.5,
      ),
    );
  }
}

class _CardBlock extends StatelessWidget {
  const _CardBlock({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(kRadius),
        border: Border.all(color: kBorder, width: 1),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF000000).withValues(alpha: 0.35),
            blurRadius: 10,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(children: children),
    );
  }
}

class _Separator extends StatelessWidget {
  const _Separator();

  @override
  Widget build(BuildContext context) {
    return const Divider(
      color: Colors.white24,
      height: 1,
      thickness: 1,
      indent: 16,
      endIndent: 16,
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(kRadius),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(icon, color: const Color.fromARGB(255, 50, 123, 218), size: 24),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: kText,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const Icon(Icons.arrow_forward_ios_rounded,
                color: Colors.white70, size: 18),
          ],
        ),
      ),
    );
  }
}

class _HelpCard extends StatelessWidget {
  const _HelpCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(kRadius),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(kRadius),
          border: Border.all(color: kBorder, width: 1),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF000000).withValues(alpha: 0.35),
              blurRadius: 10,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Row(
          children: const [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Need assistance?',
                    style: TextStyle(
                      color: kText,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                    ),
                  ),
                  SizedBox(height: 6),
                  Text('Email our team: support@concretplans.com',
                      style: TextStyle(color: kTextMuted, fontSize: 14)),
                ],
              ),
            ),
            SizedBox(width: 12),
            Icon(Icons.support_agent_rounded, color: Color.fromARGB(255, 12, 90, 207), size: 36),
          ],
        ),
      ),
    );
  }
}

/* ---------- Embedded Content (About only) ---------- */

const String _aboutText = '''
Concrete Plans helps you analyze engineering PDFs, ask questions, and generate insights. You can upload supported files, add context, and chat to get guidance. The app offers free and paid plans with usage limits visible in the Usage screen.

Key features:
• Upload one file per plan (PDF) for preview and analysis.
• Ask questions with in-context guidance (relevant/slab pages).
• Track messages/uploads and choose a plan that fits.
• Manage subscriptions on the App Store.

Purchases are handled by Apple. We do not store your full payment information. If you have questions or need help, contact us at support@concreteplans.com.
''';

// ===== “✓ Copied” micro-interaction button (same look/feel as Login) =====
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