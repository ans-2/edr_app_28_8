// lib/screens/usage_screen.dart
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import 'package:edr_app/services/purchase_service.dart';

class UsageScreen extends StatelessWidget {
  const UsageScreen({super.key});

  // --- UI helpers (keep look & feel from your old design) ---

  static const Color _bg = Colors.black;
  static const Color _card = Color(0xFF1F1F1F);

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

  Future<void> _showOffersSheet(BuildContext context) async {
    // Capture UI handles before awaits to satisfy the lint.
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);

    try {
      final offerings = await Purchases.getOfferings();
      final offering = offerings.current;

      if (offering == null || offering.availablePackages.isEmpty) {
        messenger
            .showSnackBar(const SnackBar(content: Text('No offers available right now.')));
        return;
      }

      // Simple bottom sheet that lists available packages and routes to our purchase helpers.
      // Keeps your “See all offers” UX without relying on a 3rd-party paywall widget.
      // We only show actions for Plus / Pro that you already use in PurchaseService.
      // If you add more products later, expand this mapping.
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
                    title: 'Pro • €9.99 / week',
                    subtitle: '50–60 msgs • 12 uploads • weekly reset',
                    onTap: () async {
                      try {
                        await PurchaseService.instance.purchasePro();
                        await Purchases.syncPurchases();
                        await _refreshFromServer();
                        nav.maybePop();
                        messenger.showSnackBar(
                          const SnackBar(content: Text('Pro purchase started.')),
                        );
                      } catch (e) {
                        messenger.showSnackBar(
                          SnackBar(content: Text('Purchase failed: $e')),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  _offerTile(
                    title: 'Plus • €29.99 / month',
                    subtitle: '150 msgs • 30 uploads • monthly reset',
                    onTap: () async {
                      try {
                        await PurchaseService.instance.purchasePlus();
                        await Purchases.syncPurchases();
                        await _refreshFromServer();
                        nav.maybePop();
                        messenger.showSnackBar(
                          const SnackBar(content: Text('Plus purchase started.')),
                        );
                      } catch (e) {
                        messenger.showSnackBar(
                          SnackBar(content: Text('Purchase failed: $e')),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 8),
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
    await _refreshFromServer();
    messenger.showSnackBar(const SnackBar(content: Text('Refreshing…')));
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
                final String tier = ((data['plan'] as String?) ?? 'free').toLowerCase();
                final usage = (data['usage'] as Map?) ?? {};
                final planDetails = (data['planDetails'] as Map?) ?? {};
                final limitSnapshot = (usage['limitSnapshot'] as Map?) ?? {};

                // Server counters (source of truth)
                final int messagesUsed = _asInt(usage['messages']);
                final int filesUsed = _asInt(usage['uploads']);

                // Per-channel limits come from server snapshot (set at cycle start)
                final int msgLimit = _asInt(limitSnapshot['messages'], -1); // -1 => Unlimited
                final int fileLimit = _asInt(limitSnapshot['files'], -1);

                return SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ---- Usage card (keeps your old style) ----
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
                              style: const TextStyle(color: Colors.white60, fontSize: 12),
                            ),
                            if ((planDetails['billingIssue'] as bool?) == true)
                              const Padding(
                                padding: EdgeInsets.only(top: 6.0),
                                child: Text(
                                  '⚠️ Billing issue detected — limits may be restricted.',
                                  style: TextStyle(color: Colors.orangeAccent, fontSize: 12),
                                ),
                              ),
                            const Divider(color: Colors.white, height: 24, thickness: 1),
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
                                      borderRadius: BorderRadius.circular(6.0)),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 10),
                                  elevation: 0,
                                ),
                                child: const Text(
                                  'See all offers',
                                  style: TextStyle(
                                      fontSize: 14, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 32),

                      // ---- Pricing section (layout like your screenshot) ----
                      _buildSectionTitle('Pricing Plans'),

                      // Row 1: Free + Pro (two half-width cards)
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final double screenWidth = constraints.maxWidth;
                          final double cardW = (screenWidth - 16) / 2; // spacing 16 between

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
                                  buttonText: tier == 'free' ? 'Current Plan' : 'Not available',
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
                                  price: '€9.99/week',
                                  features: const [
                                    '60 messages / week',
                                    '12 uploads / week',
                                    'Advanced AI features',
                                    'Priority support',
                                  ],
                                  buttonText: tier == 'pro' ? 'Current Plan' : 'Subscribe',
                                  buttonEnabled: tier != 'pro',
                                  onPressed: () async {
                                    final messenger = ScaffoldMessenger.of(context);
                                    try {
                                      await PurchaseService.instance.purchasePro();
                                      await Purchases.syncPurchases();
                                      await _refreshFromServer();
                                      messenger.showSnackBar(
                                        const SnackBar(content: Text('Pro purchase started.')),
                                      );
                                    } catch (e) {
                                      messenger.showSnackBar(
                                        SnackBar(content: Text('Purchase failed: $e')),
                                      );
                                    }
                                  },
                                  isCurrentPlan: tier == 'pro',
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 16),

                      // Row 2: Plus (full-width card)
                      _pricingCard(
                        context,
                        planName: 'Plus',
                        price: '€29.99/month',
                        features: const [
                          '150 messages / month',
                          '30 uploads / month',
                          'Extra AI capabilities',
                          'Priority support',
                        ],
                        buttonText: tier == 'plus' ? 'Current Plan' : 'Subscribe',
                        buttonEnabled: tier != 'plus',
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          try {
                            await PurchaseService.instance.purchasePlus();
                            await Purchases.syncPurchases();
                            await _refreshFromServer();
                            messenger.showSnackBar(
                              const SnackBar(content: Text('Plus purchase started.')),
                            );
                          } catch (e) {
                            messenger.showSnackBar(
                              SnackBar(content: Text('Purchase failed: $e')),
                            );
                          }
                        },
                        isCurrentPlan: tier == 'plus',
                        fullWidth: true,
                      ),

                      const SizedBox(height: 82),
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
      title: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: const TextStyle(color: Colors.white70, fontSize: 12)),
      trailing: const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white70, size: 16),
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
    final double progress =
        (limit == -1 || limit <= 0) ? 0 : currentValue / limit.clamp(1, 1 << 31);
    final int? remaining = (limit == -1) ? null : (limit - currentValue).clamp(0, 1 << 31);

    const Color progressColor = Colors.white;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: Colors.white, size: 24),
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
              valueColor: const AlwaysStoppedAnimation<Color>(progressColor),
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        if (remaining != null)
          Padding(
            padding: const EdgeInsets.only(left: 44.0, top: 6.0),
            child: Text(
              '$remaining left this period',
              style: const TextStyle(color: Colors.white60, fontSize: 12),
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
      padding: const EdgeInsets.symmetric(vertical: 16.0, horizontal: 12.0),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(12.0),
        border: Border.all(color: Colors.white, width: isCurrentPlan ? 2.0 : 1.0),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.54),
            blurRadius: 4,
            offset: Offset(0, 2),
          )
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
                    padding: const EdgeInsets.symmetric(vertical: 2.0),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle_outline_rounded,
                            color: Colors.white60, size: 14),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            feature,
                            style:
                                const TextStyle(color: Colors.white60, fontSize: 11),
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
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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

    // Non-full-width card: size handled by parent (Row sets width)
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
        style: const TextStyle(color: Colors.white70, fontSize: 16),
      ),
    );
  }
}