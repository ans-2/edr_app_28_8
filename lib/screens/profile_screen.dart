// lib/screens/profile_screen.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'dart:io' show Platform;
import 'package:url_launcher/url_launcher.dart';
import 'package:edr_app/providers/auth_provider.dart' as app_auth; // avoid clash with firebase's AuthProvider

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

  Future<void> _restorePurchases(BuildContext context) async {
    try {
      await Purchases.restorePurchases();
      if (!mounted) return;
      _toast('Purchases restored');
      // If you later add a callable to force-refresh your backend:
      // try { await FunctionsService().refreshPlanFromRevenueCat(); } catch (_) {}
    } catch (e) {
      if (!mounted) return;
      _toast('Restore failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // If you later want the drawer here too, you can add ChatDrawer as in other screens.
    final authProv = context.watch<app_auth.AuthProvider>();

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
                      icon: Icons.restore, // looks like Manage, but distinct
                      title: 'Restore Purchases',
                      onTap: () => _restorePurchases(context),
                    ),
                    const _Separator(),
                    _SettingsTile(
                      icon: Icons.public_rounded,
                      title: 'Region',
                      onTap: () => _toast('Select Region'),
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
                      onTap: () => _toast('Open Privacy Policy'),
                    ),
                    const _Separator(),
                    _SettingsTile(
                      icon: Icons.gavel_outlined,
                      title: 'Terms of Service',
                      onTap: () => _toast('Open Terms of Service'),
                    ),
                    const _Separator(),
                    _SettingsTile(
                      icon: Icons.info_outline,
                      title: 'About This App',
                      onTap: () => _toast('Show App Info'),
                    ),
                  ],
                ),

                const SizedBox(height: 28),
                _HelpCard(onTap: () => _toast('Navigate to Help Center')),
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
                      backgroundColor: Colors.white, // matches white primary buttons
                      foregroundColor: Colors.black, // black text like Send button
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
          backgroundColor: kCard,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius)),
          title: const Text('Account Details', style: TextStyle(color: kText)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Email: ${user?.email ?? 'N/A'}',
                  style: const TextStyle(color: kTextMuted)),
              const SizedBox(height: 8),
              Text('Name: ${user?.displayName ?? 'N/A'}',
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
        color: const Color(0xFF1F1F1F),
        borderRadius: BorderRadius.circular(kRadius),
        border: Border.all(color: kBorder, width: 1), // white stroke like other screens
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
          const SizedBox(width: 2),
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
          const SizedBox(width: 12),
          const Text('👏', style: TextStyle(fontSize: 38)),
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
        border: Border.all(color: kBorder, width: 1), // white border for consistency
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
            Icon(icon, color: kText, size: 24), // icons in white like other screens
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
                  Text('Let us help you out!',
                      style: TextStyle(color: kTextMuted, fontSize: 16)),
                ],
              ),
            ),
            SizedBox(width: 12),
            Icon(Icons.support_agent_rounded, color: kText, size: 36),
          ],
        ),
      ),
    );
  }
}