import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import '../state/runner_state.dart';
import 'runner_dashboard_screen.dart';
import 'runner_auth_screen.dart';
import 'runner_language_selection_screen.dart';
import 'runner_onboarding_wizard.dart';

class RunnerPendingApprovalScreen extends StatefulWidget {
  const RunnerPendingApprovalScreen({super.key});

  @override
  State<RunnerPendingApprovalScreen> createState() => _RunnerPendingApprovalScreenState();
}

class _RunnerPendingApprovalScreenState extends State<RunnerPendingApprovalScreen> {
  bool _isChecking = false;

  Future<void> _checkStatus(RunnerAppState state) async {
    setState(() => _isChecking = true);
    await state.refreshAndValidateSession();
    if (!mounted) return;
    setState(() => _isChecking = false);

    if (state.authToken == null || state.currentUser == null) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const RunnerAuthScreen()),
        (r) => false,
      );
      return;
    }

    if (state.isSuspended) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            state.isHindi
                ? 'आपका खाता फिलहाल निलंबित है। सहायता टीम से संपर्क करें।'
                : 'Your account is currently suspended. Please contact support.',
          ),
          backgroundColor: GBColors.error,
        ),
      );
      return;
    }

    if (state.isApproved && !state.isRejected) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            state.isHindi ? 'बधाई! आपकी प्रोफ़ाइल स्वीकृत हो चुकी है।' : 'Congratulations! Your profile is approved.',
          ),
          backgroundColor: GBColors.success,
        ),
      );
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const RunnerDashboardScreen()),
      );
    } else if (state.isRejected) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            state.isHindi
                ? 'कृपया आवेदन में बताए गए सुधार कर पुनः सबमिट करें।'
                : 'Please review the rejection notes and resubmit your details.',
          ),
          backgroundColor: GBColors.error,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            state.isHindi
                ? 'आवेदन अभी समीक्षाधीन है। सत्यापन में 1–2 कार्य दिवस लगते हैं।'
                : 'Application is under review. Verification typically takes 1–2 working days.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final profile = state.runnerProfile;
    final isSuspended = state.isSuspended;
    final isRejected = !isSuspended && state.isRejected;
    final reasonText = (state.rejectionReason ?? '').trim();

    final Color accentColor = isSuspended
        ? Colors.red.shade800
        : (isRejected ? Colors.red : Colors.amber.shade800);
    final IconData statusIcon = isSuspended
        ? Icons.block_rounded
        : (isRejected ? Icons.cancel_outlined : Icons.hourglass_top_rounded);
    final String heading = isSuspended
        ? (isHi ? 'खाता प्रतिबंधित / निलंबित' : 'Account Restricted')
        : (isRejected
            ? (isHi ? 'आवेदन अस्वीकृत — सुधार आवश्यक' : 'Correction Needed')
            : (isHi ? 'पंजीकरण सफलतापूर्वक सबमिट हुआ' : 'Registration Submitted Successfully'));
    final String subtitle = isSuspended
        ? (state.suspensionReason?.trim().isNotEmpty == true
            ? state.suspensionReason!
            : (isHi
                ? 'प्रशासन द्वारा इस डिलीवरी पार्टनर खाते को अस्थायी रूप से निलंबित किया गया है।'
                : 'This delivery partner account has been suspended by administration.'))
        : (isRejected
            ? (reasonText.isNotEmpty
                ? (isHi ? 'अस्वीकृति कारण: $reasonText' : 'Admin Note: $reasonText')
                : (isHi
                    ? 'सुपर एडमिन द्वारा आवेदन में सुधार आवश्यक बताया गया है।'
                    : 'Super Admin requested corrections in your application.'))
            : (isHi
                ? 'आपका डिलीवरी साथी पंजीकरण और आधार पहचान जानकारी सफलतापूर्वक सबमिट हो चुकी है। सुपर एडमिन समीक्षा में आमतौर पर 1–2 कार्य दिवस लगते हैं।'
                : 'Your partner registration and Aadhaar identity details have been submitted for Pending Admin Review. Verification typically takes 1–2 working days.'));

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(
          isSuspended
              ? (isHi ? 'खाता स्थिति' : 'Account Status')
              : (isHi ? 'पार्टनर सत्यापन स्थिति' : 'Partner Verification Status'),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.language_outlined),
            tooltip: isHi ? 'भाषा बदलें' : 'Change Language',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const RunnerLanguageSelectionScreen(fromSettings: true),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded),
            tooltip: isHi ? 'लॉग आउट' : 'Sign Out',
            onPressed: () async {
              await state.logout();
              if (!context.mounted) return;
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const RunnerAuthScreen()),
                (r) => false,
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 16),
              Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(statusIcon, color: accentColor, size: 46),
              ),
              const SizedBox(height: 18),
              Text(
                heading,
                style: GBTypography.displayLarge(context).copyWith(
                  color: accentColor,
                  fontSize: 22,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                subtitle,
                style: GBTypography.bodyMedium(context),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              if (profile != null && !isSuspended)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isHi ? 'पंजीकृत साथी विवरण:' : 'Submitted Partner Summary:',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                      const Divider(height: 20),
                      _infoRow(
                        state.isManualKycSubmitted && !state.isAadhaarVerified
                            ? (isHi ? 'पंजीकृत नाम' : 'Submitted Name')
                            : (isHi ? 'सत्यापित नाम' : 'Verified Name'),
                        state.submittedIdentityName ?? profile['full_name']?.toString() ?? '-',
                      ),
                      _infoRow(
                        isHi ? 'पहचान स्थिति' : 'Identity Status',
                        state.isAadhaarVerified
                            ? (isHi ? 'यूआईडीएआई क्यूआर सत्यापित' : 'UIDAI QR Verified')
                            : (state.isManualKycSubmitted
                                ? (isHi ? 'मैनुअल दस्तावेज़ • एडमिन समीक्षा लंबित' : 'Manual Docs • Pending Review')
                                : (isHi ? 'समीक्षा लंबित' : 'Pending Review')),
                      ),
                      _infoRow(isHi ? 'वाहन प्रकार' : 'Vehicle Type', profile['vehicle_type']?.toString() ?? '-'),
                      if (state.serviceAreaVillage.isNotEmpty)
                        _infoRow(
                          isHi ? 'डिलीवरी क्षेत्र' : 'Delivery Area',
                          isHi ? '${state.serviceAreaVillage} (8 किमी)' : '${state.serviceAreaVillage} (8 km)',
                        ),
                      _infoRow(
                        isHi ? 'भुगतान विवरण' : 'Payout Method',
                        state.hasPayoutConfigured
                            ? state.payoutSummaryText
                            : (isHi ? 'समीक्षाधीन' : 'Pending Review'),
                      ),
                      _infoRow(
                        isHi ? 'अनुमोदन स्थिति' : 'Approval Status',
                        isRejected
                            ? (isHi ? 'सुधार आवश्यक' : 'Correction Needed')
                            : (isHi ? 'एडमिन समीक्षा लंबित' : 'Pending Admin Review'),
                        color: accentColor,
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 28),
              if (isSuspended)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.red.shade300),
                  ),
                  child: Text(
                    isHi
                        ? 'सहायता संपर्क: support@apnagaonbazaar.in'
                        : 'Support Email: support@apnagaonbazaar.in',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                )
              else if (isRejected)
                GBPrimaryButton(
                  label: isHi ? 'विवरण सुधारें व पुनः सबमिट करें' : 'Edit & Resubmit',
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(builder: (_) => const RunnerOnboardingWizard()),
                    );
                  },
                )
              else
                GBPrimaryButton(
                  label: _isChecking
                      ? (isHi ? 'जांच जारी है...' : 'Checking...')
                      : (isHi ? 'स्थिति पुनः जांचें' : 'Check Approval Status'),
                  onPressed: _isChecking ? null : () => _checkStatus(state),
                ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                icon: const Icon(Icons.logout, size: 18),
                label: Text(isHi ? 'लॉग आउट करें' : 'Sign Out'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () async {
                  await state.logout();
                  if (!context.mounted) return;
                  Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const RunnerAuthScreen()),
                    (r) => false,
                  );
                },
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 2, child: Text(label, style: const TextStyle(fontSize: 13, color: Colors.grey))),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
