// lib/screens/usage_screen.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:edr_app/providers/chat_provider.dart'; // Ensure this path is correct

class UsageScreen extends StatelessWidget {
  const UsageScreen({super.key});

  // Placeholder for current plan type (in a real app, this would come from user data)
  final String _currentPlanType =
      'Free Tier'; // Can be 'Free Tier', 'Pro Subscriber', 'Premium Enterprise'

  // Define limits for each plan (placeholders)
  Map<String, int> get _messageLimits => {
        'Free Tier': 20,
        'Pro Subscriber': 60,
        'Premium Enterprise': 200,
      };

  Map<String, int> get _fileUploadLimits => {
        'Free Tier': 5,
        'Pro Subscriber': 20,
        'Premium Enterprise': 70,
      };

  @override
  Widget build(BuildContext context) {
    final chatProvider = Provider.of<ChatProvider>(context);

    // Get current plan limits
    final int currentMessageLimit = _messageLimits[_currentPlanType] ?? 0;
    final int currentFileUploadLimit = _fileUploadLimits[_currentPlanType] ?? 0;

    return Scaffold(
      backgroundColor:
          const Color(0xFF121212), // Deeper, professional dark background
      appBar: AppBar(
        backgroundColor: const Color(0xFF121212), // Match Scaffold background
        elevation: 0, // Remove shadow for a flatter look
        title: const Text(
          'Usage Statistics',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600, // Slightly bolder font for title
            fontSize: 24, // Larger title font size
            letterSpacing: 0.5,
          ),
        ),
        centerTitle: true, // Align title to start
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(
            horizontal: 20.0, vertical: 16.0), // More horizontal padding
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Current Usage Statistics Section
            _buildSectionTitle('Your Usage'), // New section title style
            Container(
              padding: const EdgeInsets.all(24.0), // Increased padding
              decoration: BoxDecoration(
                color: const Color(0xFF1F1F1F), // Card background
                borderRadius:
                    BorderRadius.circular(18.0), // More rounded corners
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
                    'Current Plan: $_currentPlanType',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const Divider(
                      color: Colors.white10,
                      height: 24,
                      thickness: 1), // Subtle divider
                  _buildStatRow(
                    context,
                    icon: Icons.chat_bubble_outline_rounded,
                    label: 'Messages Sent',
                    currentValue: chatProvider.userMessageCount,
                    limit: currentMessageLimit,
                  ),
                  const SizedBox(height: 16),
                  _buildStatRow(
                    context,
                    icon: Icons.upload_file_rounded,
                    label: 'Files Uploaded',
                    currentValue: chatProvider.fileUploadCount,
                    limit: currentFileUploadLimit,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32),

            // Pricing Plans Section
            _buildSectionTitle('Explore Plans'), // New section title style
            _buildPricingPlanCard(
              context,
              planName: 'Free Tier',
              price: '€0/month',
              features: [
                '${_messageLimits['Free Tier'] == -1 ? 'Unlimited' : _messageLimits['Free Tier']} messages',
                '${_fileUploadLimits['Free Tier'] == -1 ? 'Unlimited' : _fileUploadLimits['Free Tier']} file uploads',
                'Basic AI features',
              ],
              buttonText: 'Current Plan',
              buttonColor: Colors.grey, // Muted color for current plan
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                      content: Text('You are currently on the Free Tier.')),
                );
              },
              isCurrentPlan: true, // Mark as current plan
            ),
            const SizedBox(height: 24), // Consistent spacing between cards

            _buildPricingPlanCard(
              context,
              planName: 'Pro Subscriber', // Renamed from Plus Subscriber
              price: '€9.99/month',
              features: [
                '${_messageLimits['Pro Subscriber'] == -1 ? 'Unlimited' : _messageLimits['Pro Subscriber']} messages',
                '${_fileUploadLimits['Pro Subscriber'] == -1 ? 'Unlimited' : _fileUploadLimits['Pro Subscriber']} file uploads',
                'Advanced AI features',
                'Priority support',
              ],
              buttonText: 'Upgrade Now', // Changed button text for clarity
              buttonColor:
                  const Color.fromARGB(255, 255, 255, 255), // Vibrant blue
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                      content: Text('Redirecting to subscription page...')),
                );
              },
            ),
            const SizedBox(height: 24),

            _buildPricingPlanCard(
              context,
              planName: 'Premium Enterprise', // Renamed from Pro Subscriber
              price: '€29.99/month',
              features: [
                '${_messageLimits['Premium Enterprise'] == -1 ? 'Unlimited' : _messageLimits['Premium Enterprise']} messages',
                '${_fileUploadLimits['Premium Enterprise'] == -1 ? 'Unlimited' : _fileUploadLimits['Premium Enterprise']} file uploads',
                'Dedicated support',
                'On-premise deployment options',
                'Advanced data analytics',
              ],
              buttonText: 'Contact Sales', // Changed button text for clarity
              buttonColor:
                  const Color.fromARGB(255, 255, 255, 255), // Vibrant green
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Opening contact form...')),
                );
              },
            ),
            const SizedBox(height: 32), // Extra space at the bottom
          ],
        ),
      ),
    );
  }

  // --- Helper Methods for Building Sections ---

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
    final Color progressColor = progress > 0.8
        ? Colors.redAccent
        : Colors.blueAccent; // Red for high usage

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: Colors.white70, size: 28), // Slightly muted icon
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                style: TextStyle(color: Colors.grey[400], fontSize: 16),
              ),
            ),
            Text(
              '$currentValue/$displayLimit', // Current value / Total limit
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22, // Slightly smaller to fit better
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        if (limit != -1) // Only show progress bar if there's a limit
          Padding(
            padding:
                const EdgeInsets.only(left: 44.0, top: 8.0), // Align with text
            child: LinearProgressIndicator(
              value:
                  progress.clamp(0.0, 1.0), // Ensure value is between 0 and 1
              backgroundColor: Colors.grey[700],
              valueColor: AlwaysStoppedAnimation<Color>(progressColor),
              minHeight: 8,
              borderRadius: BorderRadius.circular(4), // Rounded progress bar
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
    bool isCurrentPlan = false, // New parameter for current plan styling
  }) {
    return Container(
      padding: const EdgeInsets.all(24.0), // Increased padding
      decoration: BoxDecoration(
        color: isCurrentPlan
            ? const Color(0xFF2C2C2C)
            : const Color(0xFF1F1F1F), // Different background for current plan
        borderRadius: BorderRadius.circular(18.0), // More rounded corners
        border: isCurrentPlan
            ? Border.all(
                color: buttonColor,
                width: 2.0) // Highlight border for current plan
            : Border.all(
                color: Colors.white.withOpacity(0.1),
                width: 1.0), // Subtle border
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(
                isCurrentPlan ? 0.6 : 0.4), // Stronger shadow for current
            spreadRadius: isCurrentPlan ? 3 : 2, // More spread for current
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
            style: TextStyle(
              color: Colors.white,
              fontSize: 26, // Larger plan name
              fontWeight: FontWeight.w700, // Bolder
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            price,
            style: TextStyle(
              color: buttonColor, // Price color matches button color
              fontSize: 36, // Larger price
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 20), // More spacing
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: features
                .map((feature) => Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: 6.0), // More vertical padding for features
                      child: Row(
                        children: [
                          Icon(Icons.check_circle_outline_rounded,
                              color: Colors.greenAccent[400],
                              size: 22), // Brighter green, rounded
                          const SizedBox(width: 12), // More spacing
                          Expanded(
                            child: Text(
                              feature,
                              style: TextStyle(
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
          const SizedBox(height: 32), // More spacing before button
          Center(
            child: ElevatedButton(
              onPressed: onPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor: isCurrentPlan
                    ? buttonColor.withOpacity(0.3)
                    : buttonColor, // Muted for current, solid for others
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12.0), // Rounded button
                ),
                padding: const EdgeInsets.symmetric(
                    horizontal: 40, vertical: 16), // Larger button
                elevation: isCurrentPlan
                    ? 0
                    : 5, // No shadow for current, subtle shadow for others
                side: isCurrentPlan
                    ? BorderSide(color: buttonColor, width: 1.5)
                    : BorderSide.none, // Border for current plan button
              ),
              child: Text(
                buttonText,
                style: TextStyle(
                  color: isCurrentPlan
                      ? buttonColor
                      : const Color.fromARGB(255, 0, 0,
                          0), // Text color matches button color for current, white for others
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
