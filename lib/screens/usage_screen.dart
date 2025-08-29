// lib/screens/usage_screen.dart
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:edr_app/providers/chat_provider.dart';
import 'package:edr_app/services/purchase_service.dart';

class UsageScreen extends StatelessWidget {
  const UsageScreen({super.key});

  // Contact options for the Custom card
  static const String supportEmail = 'support@yourdomain.com';
  static const String whatsAppNumber = '+1234567890';

  // Limits just for display; your server enforces the real usage.
  static const Map<String, int> _messageLimits = {
    'free': 20,
    'plus': 60,
    'pro': 200,
  };

  static const Map<String, int> _fileUploadLimits = {
    'free': 5,
    'plus': 20,
    'pro': 70,
  };

  @override
  Widget build(BuildContext context) {
    final chatProvider = Provider.of<ChatProvider>(context);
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
                // Resolve current plan (server truth)
                String tier = 'free';
                if (snap.hasData && snap.data!.exists) {
                  final data = snap.data!.data()!;
                  final direct =
                      (data['plan'] as String?)?.trim().toLowerCase();
                  tier = direct ??
                      (data['meta'] != null
                          ? (((data['meta'] as Map?)?['meta'] as Map?)?['planId']
                                  as String?)
                              ?.trim()
                              .toLowerCase() ??
                              'free'
                          : 'free');
                }

                final msgLimit = _messageLimits[tier] ?? 0;
                final fileLimit = _fileUploadLimits[tier] ?? 0;

                return SingleChildScrollView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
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
                            const Divider(
                                color: Colors.white10,
                                height: 24,
                                thickness: 1),
                            _buildStatRow(
                              context,
                              icon: Icons.chat_bubble_outline_rounded,
                              label: 'Messages Sent',
                              currentValue: chatProvider.userMessageCount,
                              limit: msgLimit,
                            ),
                            const SizedBox(height: 16),
                            _buildStatRow(
                              context,
                              icon: Icons.upload_file_rounded,
                              label: 'Files Uploaded',
                              currentValue: chatProvider.fileUploadCount,
                              limit: fileLimit,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 32),

                      _buildSectionTitle('Explore Plans'),

                      // Free
                      _buildPricingPlanCard(
                        context,
                        planName: 'Free',
                        price: '€0/month',
                        features: [
                          _limitText(_messageLimits['free']),
                          _fileLimitText(_fileUploadLimits['free']),
                          'Basic AI features',
                        ],
                        buttonText:
                            tier == 'free' ? 'Current Plan' : 'Select',
                        buttonColor: Colors.grey,
                        onPressed: () => _showSnack(
                            context,
                            tier == 'free'
                                ? 'You\'re already on Free.'
                                : 'Switching handled by server.'),
                        isCurrentPlan: tier == 'free',
                      ),
                      const SizedBox(height: 24),

                      // Plus
                      _buildPricingPlanCard(
                        context,
                        planName: 'Plus',
                        price: '€9.99/month',
                        features: [
                          _limitText(_messageLimits['plus']),
                          _fileLimitText(_fileUploadLimits['plus']),
                          'Advanced AI features',
                          'Priority support',
                        ],
                        buttonText:
                            tier == 'plus' ? 'Current Plan' : 'Buy Plus',
                        buttonColor:
                            const Color.fromARGB(255, 255, 255, 255),
                        onPressed: () async {
                          try {
                            await PurchaseService.instance.purchasePlus();
                            _showSnack(
                                context,
                                'Purchase started. Your plan updates automatically after confirmation.');
                          } catch (e) {
                            _showSnack(context, 'Purchase failed: $e');
                          }
                        },
                        isCurrentPlan: tier == 'plus',
                      ),
                      const SizedBox(height: 24),

                      // Pro
                      _buildPricingPlanCard(
                        context,
                        planName: 'Pro',
                        price: '€29.99/month',
                        features: [
                          _limitText(_messageLimits['pro']),
                          _fileLimitText(_fileUploadLimits['pro']),
                          'Dedicated support',
                          'Advanced analytics',
                        ],
                        buttonText:
                            tier == 'pro' ? 'Current Plan' : 'Buy Pro',
                        buttonColor:
                            const Color.fromARGB(255, 255, 255, 255),
                        onPressed: () async {
                          try {
                            await PurchaseService.instance.purchasePro();
                            _showSnack(
                                context,
                                'Purchase started. Your plan updates automatically after confirmation.');
                          } catch (e) {
                            _showSnack(context, 'Purchase failed: $e');
                          }
                        },
                        isCurrentPlan: tier == 'pro',
                      ),
                      const SizedBox(height: 24),

                      // Custom card (contact us)
                      _buildCustomPlanCard(context),
                      const SizedBox(height: 32),
                    ],
                  ),
                );
              },
            ),
    );
  }

  // ---- Helpers ----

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

  static String _limitText(int? n) =>
      n == null || n < 0 ? 'Unlimited messages' : '$n messages';
  static String _fileLimitText(int? n) =>
      n == null || n < 0 ? 'Unlimited file uploads' : '$n file uploads';

  static void _showSnack(BuildContext context, String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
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
    final String displayLimit = limit == -1 ? 'Unlimited' : '$limit';
    final double progress =
        limit == -1 || limit == 0 ? 0 : currentValue / limit;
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
        if (limit != -1)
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
    required VoidCallback onPressed,
    bool isCurrentPlan = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(24.0),
      decoration: BoxDecoration(
        color:
            isCurrentPlan ? const Color(0xFF2C2C2C) : const Color(0xFF1F1F1F),
        borderRadius: BorderRadius.circular(18.0),
        border: isCurrentPlan
            ? Border.all(color: buttonColor, width: 2.0)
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
            style: TextStyle(
              color: buttonColor,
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
                                  fontWeight: FontWeight.w400),
                            ),
                          ),
                        ],
                      ),
                    ))
                .toList(),
          ),
          const SizedBox(height: 32),
          Center(
            child: ElevatedButton(
              onPressed: onPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    isCurrentPlan ? buttonColor.withOpacity(0.3) : buttonColor,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12.0),
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 40, vertical: 16),
                elevation: isCurrentPlan ? 0 : 5,
                side: isCurrentPlan
                    ? BorderSide(color: buttonColor, width: 1.5)
                    : BorderSide.none,
              ),
              child: Text(
                buttonText,
                style: TextStyle(
                  color: isCurrentPlan
                      ? buttonColor
                      : const Color.fromARGB(255, 0, 0, 0),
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

  Widget _buildCustomPlanCard(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24.0),
      decoration: BoxDecoration(
        color: const Color(0xFF1F1F1F),
        borderRadius: BorderRadius.circular(18.0),
        border: Border.all(color: Colors.white.withOpacity(0.1), width: 1.0),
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
          const Text(
            'Custom Plan',
            style: TextStyle(
              color: Colors.white,
              fontSize: 26,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Need a tailored plan? Get in touch and we’ll set you up.',
            style: TextStyle(color: Colors.white70, fontSize: 16),
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              OutlinedButton.icon(
                onPressed: () =>
                    _showSnack(context, 'Compose email to $supportEmail'),
                icon: const Icon(Icons.email_outlined),
                label: Text(supportEmail),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white24),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () =>
                    _showSnack(context, 'Open WhatsApp: $whatsAppNumber'),
                icon: const Icon(Icons.chat_bubble_outline),
                label: Text(whatsAppNumber),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white24),
                ),
              ),
            ],
          ),
        ],
      ),
    );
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