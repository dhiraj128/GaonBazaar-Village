import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import '../state/vendor_state.dart';
import 'vendor_dashboard_screen.dart';
import 'vendor_auth_screen.dart';
import 'vendor_onboarding_wizard.dart';
import 'vendor_language_selection_screen.dart';

class VendorPendingApprovalScreen extends StatefulWidget {
  const VendorPendingApprovalScreen({super.key});

  @override
  State<VendorPendingApprovalScreen> createState() => _VendorPendingApprovalScreenState();
}

class _VendorPendingApprovalScreenState extends State<VendorPendingApprovalScreen> {
  bool _isChecking = false;

  Future<void> _checkStatus(VendorAppState state) async {
    setState(() => _isChecking = true);
    await state.refreshAndValidateSession();
    if (!mounted) return;
    setState(() => _isChecking = false);

    if (state.authToken == null || state.currentUser == null) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const VendorAuthScreen()),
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

    if (state.isStoreApproved && !state.isRejected) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            state.isHindi ? 'बधाई! आपकी दुकान स्वीकृत हो चुकी है।' : 'Congratulations! Your store is approved.',
          ),
          backgroundColor: GBColors.success,
        ),
      );
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const VendorDashboardScreen()),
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
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final store = state.myStore;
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
        ? (isHi ? 'अकाउंट बंद / रोका गया' : 'Account Restricted')
        : (isRejected
            ? (isHi ? 'फॉर्म नामंज़ूर — सुधार की ज़रूरत' : 'Correction Needed')
            : (isHi ? 'आपका फॉर्म सफलतापूर्वक भेज दिया गया' : 'Registration Submitted Successfully'));
    final String subtitle = isSuspended
        ? (state.suspensionReason?.trim().isNotEmpty == true
            ? state.suspensionReason!
            : (isHi
                ? 'एडमिन द्वारा यह दुकानदार अकाउंट अभी रोका गया है। ज़्यादा जानकारी के लिए मदद टीम से बात करें।'
                : 'This vendor account has been suspended by administration. You cannot receive orders until reinstated.'))
        : (isRejected
            ? (reasonText.isNotEmpty
                ? (isHi
                    ? 'वजह: $reasonText'
                    : 'Admin Note: $reasonText')
                : (isHi
                    ? 'सुपर एडमिन ने आपके फॉर्म में सुधार करने को कहा है। कृपया जानकारी ठीक करके दोबारा भेजें।'
                    : 'Super Admin requested corrections in your application. Please edit and resubmit.'))
            : (isHi
                ? 'आपकी दुकान और आधार की जानकारी सफलतापूर्वक जमा हो गई है। एडमिन जाँच में आमतौर पर 1–2 दिन लगते हैं।'
                : 'Your store registration and KYC details have been submitted for Pending Admin Review. Verification typically takes 1–2 working days.'));

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(
          isSuspended
              ? (isHi ? 'अकाउंट की स्थिति' : 'Account Status')
              : (isHi ? 'दुकान जाँच की स्थिति' : 'Store Verification Status'),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.language_outlined),
            tooltip: isHi ? 'भाषा बदलें' : 'Change Language',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const VendorLanguageSelectionScreen(fromSettings: true),
                ),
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
              if (store != null && !isSuspended)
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
                        isHi ? 'भेजी गई दुकान की जानकारी:' : 'Submitted Store Summary:',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                      const Divider(height: 20),
                      _infoRow(isHi ? 'दुकान का नाम' : 'Shop Name', store.shopName),
                      _infoRow(
                        state.isManualKycSubmitted && !state.isAadhaarVerified
                            ? (isHi ? 'लिखा गया नाम' : 'Submitted Owner')
                            : (isHi ? 'जाँचा गया नाम' : 'Verified Owner'),
                        state.submittedIdentityName ?? store.ownerName,
                      ),
                      _infoRow(
                        isHi ? 'पहचान की जाँच' : 'Identity Status',
                        state.isAadhaarVerified
                            ? (isHi ? 'आधार QR से जाँच हो गई' : 'UIDAI QR Verified')
                            : (state.isManualKycSubmitted
                                ? (isHi ? 'कागज़ात जमा • एडमिन जाँच बाकी' : 'Manual Docs • Pending Review')
                                : (isHi ? 'जाँच बाकी है' : 'Pending Review')),
                      ),
                      _infoRow(isHi ? 'कैटेगरी' : 'Category', store.category),
                      _infoRow(isHi ? 'गाँव / इलाका' : 'Village / Area', store.village),
                      _infoRow(
                        isHi ? 'पेमेंट मिलने का तरीका' : 'Payout Method',
                        state.hasPayoutConfigured
                            ? state.payoutSummaryText
                            : (isHi ? 'जाँच बाकी' : 'Pending Review'),
                      ),
                      _infoRow(
                        isHi ? 'मंज़ूरी की स्थिति' : 'Approval Status',
                        isRejected
                            ? (isHi ? 'सुधार की ज़रूरत' : 'Correction Needed')
                            : (isHi ? 'एडमिन जाँच बाकी है' : 'Pending Admin Review'),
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
                        ? 'मदद के लिए ईमेल: support@apnagaonbazaar.in'
                        : 'Support Email: support@apnagaonbazaar.in',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                )
              else if (isRejected)
                GBPrimaryButton(
                  label: isHi ? 'सुधार करके दोबारा भेजें' : 'Edit & Resubmit',
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(builder: (_) => const VendorOnboardingWizard()),
                    );
                  },
                )
              else
                GBPrimaryButton(
                  label: _isChecking
                      ? (isHi ? 'जाँच हो रही है...' : 'Checking...')
                      : (isHi ? 'मंज़ूरी की स्थिति देखें' : 'Check Approval Status'),
                  onPressed: _isChecking ? null : () => _checkStatus(state),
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
          Expanded(
            flex: 2,
            child: Text(label, style: const TextStyle(fontSize: 13, color: Colors.grey)),
          ),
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
