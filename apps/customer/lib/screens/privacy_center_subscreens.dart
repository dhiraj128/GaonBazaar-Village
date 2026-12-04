import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import '../state/app_state.dart';
import 'language_selection_screen.dart';

/// Request My Data screen under Privacy Center.
/// Fetches & triggers authenticated user-scoped DPDP data summary from backend.
class RequestMyDataScreen extends StatefulWidget {
  const RequestMyDataScreen({super.key});

  @override
  State<RequestMyDataScreen> createState() => _RequestMyDataScreenState();
}

class _RequestMyDataScreenState extends State<RequestMyDataScreen> {
  bool _loading = true;
  bool _requesting = false;
  String? _error;
  Map<String, dynamic>? _exportData;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _requestExport());
  }

  Future<void> _requestExport() async {
    final state = AppStateProvider.of(context);
    final isHi = GBLocalizations.of(context).isHindi;
    setState(() {
      _requesting = true;
      _error = null;
    });
    final res = await state.apiClient.requestMyDataExport();
    if (!mounted) return;
    setState(() {
      _requesting = false;
      _loading = false;
      if (res.isSuccess && res.data != null) {
        _exportData = res.data;
      } else {
        _error = res.errorMessage ??
            (isHi
                ? 'डेटा सारांश लोड करने में समस्या हुई।'
                : 'Unable to load your personal data summary.');
      }
    });
  }

  Future<void> _copyJsonSummary(bool isHi) async {
    if (_exportData == null) return;
    const encoder = JsonEncoder.withIndent('  ');
    await Clipboard.setData(ClipboardData(text: encoder.convert(_exportData)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isHi
              ? 'आपका व्यक्तिगत डेटा JSON क्लिपबोर्ड पर कॉपी हो गया।'
              : 'Your personal data summary JSON has been copied to clipboard.',
        ),
        backgroundColor: GBColors.success,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? GBColors.cardDark : Colors.white;
    final borderColor = isDark ? GBColors.borderDark : GBColors.borderLight;
    final subtitleColor =
        isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight;

    final profile = (_exportData?['profile'] as Map?) ?? {};
    final addresses = (_exportData?['addresses'] as List?) ?? const [];
    final payRefs = (_exportData?['payment_references'] as Map?) ?? {};
    final upis = (payRefs['saved_upi_ids'] as List?) ?? const [];
    final banks = (payRefs['saved_bank_accounts'] as List?) ?? const [];
    final ordersSummary = (_exportData?['orders_summary'] as Map?) ?? {};

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'मेरा डेटा मांगें' : 'Request My Data',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline,
                              color: GBColors.error, size: 42),
                          const SizedBox(height: 12),
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 14),
                          ElevatedButton(
                            onPressed: _requestExport,
                            child: Text(isHi ? 'पुनः प्रयास करें' : 'Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: GBColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: GBColors.primary.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isHi
                                  ? 'व्यक्तिगत डेटा निर्यात तैयार है'
                                  : 'Personal Data Export Ready',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                color: GBColors.primary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${isHi ? 'अनुरोध ID' : 'Request ID'}: ${_exportData?['request_id'] ?? '-'}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                            if (_exportData?['requested_at'] != null)
                              Text(
                                '${isHi ? 'समय' : 'Generated'}: ${_exportData!['requested_at']}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: subtitleColor,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      _SummaryCard(
                        cardColor: cardColor,
                        borderColor: borderColor,
                        title: isHi ? 'प्रोफाइल विवरण' : 'Account Profile',
                        rows: [
                          _KvRow(isHi ? 'नाम' : 'Name',
                              '${profile['name'] ?? '-'}'),
                          _KvRow(isHi ? 'मोबाइल' : 'Phone',
                              '${profile['phone'] ?? '-'}'),
                          _KvRow(
                            isHi ? 'ईमेल' : 'Email',
                            '${(profile['email']?.toString().isNotEmpty ?? false) ? profile['email'] : (isHi ? 'सहेजा नहीं गया' : 'Not set')}',
                          ),
                          _KvRow(isHi ? 'भाषा' : 'Language',
                              '${profile['preferred_language'] ?? 'hi'}'),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _SummaryCard(
                        cardColor: cardColor,
                        borderColor: borderColor,
                        title: isHi
                            ? 'सहेजे गए रिकॉर्ड'
                            : 'Saved Records Summary',
                        rows: [
                          _KvRow(isHi ? 'सहेजे गए पते' : 'Saved Addresses',
                              '${addresses.length}'),
                          _KvRow(isHi ? 'सहेजी गई UPI IDs' : 'Saved UPI IDs',
                              '${upis.length}'),
                          _KvRow(
                            isHi
                                ? 'रिफ़ंड बैंक खाते (मास्क्ड)'
                                : 'Refund Bank Accounts (Masked)',
                            '${banks.length}',
                          ),
                          _KvRow(
                            isHi ? 'कुल ऑर्डर इतिहास' : 'Total Orders Recorded',
                            '${ordersSummary['total_orders'] ?? 0}',
                          ),
                          _KvRow(
                            isHi ? 'दर्ज शिकायतें' : 'Privacy Grievances',
                            '${_exportData?['grievances_count'] ?? 0}',
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: GBColors.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () => _copyJsonSummary(isHi),
                          icon: const Icon(Icons.copy_all_outlined),
                          label: Text(
                            isHi
                                ? 'डेटा JSON कॉपी करें'
                                : 'Copy Personal Data JSON',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: _requesting ? null : _requestExport,
                          icon: _requesting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : const Icon(Icons.refresh_rounded),
                          label: Text(
                            isHi
                                ? 'नया डेटा निर्यात बनाएं'
                                : 'Refresh Export Snapshot',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final Color cardColor;
  final Color borderColor;
  final String title;
  final List<_KvRow> rows;

  const _SummaryCard({
    required this.cardColor,
    required this.borderColor,
    required this.title,
    required this.rows,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
          const SizedBox(height: 8),
          ...rows.map(
            (r) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      r.label,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    r.value,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KvRow {
  final String label;
  final String value;
  const _KvRow(this.label, this.value);
}

/// Consent Management screen under Privacy Center.
/// Separates optional persisted consents from mandatory core processing notices.
class ConsentManagementScreen extends StatefulWidget {
  const ConsentManagementScreen({super.key});

  @override
  State<ConsentManagementScreen> createState() =>
      _ConsentManagementScreenState();
}

class _ConsentManagementScreenState extends State<ConsentManagementScreen> {
  bool _loading = true;
  bool _saving = false;
  String? _error;
  bool _promotionalUpdates = false;
  bool _personalizedSuggestions = true;
  bool _analyticsDiagnostics = false;
  String? _updatedAt;
  List<Map<String, dynamic>> _mandatory = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadConsents());
  }

  Future<void> _loadConsents() async {
    final state = AppStateProvider.of(context);
    final isHi = GBLocalizations.of(context).isHindi;
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await state.apiClient.getPrivacyConsents();
    if (!mounted) return;
    if (res.isSuccess && res.data != null) {
      final opt = (res.data!['optional_consents'] as Map?) ?? {};
      final rawMand = res.data!['mandatory_processing'];
      setState(() {
        _loading = false;
        _promotionalUpdates = opt['promotional_updates'] == true;
        _personalizedSuggestions = opt['personalized_suggestions'] != false;
        _analyticsDiagnostics = opt['analytics_diagnostics'] == true;
        _updatedAt = opt['updated_at']?.toString();
        _mandatory = rawMand is List
            ? rawMand
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : [];
      });
    } else {
      setState(() {
        _loading = false;
        _error = res.errorMessage ??
            (isHi
                ? 'सहमति प्राथमिकताएं लोड नहीं हो सकीं।'
                : 'Failed to load consent preferences.');
      });
    }
  }

  Future<void> _saveConsents() async {
    final state = AppStateProvider.of(context);
    final isHi = GBLocalizations.of(context).isHindi;
    setState(() => _saving = true);
    final res = await state.apiClient.updatePrivacyConsents(
      promotionalUpdates: _promotionalUpdates,
      personalizedSuggestions: _personalizedSuggestions,
      analyticsDiagnostics: _analyticsDiagnostics,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (res.isSuccess && res.data != null) {
      final opt = (res.data!['optional_consents'] as Map?) ?? {};
      setState(() {
        _updatedAt = opt['updated_at']?.toString();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'आपकी सहमति सेटिंग्स सुरक्षित रूप से सहेजी गईं।'
                : 'Consent preferences saved successfully.',
          ),
          backgroundColor: GBColors.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.errorMessage ??
                (isHi ? 'सहेजने में त्रुटि हुई।' : 'Could not save preferences.'),
          ),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? GBColors.cardDark : Colors.white;
    final borderColor = isDark ? GBColors.borderDark : GBColors.borderLight;
    final subtitleColor =
        isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'सहमति प्रबंधन' : 'Consent Management',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          ElevatedButton(
                            onPressed: _loadConsents,
                            child: Text(isHi ? 'पुनः प्रयास करें' : 'Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(
                        isHi ? 'वैकल्पिक सहमतियां' : 'Optional Consents',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: subtitleColor,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Material(
                        color: cardColor,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: borderColor),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            SwitchListTile(
                              activeThumbColor: GBColors.primary,
                              title: Text(
                                isHi
                                    ? 'प्रचार व ऑफर अपडेट'
                                    : 'Promotional Offers & Updates',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Text(
                                isHi
                                    ? 'स्थानीय दुकानों की छूट और मौसमी सूचनाएं प्राप्त करें।'
                                    : 'Receive seasonal local store offers and discount alerts.',
                                style: TextStyle(
                                    fontSize: 12, color: subtitleColor),
                              ),
                              value: _promotionalUpdates,
                              onChanged: (v) =>
                                  setState(() => _promotionalUpdates = v),
                            ),
                            Divider(height: 1, color: borderColor),
                            SwitchListTile(
                              activeThumbColor: GBColors.primary,
                              title: Text(
                                isHi
                                    ? 'व्यक्तिगत किराना सुझाव'
                                    : 'Personalized Store & Item Suggestions',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Text(
                                isHi
                                    ? 'आपके पिछले राशन ऑर्डर के आधार पर त्वरित सुझाव दिखाएं।'
                                    : 'Tailor home screen quick-reorder suggestions from past purchases.',
                                style: TextStyle(
                                    fontSize: 12, color: subtitleColor),
                              ),
                              value: _personalizedSuggestions,
                              onChanged: (v) =>
                                  setState(() => _personalizedSuggestions = v),
                            ),
                            Divider(height: 1, color: borderColor),
                            SwitchListTile(
                              activeThumbColor: GBColors.primary,
                              title: Text(
                                isHi
                                    ? 'ऐप गुणवत्ता व डायग्नोस्टिक्स'
                                    : 'App Diagnostics & Performance Telemetry',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Text(
                                isHi
                                    ? 'धीमे नेटवर्क में ऐप क्रैश और मानचित्र लोडिंग सुधारने में मदद।'
                                    : 'Help improve low-network stability and map loading diagnostics.',
                                style: TextStyle(
                                    fontSize: 12, color: subtitleColor),
                              ),
                              value: _analyticsDiagnostics,
                              onChanged: (v) =>
                                  setState(() => _analyticsDiagnostics = v),
                            ),
                          ],
                        ),
                      ),
                      if (_updatedAt != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          '${isHi ? 'अंतिम सहेजा गया समय' : 'Last saved'}: $_updatedAt',
                          style: TextStyle(fontSize: 11.5, color: subtitleColor),
                        ),
                      ],
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: GBColors.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: _saving ? null : _saveConsents,
                          child: _saving
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  isHi
                                      ? 'सहमति प्राथमिकताएं सहेजें'
                                      : 'Save Consent Preferences',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        isHi
                            ? 'अनिवार्य सेवा प्रसंस्करण (लॉक्ड)'
                            : 'Required Service Processing (Locked)',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: subtitleColor,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ..._mandatory.map((m) {
                        final title = isHi
                            ? (m['title_hi'] ?? m['title_en'] ?? '').toString()
                            : (m['title_en'] ?? '').toString();
                        final desc = isHi
                            ? (m['description_hi'] ?? m['description_en'] ?? '')
                                .toString()
                            : (m['description_en'] ?? '').toString();
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: borderColor),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.lock_outline,
                                  size: 18, color: GBColors.primary),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            title,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: GBColors.primary
                                                .withValues(alpha: 0.12),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            isHi ? 'अनिवार्य' : 'Required',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: GBColors.primary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      desc,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: subtitleColor,
                                        height: 1.4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
      ),
    );
  }
}

/// Grievance Redressal screen under Privacy Center.
/// Submits persisted grievances with trackable GRV reference IDs.
class GrievanceRedressalScreen extends StatefulWidget {
  const GrievanceRedressalScreen({super.key});

  @override
  State<GrievanceRedressalScreen> createState() =>
      _GrievanceRedressalScreenState();
}

class _GrievanceRedressalScreenState extends State<GrievanceRedressalScreen> {
  final _formKey = GlobalKey<FormState>();
  final _subjectCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  String _category = 'PRIVACY_CONCERN';
  bool _loading = true;
  bool _submitting = false;
  Map<String, dynamic> _officer = {};
  List<Map<String, dynamic>> _grievances = [];
  String? _latestRef;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = AppStateProvider.of(context);
      final email = state.currentUser?.email;
      if (email != null && email.isNotEmpty) {
        _emailCtrl.text = email;
      }
      _loadGrievances();
    });
  }

  @override
  void dispose() {
    _subjectCtrl.dispose();
    _descCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadGrievances() async {
    final state = AppStateProvider.of(context);
    setState(() => _loading = true);
    final res = await state.apiClient.getPrivacyGrievances();
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (res.isSuccess && res.data != null) {
        _officer = (res.data!['grievance_officer'] as Map?)
                ?.cast<String, dynamic>() ??
            {};
        final list = res.data!['grievances'];
        _grievances = list is List
            ? list
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : [];
      }
    });
  }

  Future<void> _submitGrievance(bool isHi) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final state = AppStateProvider.of(context);
    setState(() => _submitting = true);
    final res = await state.apiClient.submitPrivacyGrievance(
      category: _category,
      subject: _subjectCtrl.text.trim(),
      description: _descCtrl.text.trim(),
      contactEmail: _emailCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (res.isSuccess && res.data != null) {
      final g = res.data!['grievance'] as Map?;
      final ref = g?['reference_number']?.toString() ?? '';
      _subjectCtrl.clear();
      _descCtrl.clear();
      setState(() => _latestRef = ref);
      await _loadGrievances();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'शिकायत दर्ज हुई: $ref'
                : 'Grievance submitted: $ref',
          ),
          backgroundColor: GBColors.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.errorMessage ??
                (isHi ? 'शिकायत दर्ज नहीं हो सकी।' : 'Could not submit grievance.'),
          ),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? GBColors.cardDark : Colors.white;
    final borderColor = isDark ? GBColors.borderDark : GBColors.borderLight;
    final subtitleColor =
        isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight;

    final categories = [
      {'id': 'PRIVACY_CONCERN', 'label': isHi ? 'गोपनीयता चिंता' : 'Privacy Concern'},
      {'id': 'DATA_ACCESS', 'label': isHi ? 'डेटा पहुंच अनुरोध' : 'Data Access'},
      {'id': 'DATA_CORRECTION', 'label': isHi ? 'डेटा सुधार' : 'Data Correction'},
      {'id': 'CONSENT_WITHDRAWAL', 'label': isHi ? 'सहमति वापसी' : 'Consent Withdrawal'},
      {'id': 'ACCOUNT_DEACTIVATION', 'label': isHi ? 'खाता निष्क्रियण सहायता' : 'Account Deactivation Help'},
      {'id': 'OTHER', 'label': isHi ? 'अन्य' : 'Other'},
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'शिकायत निवारण' : 'Grievance Redressal',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: GBColors.primary.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isHi
                        ? 'गोपनीयता एवं शिकायत डेस्क'
                        : (_officer['designation']?.toString() ??
                            'Privacy & Grievance Desk — Apna GaonBazaar'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14.5,
                      color: GBColors.primary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${isHi ? 'ईमेल' : 'Email'}: ${_officer['email'] ?? 'contact@apnagaonbazaar.in'}',
                    style: const TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isHi
                        ? '48 घंटों में पावती; वैधानिक समाधान अधिकतम 15 दिनों के भीतर'
                        : (_officer['response_window']?.toString() ??
                            'Up to 48 hours acknowledgement; resolution within 15 days'),
                    style: TextStyle(fontSize: 12, color: subtitleColor),
                  ),
                ],
              ),
            ),
            if (_latestRef != null && _latestRef!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: GBColors.success.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: GBColors.success),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.check_circle_outline,
                        color: GBColors.success),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isHi
                            ? 'नवीनतम संदर्भ संख्या: $_latestRef'
                            : 'Latest Reference Number: $_latestRef',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: GBColors.success,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderColor),
              ),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isHi ? 'नई शिकायत दर्ज करें' : 'Raise a Privacy Grievance',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: _category,
                      decoration: InputDecoration(
                        labelText: isHi ? 'श्रेणी' : 'Category',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      items: categories
                          .map((c) => DropdownMenuItem(
                                value: c['id'],
                                child: Text(c['label']!),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _category = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _subjectCtrl,
                      decoration: InputDecoration(
                        labelText: isHi ? 'विषय' : 'Subject',
                        hintText: isHi
                            ? 'संक्षिप्त विषय लिखें'
                            : 'Brief summary of your issue',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      validator: (v) {
                        if (v == null || v.trim().length < 4) {
                          return isHi
                              ? 'कम से कम 4 अक्षरों का विषय लिखें'
                              : 'Enter at least 4 characters';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _descCtrl,
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: isHi ? 'विवरण' : 'Description',
                        hintText: isHi
                            ? 'अपनी समस्या का पूरा विवरण लिखें'
                            : 'Describe the issue in detail',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      validator: (v) {
                        if (v == null || v.trim().length < 10) {
                          return isHi
                              ? 'कम से कम 10 अक्षरों का विवरण लिखें'
                              : 'Enter at least 10 characters';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: InputDecoration(
                        labelText:
                            isHi ? 'संपर्क ईमेल (वैकल्पिक)' : 'Contact Email (Optional)',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GBColors.primary,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed:
                            _submitting ? null : () => _submitGrievance(isHi),
                        child: _submitting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                isHi ? 'शिकायत दर्ज करें' : 'Submit Grievance',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              isHi ? 'मेरी पिछली शिकायतें' : 'My Submitted Grievances',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: subtitleColor,
              ),
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_grievances.isEmpty)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Text(
                  isHi
                      ? 'अभी तक कोई शिकायत दर्ज नहीं है।'
                      : 'No grievances submitted yet.',
                  style: TextStyle(fontSize: 13, color: subtitleColor),
                ),
              )
            else
              ..._grievances.map((g) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            g['reference_number']?.toString() ?? '-',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: GBColors.primary,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: GBColors.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              g['status']?.toString() ?? 'SUBMITTED',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: GBColors.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        g['subject']?.toString() ?? '',
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        g['description']?.toString() ?? '',
                        style: TextStyle(fontSize: 12.5, color: subtitleColor),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

/// Temporary Account Deactivation screen under Privacy Center.
/// Preserves saved account data while signing the user out until next OTP login.
class DeactivateAccountScreen extends StatefulWidget {
  const DeactivateAccountScreen({super.key});

  @override
  State<DeactivateAccountScreen> createState() =>
      _DeactivateAccountScreenState();
}

class _DeactivateAccountScreenState extends State<DeactivateAccountScreen> {
  final _reasonCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirmAndDeactivate(
    BuildContext context,
    CustomerAppState state,
    GBLocalizations loc,
  ) async {
    final isHi = loc.isHindi;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          isHi
              ? 'खाता अस्थायी रूप से बंद करने की पुष्टि'
              : 'Deactivate Account Temporarily?',
        ),
        content: Text(
          isHi
              ? 'आपका खाता निष्क्रिय कर दिया जाएगा और आप लॉग आउट हो जाएंगे। आपका प्रोफाइल, सहेजे गए पते और ऑर्डर इतिहास सुरक्षित रहेंगे। दोबारा सक्रिय करने के लिए बस अपने पंजीकृत नंबर पर SMS OTP से लॉगिन करें।'
              : 'Your account will be paused and your current session will end. Your profile, saved addresses, and order history remain preserved and automatically reactivate on your next verified SMS OTP sign-in.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(loc.tr('cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isHi ? 'अस्थायी रूप से बंद करें' : 'Deactivate'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;
    setState(() => _submitting = true);
    final res = await state.deactivateAccount(
      reason: _reasonCtrl.text.trim().isEmpty
          ? null
          : _reasonCtrl.text.trim(),
    );
    if (!context.mounted) return;
    setState(() => _submitting = false);

    if (res['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'आपका खाता अस्थायी रूप से निष्क्रिय कर दिया गया है।'
                : 'Your account has been temporarily deactivated.',
          ),
          backgroundColor: GBColors.success,
        ),
      );
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LanguageSelectionScreen()),
        (r) => false,
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res['message']?.toString() ??
                (isHi
                    ? 'खाता निष्क्रिय नहीं किया जा सका।'
                    : 'Could not deactivate account right now.'),
          ),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? GBColors.cardDark : Colors.white;
    final borderColor = isDark ? GBColors.borderDark : GBColors.borderLight;
    final subtitleColor =
        isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'मेरा खाता निष्क्रिय करें' : 'Deactivate My Account',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.pause_circle_outline,
                          color: Colors.orange.shade700, size: 24),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isHi
                              ? 'अस्थायी खाता निष्क्रियण (स्थायी विलोपन नहीं)'
                              : 'Temporary Deactivation (Not Permanent Deletion)',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    isHi
                        ? '• आपका प्रोफाइल, सहेजे गए पते और ऑर्डर इतिहास सुरक्षित रहेंगे।\n• जब तक आप दोबारा OTP से लॉगिन नहीं करते, आपका सत्र बंद रहेगा।\n• सक्रिय डिलीवरी चलने पर खाता निष्क्रिय नहीं किया जा सकता।'
                        : '• Your profile, saved addresses, and order history remain preserved.\n• Your current session ends until you sign in again via verified SMS OTP.\n• Accounts with active orders in progress cannot be deactivated until delivery completes.',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: subtitleColor,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _reasonCtrl,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: isHi
                          ? 'कारण (वैकल्पिक)'
                          : 'Reason (Optional)',
                      hintText: isHi
                          ? 'उदा. कुछ समय के लिए ब्रेक ले रहा हूँ'
                          : 'e.g. Taking a temporary break',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.orange.shade700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _submitting
                          ? null
                          : () => _confirmAndDeactivate(context, state, loc),
                      icon: _submitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.pause_circle_outline),
                      label: Text(
                        isHi
                            ? 'मेरा खाता अस्थायी रूप से बंद करें'
                            : 'Deactivate My Account',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
