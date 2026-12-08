import 'package:flutter/material.dart';
import 'colors.dart';

/// Canonical public compliance and support URLs hosted on www.apnagaonbazaar.in.
class GBLegalUrls {
  static const String privacyPolicy = 'https://www.apnagaonbazaar.in/privacy-policy';
  static const String terms = 'https://www.apnagaonbazaar.in/terms';
  static const String refundPolicy = 'https://www.apnagaonbazaar.in/refund-policy';
  static const String cancellationPolicy = 'https://www.apnagaonbazaar.in/cancellation-policy';
  static const String paymentPolicy = 'https://www.apnagaonbazaar.in/payment-policy';
  static const String vendorSettlementPolicy = 'https://www.apnagaonbazaar.in/vendor-settlement-policy';
  static const String deleteAccount = 'https://www.apnagaonbazaar.in/delete-account';
  static const String contactSupport = 'https://www.apnagaonbazaar.in/contact';
}

/// Compact clickable legal footer shown on authentication screens across all apps.
class GBLegalAuthFooter extends StatelessWidget {
  final bool isHindi;
  final Future<void> Function(String url) onOpenUrl;

  const GBLegalAuthFooter({
    super.key,
    required this.isHindi,
    required this.onOpenUrl,
  });

  @override
  Widget build(BuildContext context) {
    final mutedColor = Theme.of(context).brightness == Brightness.dark
        ? GBColors.textSecondaryDark
        : GBColors.textSecondaryLight;

    Widget linkBtn(String label, String url) {
      return InkWell(
        onTap: () => onOpenUrl(url),
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: GBColors.primary,
              decoration: TextDecoration.underline,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          Text(
            isHindi
                ? 'आगे बढ़कर आप हमारी नियम और शर्तें व प्राइवेसी पॉलिसी से सहमत होते हैं।'
                : 'By continuing, you agree to our Terms & Conditions and Privacy Policy.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11.5, color: mutedColor),
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              linkBtn(isHindi ? 'प्राइवेसी पॉलिसी' : 'Privacy Policy', GBLegalUrls.privacyPolicy),
              Text('•', style: TextStyle(color: mutedColor, fontSize: 12)),
              linkBtn(isHindi ? 'नियम और शर्तें' : 'Terms', GBLegalUrls.terms),
              Text('•', style: TextStyle(color: mutedColor, fontSize: 12)),
              linkBtn(isHindi ? 'मदद और संपर्क' : 'Support', GBLegalUrls.contactSupport),
            ],
          ),
        ],
      ),
    );
  }
}

/// Reusable card exposing public web legal, deletion, and support links in settings/dashboards.
class GBLegalLinksCard extends StatelessWidget {
  final bool isHindi;
  final Future<void> Function(String url) onOpenUrl;

  const GBLegalLinksCard({
    super.key,
    required this.isHindi,
    required this.onOpenUrl,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = isDark ? GBColors.borderDark : GBColors.borderLight;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ListTile(
            dense: true,
            leading: const Icon(Icons.privacy_tip_outlined, color: GBColors.primary, size: 20),
            title: Text(
              isHindi ? 'ऑनलाइन प्राइवेसी पॉलिसी' : 'Privacy Policy (Web)',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            trailing: const Icon(Icons.open_in_new_rounded, size: 17, color: Colors.grey),
            onTap: () => onOpenUrl(GBLegalUrls.privacyPolicy),
          ),
          Divider(height: 1, indent: 52, color: borderColor),
          ListTile(
            dense: true,
            leading: const Icon(Icons.gavel_outlined, color: GBColors.primary, size: 20),
            title: Text(
              isHindi ? 'नियम और शर्तें' : 'Terms & Conditions',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            trailing: const Icon(Icons.open_in_new_rounded, size: 17, color: Colors.grey),
            onTap: () => onOpenUrl(GBLegalUrls.terms),
          ),
          Divider(height: 1, indent: 52, color: borderColor),
          ListTile(
            dense: true,
            leading: const Icon(Icons.currency_rupee_outlined, color: GBColors.primary, size: 20),
            title: Text(
              isHindi ? 'रिफंड और वापसी नीति' : 'Refund & Return Policy',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            trailing: const Icon(Icons.open_in_new_rounded, size: 17, color: Colors.grey),
            onTap: () => onOpenUrl(GBLegalUrls.refundPolicy),
          ),
          Divider(height: 1, indent: 52, color: borderColor),
          ListTile(
            dense: true,
            leading: const Icon(Icons.cancel_outlined, color: GBColors.primary, size: 20),
            title: Text(
              isHindi ? 'ऑर्डर कैंसिलेशन नीति' : 'Cancellation Policy',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            trailing: const Icon(Icons.open_in_new_rounded, size: 17, color: Colors.grey),
            onTap: () => onOpenUrl(GBLegalUrls.cancellationPolicy),
          ),
          Divider(height: 1, indent: 52, color: borderColor),
          ListTile(
            dense: true,
            leading: const Icon(Icons.account_balance_wallet_outlined, color: GBColors.primary, size: 20),
            title: Text(
              isHindi ? 'भुगतान और दुकानदार पेआउट नीति' : 'Payment & Settlement Policy',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            trailing: const Icon(Icons.open_in_new_rounded, size: 17, color: Colors.grey),
            onTap: () => onOpenUrl(GBLegalUrls.paymentPolicy),
          ),
          Divider(height: 1, indent: 52, color: borderColor),
          ListTile(
            dense: true,
            leading: const Icon(Icons.support_agent_outlined, color: GBColors.primary, size: 20),
            title: Text(
              isHindi ? 'मदद और संपर्क केंद्र' : 'Contact & Support Desk',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            trailing: const Icon(Icons.open_in_new_rounded, size: 17, color: Colors.grey),
            onTap: () => onOpenUrl(GBLegalUrls.contactSupport),
          ),
          Divider(height: 1, indent: 52, color: borderColor),
          ListTile(
            dense: true,
            leading: const Icon(Icons.delete_sweep_outlined, color: GBColors.error, size: 20),
            title: Text(
              isHindi ? 'अकाउंट डिलीट पोर्टल (वेब)' : 'Online Account Deletion Portal',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            trailing: const Icon(Icons.open_in_new_rounded, size: 17, color: Colors.grey),
            onTap: () => onOpenUrl(GBLegalUrls.deleteAccount),
          ),
        ],
      ),
    );
  }
}
