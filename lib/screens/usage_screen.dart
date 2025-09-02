// lib/screens/usage_screen.dart
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:edr_app/services/purchase_service.dart';

class UsageScreen extends StatelessWidget {
  const UsageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: const Color(0xFF121212),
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
                  return const _CenteredMsg('Loading usage...');
                }
                if (snap.hasError) {
                  return _CenteredMsg('Error: ${snap.error}');
                }
                if (!snap.hasData || !snap.data!.exists) {
                  return const _CenteredMsg('No usage data yet.');
                }

                final data = snap.data!.data()!;
                String tier = ((data['plan'] as String?) ?? 'free').trim().toLowerCase();
                if (tier.isEmpty) tier = 'free';

                final planDetails = (data['planDetails'] as Map?) ?? {};
                final billingIssue = (planDetails['billingIssue'] as bool?) ?? false;
                final expiresAtTs = planDetails['expiresAt'];

                final usage = (data['usage'] as Map?) ?? {};
                final int messagesUsed = _asInt(usage['messages']);
                final int filesUsed = _asInt(usage['uploads']);

                // Prefer server snapshot limits if present (paid cycles set these).
                final snapshotMap = (usage['limitSnapshot'] as Map?) ?? {};
                final int? snapMsgLimit = _tryInt(snapshotMap['messages']);
                final int? snapFileLimit = _tryInt(snapshotMap['files']);

                // If no snapshot (e.g., free plan), read /plans/{tier} to show limits.
                return FutureBuilder<_PlanLimitsBundle>(
                  future: _loadPlanLimitsBundle(tier),
                  builder: (context, planSnap) {
                    final bundle = planSnap.data;
                    final plus = bundle?.plus;
                    final pro = bundle?.pro;
                    final free = bundle?.free;

                    final int msgLimit = snapMsgLimit ??
                        (tier == 'plus'
                            ? (plus?.messages ?? 0)
                            : tier == 'pro'
                                ? (pro?.messages ?? 0)
                                : (free?.messages ?? 0));
                    final int fileLimit = snapFileLimit ??
                        (tier == 'plus'
                            ? (plus?.files ?? 0)
                            : tier == 'pro'
                                ? (pro?.files ?? 0)
                                : (free?.files ?? 0));

                    // Cycle window (supports new cycleStart/cycleEnd, falls back to periodStart/periodEnd)
                    final cycleStart = usage['cycleStart'] ?? usage['periodStart'];
                    final cycleEnd = usage['cycleEnd'] ?? usage['periodEnd'];

                    return SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildSectionTitle('Your Usage'),
                          Container(
                            padding: const EdgeInsets.all(24.0),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1F1F1F),
                              borderRadius: BorderRadius.circular(18.0),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withOpacity(0.4),
                                  spreadRadius: 2,
                                  blurRadius: 10,
                                  offset: const Offset(0, 5),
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
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                if (billingIssue)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 6.0),
                                    child: Text(
                                      '⚠️ Billing issue detected — limits may be restricted until resolved.',
                                      style: TextStyle(color: Colors.orangeAccent, fontSize: 13),
                                    ),
                                  ),
                                if (cycleStart != null || cycleEnd != null || expiresAtTs != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8.0),
                                    child: _CycleInfoRow(
                                      start: _tryTimestampAsDate(cycleStart),
                                      end: _tryTimestampAsDate(cycleEnd),
                                      renews: _tryTimestampAsDate(expiresAtTs),
                                    ),
                                  ),
                                const Divider(color: Colors.white10, height: 24, thickness: 1),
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
                                    onPressed: () {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Scroll down to see offers')),
                                      );
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.white,
                                      foregroundColor: Colors.black,
                                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      elevation: 0,
                                    ),
                                    child: const Text(
                                      'See all offers',
                                      style: TextStyle(fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 32),

                          _buildSectionTitle('Pricing Plans'),

                          // ---------- First row: Free & Pro side-by-side ----------
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final bool isNarrow = constraints.maxWidth < 680;

                              final freeMsg = free?.messages;
                              final freeFiles = free?.files;
                              final proMsg = pro?.messages;
                              final proFiles = pro?.files;
                              final plusMsg = plus?.messages;
                              final plusFiles = plus?.files;

                              final freeFeatures = [
                                _limitText(freeMsg),
                                _fileLimitText(freeFiles),
                                'Basic AI features',
                                'Community support',
                              ];
                              final proFeatures = [
                                _limitText(proMsg, suffix: ' / week'),
                                _fileLimitText(proFiles, suffix: ' / week'),
                                'Advanced AI features',
                                'Priority support',
                              ];
                              final plusFeatures = [
                                _limitText(plusMsg, suffix: ' / month'),
                                _fileLimitText(plusFiles, suffix: ' / month'),
                                'Extra AI capabilities',
                                'Priority support',
                              ];

                              final freeCard = _buildPricingPlanCard(
                                context,
                                planName: 'Free',
                                price: '€0.00/month',
                                features: freeFeatures,
                                buttonText: 'Not available',
                                buttonColor: Colors.grey,
                                onPressed: null,
                                isCurrentPlan: tier == 'free',
                                outlinedBorder: true,
                              );

                              final proCard = _buildPricingPlanCard(
                                context,
                                planName: 'Pro',
                                price: '€9.99/week',
                                features: proFeatures,
                                buttonText: tier == 'pro' ? 'Current Plan' : 'Subscribe',
                                buttonColor: Colors.white,
                                onPressed: tier == 'pro'
                                    ? null
                                    : () async {
                                        try {
                                          await PurchaseService.instance.purchasePro();
                                          _showSnack(
                                            context,
                                            'Purchase started. Your plan updates automatically after confirmation.',
                                          );
                                        } catch (e) {
                                          _showSnack(context, 'Purchase failed: $e');
                                        }
                                      },
                                isCurrentPlan: tier == 'pro',
                                outlinedBorder: true,
                              );

                              if (isNarrow) {
                                return Column(
                                  children: [
                                    freeCard,
                                    const SizedBox(height: 24),
                                    proCard,
                                  ],
                                );
                              }
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: freeCard),
                                  const SizedBox(width: 24),
                                  Expanded(child: proCard),
                                ],
                              );
                            },
                          ),

                          const SizedBox(height: 24),

                          // ---------- Second row: single wide Plus card ----------
                          _buildPricingPlanCard(
                            context,
                            planName: 'Plus',
                            price: '€29.99/month',
                            features: [
                              _limitText(bundle?.plus?.messages, suffix: ' / month'),
                              _fileLimitText(bundle?.plus?.files, suffix: ' / month'),
                              'Extra AI capabilities',
                              'Priority support',
                            ],
                            buttonText: tier == 'plus' ? 'Current Plan' : 'Subscribe',
                            buttonColor: Colors.white,
                            onPressed: tier == 'plus'
                                ? null
                                : () async {
                                    try {
                                      await PurchaseService.instance.purchasePlus();
                                      _showSnack(
                                        context,
                                        'Purchase started. Your plan updates automatically after confirmation.',
                                      );
                                    } catch (e) {
                                      _showSnack(context, 'Purchase failed: $e');
                                    }
                                  },
                            isCurrentPlan: tier == 'plus',
                            outlinedBorder: true,
                          ),

                          const SizedBox(height: 32),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
    );
  }

  // ---------- Data helpers (Firestore source of truth) ----------

  Future<_PlanLimitsBundle> _loadPlanLimitsBundle(String currentTier) async {
    final firestore = FirebaseFirestore.instance;

    final plusF = firestore.collection('plans').doc('plus').get();
    final proF = firestore.collection('plans').doc('pro').get();
    final freeF = firestore.collection('plans').doc('free').get();

    final results = await Future.wait([plusF, proF, freeF]);
    _PlanLimits? _fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
      if (!d.exists) return null;
      final data = d.data()!;
      final m = _tryInt(data['messagesPerMonth']) ?? 0;
      final f = _tryInt(data['filesPerMonth']) ?? 0;
      return _PlanLimits(messages: m, files: f);
    }

    return _PlanLimitsBundle(
      plus: _fromDoc(results[0]),
      pro: _fromDoc(results[1]),
      free: _fromDoc(results[2]),
    );
  }

  // ---------- UI helpers ----------

  static String _prettyPlan(String tier) {
    switch (tier) {
      case 'plus':
        return 'Plus';
      case 'pro':
        return 'Pro';
      default:
        return 'Free';
    }
  }

  static String _limitText(int? n, {String suffix = ''}) =>
      (n == null || n < 0) ? 'Unlimited messages' : '$n messages$suffix';

  static String _fileLimitText(int? n, {String suffix = ''}) =>
      (n == null || n < 0) ? 'Unlimited file uploads' : '$n file uploads$suffix';

  static void _showSnack(BuildContext context, String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  static int _asInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return 0;
  }

  static int? _tryInt(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v');
  }

  static DateTime? _tryTimestampAsDate(dynamic ts) {
    try {
      if (ts == null) return null;
      final toDate = (ts as dynamic).toDate?.call();
      if (toDate is DateTime) return toDate;
      if (ts is int) return DateTime.fromMillisecondsSinceEpoch(ts);
      if (ts is String) {
        final parsed = DateTime.tryParse(ts);
        return parsed;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 22,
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
    final bool unlimited = limit < 0;
    final String displayLimit = unlimited ? 'Unlimited' : '$limit';
    final double progress = unlimited || limit == 0 ? 0 : currentValue / limit;
    final Color progressColor =
        progress > 0.8 ? Colors.redAccent : Colors.blueAccent;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: Colors.white70, size: 28),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                style: TextStyle(color: Colors.grey[400], fontSize: 16),
              ),
            ),
            Text(
              '$currentValue/$displayLimit',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        if (!unlimited)
          Padding(
            padding: const EdgeInsets.only(left: 44.0, top: 8.0),
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              backgroundColor: Colors.grey[700],
              valueColor: AlwaysStoppedAnimation<Color>(progressColor),
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ],
    );
  }

  Widget _buildPricingPlanCard(
    BuildContext context, {
    required String planName,
    required String price,
    required List<String> features,
    required String buttonText,
    required Color buttonColor,
    required VoidCallback? onPressed,
    bool isCurrentPlan = false,
    bool outlinedBorder = false,
  }) {
    final bool disabled = onPressed == null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24.0),
      decoration: BoxDecoration(
        color: const Color(0xFF1F1F1F),
        borderRadius: BorderRadius.circular(18.0),
        border: outlinedBorder
            ? Border.all(color: Colors.white.withOpacity(0.8), width: 1.2)
            : Border.all(color: Colors.white.withOpacity(0.1), width: 1.0),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isCurrentPlan ? 0.6 : 0.4),
            spreadRadius: isCurrentPlan ? 3 : 2,
            blurRadius: isCurrentPlan ? 15 : 10,
            offset: const Offset(0, 5),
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
              fontSize: 26,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            price,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 36,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 20),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: features
                .map((f) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6.0),
                      child: Row(
                        children: [
                          Icon(Icons.check_circle_outline_rounded,
                              color: Colors.greenAccent[400], size: 22),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              f,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 16,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ))
                .toList(),
          ),
          const SizedBox(height: 28),
          Center(
            child: ElevatedButton(
              onPressed: disabled ? null : onPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    disabled ? buttonColor.withOpacity(0.25) : buttonColor,
                foregroundColor:
                    disabled ? Colors.white : (buttonColor == Colors.white ? Colors.black : Colors.white),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12.0),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 14),
                elevation: disabled ? 0 : 5,
                side: isCurrentPlan
                    ? BorderSide(color: buttonColor, width: 1.5)
                    : BorderSide.none,
              ),
              child: Text(
                buttonText,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- simple models for plan limits ----------

class _PlanLimits {
  final int messages;
  final int files;
  const _PlanLimits({required this.messages, required this.files});
}

class _PlanLimitsBundle {
  final _PlanLimits? plus;
  final _PlanLimits? pro;
  final _PlanLimits? free;
  const _PlanLimitsBundle({this.plus, this.pro, this.free});
}

// ---------- small shared widgets ----------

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

class _CycleInfoRow extends StatelessWidget {
  final DateTime? start;
  final DateTime? end;
  final DateTime? renews;

  const _CycleInfoRow({this.start, this.end, this.renews});

  @override
  Widget build(BuildContext context) {
    final items = <String>[];
    if (start != null || end != null) {
      final s = start != null ? _fmt(start!) : '—';
      final e = end != null ? _fmt(end!) : '—';
      items.add('Cycle: $s → $e');
    }
    if (renews != null) {
      items.add('Renews: ${_fmt(renews!)}');
    }

    if (items.isEmpty) return const SizedBox.shrink();

    return Text(
      items.join('   •   '),
      style: const TextStyle(color: Colors.white70, fontSize: 13),
    );
  }

  String _fmt(DateTime d) => '${d.year}-${_pad2(d.month)}-${_pad2(d.day)}';
  String _pad2(int n) => n < 10 ? '0$n' : '$n';
}