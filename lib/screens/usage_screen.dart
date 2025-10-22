// lib/screens/usage_screen.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // ← NEW for PlatformException
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:url_launcher/url_launcher.dart'; // ← NEW

import 'package:concrete_plans/services/purchase_service.dart';
import 'package:concrete_plans/ui/ui_loading.dart'; // ← global loading helper

class UsageScreen extends StatelessWidget {
  const UsageScreen({super.key});

  // --- UI helpers (keep look & feel) ---

  static const Color _bg = Colors.black;
  static const Color _card = Color(0xFF1F1F1F);
  static const Color _accentNeon = Color(0xFF00E5FF);
  static const Color _accentNeonGlow = Color(0x8000E5FF);

  // 🔗 Required policy links
  static const String _privacyUrl = 'https://concreteplans.github.io/Privacy-Policy/';
  static const String _termsUrl = 'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/';

  // App Store auto-renew disclosure (concise, compliant)
  static const String _autoRenewDisclosure =
      'Subscription auto-renews unless canceled at least 24 hours before the end of the period. '
      'Payment is charged to your Apple ID. Manage or cancel in your App Store account settings. '
      'Renewals occur at the selected price and period.';

  static String _prettyPlan(String tier) {
    switch (tier.toLowerCase()) {
      case 'plus':
        return 'Plus';
      case 'pro':
        return 'Pro';
      default:
        return 'Free';
    }
  }

  static String _resetHintFor(String tier) {
    final s = tier.toLowerCase();
    if (s == 'pro') return 'Resets weekly';
    if (s == 'plus') return 'Resets monthly';
    return 'Resets monthly';
  }

  static int _asInt(dynamic v, [int fallback = 0]) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? fallback;
    return fallback;
  }

  // ---- RevenueCat helpers ----
  Future<void> _refreshFromServer() async {
    try {
      final fx = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('refreshPlanFromRevenueCat');
      await fx.call(<String, dynamic>{});
    } catch (_) {
      // Non-fatal; webhook will still update shortly.
    }
  }

  // Purchase wrapper
  Future<void> _buyPlan(
    BuildContext context, {
    required Future<void> Function() action,
  }) async {
    final messenger = ScaffoldMessenger.of(context);

    String _friendly(String code, String? msg) {
      switch (code) {
        case 'user_cancelled':
          return 'Purchase cancelled. You were not charged.';
        case 'receipt_in_use_blocked':
          return 'This Apple/Google account already has an active subscription on a different login. Please sign into that login or cancel the existing subscription first.';
        case 'already_active_here':
          return 'You already have an active plan on this account.';
        default:
          return msg ?? 'Something went wrong. Please try again.';
      }
    }

    try {
      await UiLoading.wrap(() async {
        await action();
        await Purchases.syncPurchases();
        await _refreshFromServer();
      });
      messenger.showSnackBar(
        const SnackBar(content: Text('Success! Your plan is now active.')),
      );
    } on PlatformException catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(_friendly(e.code, e.message))),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Something went wrong. Please try again.')),
      );
    }
  }

  Future<void> _showOffersSheet(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);

    Future<void> _openUrl(String url) async {
      try {
        final uri = Uri.parse(url);
        final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
        if (!ok) {
          messenger.showSnackBar(const SnackBar(content: Text('Could not open link.')));
        }
      } catch (_) {
        messenger.showSnackBar(const SnackBar(content: Text('Could not open link.')));
      }
    }

    try {
      final offerings = await UiLoading.wrap(() => Purchases.getOfferings());
      final offering = offerings.current;

      if (offering == null || offering.availablePackages.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(content: Text('No offers available right now.')),
        );
        return;
      }

      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: _card,
        showDragHandle: true,
        builder: (_) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Available plans',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _offerTile(
                    title: 'Pro • €5.99 / week',
                    subtitle: '30 msgs • 10 uploads • weekly reset',
                    onTap: () async {
                      await _buyPlan(
                        context,
                        action: PurchaseService.instance.purchasePro,
                      );
                      nav.maybePop();
                    },
                  ),
                  const SizedBox(height: 8),
                  _offerTile(
                    title: 'Plus • €14.99 / month',
                    subtitle: '100 msgs • 30 uploads • monthly reset',
                    onTap: () async {
                      await _buyPlan(
                        context,
                        action: PurchaseService.instance.purchasePlus,
                      );
                      nav.maybePop();
                    },
                  ),
                  const SizedBox(height: 14),
                  // Disclosure is visible before purchase sheet opens (App Store requirement)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.05),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white.withOpacity(0.12)),
                    ),
                    child: const Text(
                      UsageScreen._autoRenewDisclosure,
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        height: 1.35,
                      ),
                      textAlign: TextAlign.left,
                    ),
                  ),
                  const SizedBox(height: 8),
                  // 🔗 Required policy links inside the purchase sheet
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 16,
                    children: [
                      TextButton(
                        onPressed: () => _openUrl(_privacyUrl),
                        child: const Text('Privacy Policy'),
                      ),
                      TextButton(
                        onPressed: () => _openUrl(_termsUrl),
                        child: const Text('Terms of Use'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: () => nav.maybePop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not load offers.')),
      );
    }
  }

  Future<void> _manualRefresh(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    await UiLoading.wrap(() async {
      await _refreshFromServer();
    });
    messenger.showSnackBar(const SnackBar(content: Text('Refreshing…')));
  }

  // ---- small helper for opening links from main page ----
  Future<void> _openExternalLink(BuildContext context, String url) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final uri = Uri.parse(url);
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) {
        messenger.showSnackBar(const SnackBar(content: Text('Could not open link.')));
      }
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not open link.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        elevation: 0,
        title: const Text(
          'Usage Statistics',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 24,
            letterSpacing: 0.5,
          ),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => _manualRefresh(context),
            icon: const Icon(Icons.refresh, color: Colors.white),
          ),
        ],
      ),
      body: user == null
          ? const _CenteredMsg('Sign in to view your usage.')
          : StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('users')
                  .doc(user.uid)
                  .snapshots(),
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const _CenteredMsg('Loading usage…');
                }
                if (snap.hasError) {
                  return _CenteredMsg('Error: ${snap.error}');
                }
                if (!snap.hasData || !snap.data!.exists) {
                  return const _CenteredMsg('No usage data yet.');
                }

                final data = snap.data!.data()!;
                final String tier =
                    ((data['plan'] as String?) ?? 'free').toLowerCase();
                final usage = (data['usage'] as Map?) ?? {};
                final planDetails = (data['planDetails'] as Map?) ?? {};
                final limitSnapshot = (usage['limitSnapshot'] as Map?) ?? {};

                // Server counters (source of truth)
                final int messagesUsed = _asInt(usage['messages']);
                final int filesUsed = _asInt(usage['uploads']);

                // Limits snapshot (set at cycle start)
                final int msgLimit = _asInt(limitSnapshot['messages'], 10); // -1 => Unlimited
                final int fileLimit = _asInt(limitSnapshot['files'], 2);

                return SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 20.0, vertical: 16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ---- Usage card ----
                      _buildSectionTitle('Your Usage'),
                      Container(
                        padding: const EdgeInsets.all(24.0),
                        decoration: BoxDecoration(
                          color: _card,
                          border: const Border.fromBorderSide(
                            BorderSide(color: Colors.white, width: 2.0),
                          ),
                          borderRadius: BorderRadius.circular(18.0),
                          boxShadow: const [
                            BoxShadow(
                              color: Color.fromRGBO(0, 0, 0, 0.4),
                              spreadRadius: 2,
                              blurRadius: 10,
                              offset: Offset(0, 5),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Current Plan: ${_prettyPlan(tier)}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.5,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _resetHintFor(tier),
                              style: const TextStyle(
                                  color: Colors.white60, fontSize: 12),
                            ),
                            if ((planDetails['billingIssue'] as bool?) == true)
                              const Padding(
                                padding: EdgeInsets.only(top: 6.0),
                                child: Text(
                                  '⚠️ Billing issue detected — limits may be restricted.',
                                  style: TextStyle(
                                      color: Colors.orangeAccent, fontSize: 12),
                                ),
                              ),
                            const Divider(
                                color: Colors.white,
                                height: 24,
                                thickness: 1),
                            _buildStatRow(
                              context,
                              icon: Icons.chat_bubble_outline_rounded,
                              label: 'Messages Sent',
                              currentValue: messagesUsed,
                              limit: msgLimit,
                            ),
                            const SizedBox(height: 16),
                            _buildStatRow(
                              context,
                              icon: Icons.upload_file_rounded,
                              label: 'Files Uploaded',
                              currentValue: filesUsed,
                              limit: fileLimit,
                            ),
                            const SizedBox(height: 16),
                            Center(
                              child: ElevatedButton(
                                onPressed: () => _showOffersSheet(context),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: Colors.black,
                                  shape: RoundedRectangleBorder(
                                      borderRadius:
                                          BorderRadius.circular(6.0)),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 10),
                                  elevation: 0,
                                ),
                                child: const Text(
                                  'See all offers',
                                  style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 32),

                      // ---- Pricing section ----
                      _buildSectionTitle('Pricing Plans'),

                      // Row 1: Free + Pro
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final double screenWidth = constraints.maxWidth;
                          final double cardW = (screenWidth - 16) / 2;

                          return Row(
                            children: [
                              SizedBox(
                                width: cardW,
                                child: _pricingCard(
                                  context,
                                  planName: 'Free',
                                  price: '€0.00/month',
                                  features: const [
                                    'Limited messages',
                                    'Limited uploads',
                                    'Basic AI features',
                                    'Community support',
                                  ],
                                  buttonText: tier == 'free'
                                      ? 'Current Plan'
                                      : 'Not available',
                                  buttonEnabled: false,
                                  isCurrentPlan: tier == 'free',
                                ),
                              ),
                              const SizedBox(width: 16),
                              SizedBox(
                                width: cardW,
                                child: _pricingCard(
                                  context,
                                  planName: 'Pro',
                                  price: '€5.99/week',
                                  features: const [
                                    '30 messages / week',
                                    '10 uploads / week',
                                    'Advanced AI features',
                                    'Priority support',
                                  ],
                                  buttonText: tier == 'pro'
                                      ? 'Current Plan'
                                      : 'Subscribe',
                                  buttonEnabled: tier != 'pro',
                                  onPressed: () async {
                                    await _buyPlan(
                                      context,
                                      action: PurchaseService.instance
                                          .purchasePro,
                                    );
                                  },
                                  isCurrentPlan: tier == 'pro',
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 16),

                      // Row 2: Plus (full-width)
                      _pricingCard(
                        context,
                        planName: 'Plus',
                        price: '€14.99/month',
                        features: const [
                          '100 messages / month',
                          '30 uploads / month',
                          'Extra AI capabilities',
                          'Priority support',
                        ],
                        buttonText:
                            tier == 'plus' ? 'Current Plan' : 'Subscribe',
                        buttonEnabled: tier != 'plus',
                        onPressed: () async {
                          await _buyPlan(
                            context,
                            action:
                                PurchaseService.instance.purchasePlus,
                          );
                        },
                        isCurrentPlan: tier == 'plus',
                        fullWidth: true,
                      ),

                      // ← Single global disclosure below Plus
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.05),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.white24, width: 1),
                        ),
                        child: const Text(
                          UsageScreen._autoRenewDisclosure,
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 11.5,
                            height: 1.35,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      // 🔗 Required policy links (visible on main pricing screen)
                      Center(
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 16,
                          children: [
                            TextButton(
                              onPressed: () => _openExternalLink(context, _privacyUrl),
                              child: const Text('Privacy Policy'),
                            ),
                            TextButton(
                              onPressed: () => _openExternalLink(context, _termsUrl),
                              child: const Text('Terms of Use'),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 42),
                    ],
                  ),
                );
              },
            ),
    );
  }

  // ---- Reusable UI bits ----

  static Widget _offerTile({
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      tileColor: const Color(0xFF2A2A2A),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      title: Text(title,
          style: const TextStyle(
              color: Colors.white, fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle,
          style: const TextStyle(color: Colors.white70, fontSize: 12)),
      trailing: const Icon(Icons.arrow_forward_ios_rounded,
          color: Colors.white70, size: 16),
      onTap: onTap,
    );
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 24,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _buildStatRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required int currentValue,
    required int limit,
  }) {
    final String displayLimit = limit == -1 ? 'Unlimited' : '$limit';
    final double progress = (limit == -1 || limit <= 0)
        ? 0
        : currentValue / limit.clamp(1, 1 << 31);
    final int? remaining = (limit == -1) ? null : (limit - currentValue).clamp(0, 1 << 31);
    const Color progressColor = Colors.white;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: Colors.white, size: 28),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
            ),
            Text(
              '$currentValue/$displayLimit',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        if (limit != -1)
          Padding(
            padding: const EdgeInsets.only(left: 44.0, top: 8.0),
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              backgroundColor: Colors.white24,
              valueColor:
                  const AlwaysStoppedAnimation<Color>(progressColor),
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ],
    );
  }

  Widget _pricingCard(
    BuildContext context, {
    required String planName,
    required String price,
    required List<String> features,
    required String buttonText,
    bool buttonEnabled = true,
    VoidCallback? onPressed,
    bool isCurrentPlan = false,
    bool fullWidth = false,
  }) {
    final child = Container(
      padding:
          const EdgeInsets.symmetric(vertical: 16.0, horizontal: 12.0),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(12.0),
        border: Border.all(
          color: isCurrentPlan ? _accentNeon : Colors.white,
          width: isCurrentPlan ? 2.0 : 1.0,
        ),
        boxShadow: [
          const BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.54),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
          if (isCurrentPlan)
            BoxShadow(
              color: _accentNeonGlow,
              blurRadius: 22,
              spreadRadius: 2,
              offset: const Offset(0, 0),
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            planName,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            price,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: features
                .map(
                  (feature) => Padding(
                    padding:
                        const EdgeInsets.symmetric(vertical: 2.0),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle_outline_rounded,
                            color:
                                Color.fromARGB(174, 255, 255, 255),
                            size: 14),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            feature,
                            style: const TextStyle(
                                color:
                                    Color.fromARGB(153, 255, 255, 255),
                                fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 8),
          Center(
            child: ElevatedButton(
              onPressed: buttonEnabled ? onPressed : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6.0)),
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                elevation: 0,
              ),
              child: Text(
                buttonText,
                style: const TextStyle(
                  color: Colors.black,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (fullWidth) return child;
    return child;
  }
}

class _CenteredMsg extends StatelessWidget {
  final String text;
  const _CenteredMsg(this.text);

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        text,
        style:
            const TextStyle(color: Colors.white70, fontSize: 16),
      ),
    );
  }
}