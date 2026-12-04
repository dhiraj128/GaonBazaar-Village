import 'package:flutter/material.dart';
import 'colors.dart';

/// Shared expandable Bank Account vs UPI ID payout setup widget for Vendors and Runners.
/// Keeps both tabs' controllers intact across toggles and shows honest status terminology.
class PartnerPayoutMethodSection extends StatelessWidget {
  final bool isHindi;
  final bool isUpiMode;
  final ValueChanged<bool> onModeChanged;
  final bool isBusinessPartner;
  final bool isHolderPrefilledFromAadhaar;
  final TextEditingController holderController;
  final TextEditingController accountNumberController;
  final TextEditingController confirmAccountController;
  final TextEditingController ifscController;
  final TextEditingController upiController;
  final bool isLookingUpIfsc;
  final String? resolvedBankName;
  final String? resolvedBranchName;
  final String? ifscStatusMessage;
  final String verificationStatusCode;
  final VoidCallback? onChanged;

  const PartnerPayoutMethodSection({
    super.key,
    required this.isHindi,
    required this.isUpiMode,
    required this.onModeChanged,
    this.isBusinessPartner = true,
    this.isHolderPrefilledFromAadhaar = false,
    required this.holderController,
    required this.accountNumberController,
    required this.confirmAccountController,
    required this.ifscController,
    required this.upiController,
    this.isLookingUpIfsc = false,
    this.resolvedBankName,
    this.resolvedBranchName,
    this.ifscStatusMessage,
    this.verificationStatusCode = 'NOT_CONFIGURED',
    this.onChanged,
  });

  static String formatHonestStatus(String code, {required bool isHindi}) {
    switch (code.trim().toUpperCase()) {
      case 'DETAILS_SAVED':
        return isHindi ? 'विवरण सहेजा गया' : 'Details Saved';
      case 'VERIFICATION_IN_PROGRESS':
        return isHindi ? 'सत्यापन प्रक्रिया में है' : 'Verification in Progress';
      case 'VERIFIED':
        return isHindi ? 'सत्यापित' : 'Verified';
      case 'CORRECTION_REQUIRED':
      case 'REJECTED':
        return isHindi ? 'कृपया अपने विवरण की जांच व सुधार करें' : 'Please Correct Your Details';
      case 'PENDING_VERIFICATION':
      case 'PENDING_MANUAL_REVIEW':
      default:
        return isHindi ? 'सत्यापन लंबित' : 'Pending Verification';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isHi = isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final acct = accountNumberController.text.trim();
    final confirmAcct = confirmAccountController.text.trim();
    final acctMismatch = acct.isNotEmpty && confirmAcct.isNotEmpty && acct != confirmAcct;
    final statusLabel = formatHonestStatus(verificationStatusCode, isHindi: isHi);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          isHi ? 'अपना भुगतान (पेआउट) तरीका चुनें' : 'Choose Your Payout Method',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Text(
          isHi
              ? 'ग्राहकों या डिलीवरी कमाई के लिए बैंक खाता या यूपीआई आईडी में से कोई एक चुनें।'
              : 'Select either Bank Account or UPI ID to receive your earnings securely.',
          style: TextStyle(
            fontSize: 13,
            color: isDark ? Colors.white70 : Colors.black54,
          ),
        ),
        const SizedBox(height: 16),

        // Card 1: Bank Account Accordion
        _AccordionMethodCard(
          key: const Key('payout_option_bank'),
          title: isHi ? 'बैंक खाता (NEFT / IMPS)' : 'Bank Account',
          subtitle: isHi ? 'बैंक खाता संख्या और IFSC कोड से भुगतान पाएं' : 'Receive direct bank transfers via IFSC',
          icon: Icons.account_balance_outlined,
          isSelected: !isUpiMode,
          isDark: isDark,
          onSelect: () => onModeChanged(false),
          expandedChild: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Divider(height: 20),
              TextField(
                key: const Key('payout_holder_name_field'),
                controller: holderController,
                onChanged: (_) => onChanged?.call(),
                decoration: InputDecoration(
                  labelText: isHi ? 'खाताधारक का नाम *' : 'Account Holder Name *',
                  helperText: isHolderPrefilledFromAadhaar
                      ? (isHi ? 'आधार सत्यापित नाम से स्वतः भरा गया' : 'Pre-filled from verified Aadhaar legal name')
                      : null,
                  prefixIcon: const Icon(Icons.person_outline),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('payout_account_number_field'),
                controller: accountNumberController,
                keyboardType: TextInputType.number,
                onChanged: (_) => onChanged?.call(),
                decoration: InputDecoration(
                  labelText: isHi ? 'बैंक खाता संख्या *' : 'Account Number *',
                  prefixIcon: const Icon(Icons.numbers),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('payout_confirm_account_field'),
                controller: confirmAccountController,
                keyboardType: TextInputType.number,
                onChanged: (_) => onChanged?.call(),
                decoration: InputDecoration(
                  labelText: isHi ? 'बैंक खाता संख्या पुनः दर्ज करें *' : 'Re-enter Account Number *',
                  prefixIcon: const Icon(Icons.check_circle_outline),
                  errorText: acctMismatch
                      ? (isHi ? 'दोनों खाता संख्याएं मेल नहीं खा रहीं' : 'Account numbers do not match')
                      : null,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('payout_ifsc_field'),
                controller: ifscController,
                textCapitalization: TextCapitalization.characters,
                maxLength: 11,
                onChanged: (_) => onChanged?.call(),
                decoration: InputDecoration(
                  labelText: isHi ? 'IFSC कोड *' : 'IFSC Code *',
                  hintText: 'SBIN0001234',
                  counterText: '',
                  prefixIcon: const Icon(Icons.domain_outlined),
                  suffixIcon: isLookingUpIfsc
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : null,
                  border: const OutlineInputBorder(),
                ),
              ),
              if (resolvedBankName != null && resolvedBankName!.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: GBColors.success.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: GBColors.success.withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.account_balance, color: GBColors.success, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          resolvedBranchName != null && resolvedBranchName!.trim().isNotEmpty
                              ? '${resolvedBankName!} • ${resolvedBranchName!}'
                              : resolvedBankName!,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: GBColors.success),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (ifscStatusMessage != null && ifscStatusMessage!.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  ifscStatusMessage!,
                  style: const TextStyle(fontSize: 11.5, color: Colors.orange),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Card 2: UPI ID Accordion
        _AccordionMethodCard(
          key: const Key('payout_option_upi'),
          title: isBusinessPartner
              ? (isHi ? 'बिजनेस यूपीआई आईडी (UPI ID)' : 'Business UPI ID')
              : (isHi ? 'यूपीआई आईडी (UPI ID)' : 'UPI ID'),
          subtitle: isHi ? 'जैसे: shopkeeper@oksbi या partner@paytm' : 'e.g. name@oksbi or partner@ybl',
          icon: Icons.currency_rupee_rounded,
          isSelected: isUpiMode,
          isDark: isDark,
          onSelect: () => onModeChanged(true),
          expandedChild: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Divider(height: 20),
              TextField(
                key: const Key('payout_upi_field'),
                controller: upiController,
                keyboardType: TextInputType.emailAddress,
                onChanged: (_) => onChanged?.call(),
                decoration: InputDecoration(
                  labelText: isBusinessPartner
                      ? (isHi ? 'व्यावसायिक यूपीआई आईडी *' : 'Business UPI ID *')
                      : (isHi ? 'यूपीआई आईडी *' : 'UPI ID *'),
                  hintText: 'partner@oksbi',
                  prefixIcon: const Icon(Icons.alternate_email),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                isHi
                    ? 'यूपीआई आईडी की पुष्टि एडमिन द्वारा पेआउट से पहले की जाती है।'
                    : 'Your UPI ID is checked for format and verified during Admin approval.',
                style: const TextStyle(fontSize: 11.5, color: Colors.grey),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Honest Payout Verification Note
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.amber.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.amber.shade600),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, color: Colors.amber.shade900, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isHi ? 'स्थिति: $statusLabel' : 'Status: $statusLabel',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                        color: Colors.amber.shade900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isHi
                          ? 'आपके विवरण सहेजे जाते हैं और सुपर एडमिन द्वारा स्वीकृति के बाद पेआउट के लिए सक्रिय होते हैं।'
                          : 'Submitted payout details remain Pending Verification until reviewed during approval.',
                      style: TextStyle(fontSize: 11.5, color: Colors.amber.shade900, height: 1.3),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AccordionMethodCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final bool isSelected;
  final bool isDark;
  final VoidCallback onSelect;
  final Widget expandedChild;

  const _AccordionMethodCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.isSelected,
    required this.isDark,
    required this.onSelect,
    required this.expandedChild,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isSelected ? GBColors.primary : (isDark ? Colors.white12 : Colors.grey.shade300),
          width: isSelected ? 2 : 1,
        ),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: onSelect,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(
                    isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: isSelected ? GBColors.primary : Colors.grey,
                  ),
                  const SizedBox(width: 10),
                  Icon(icon, color: isSelected ? GBColors.primary : Colors.grey.shade700),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isSelected)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: expandedChild,
            ),
        ],
      ),
    );
  }
}
