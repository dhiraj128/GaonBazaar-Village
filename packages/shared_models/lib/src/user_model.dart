class SavedUpiEntry {
  final String id;
  final String maskedVpa;
  final String? label;
  final bool verified;
  final bool isDefault;

  SavedUpiEntry({
    required this.id,
    required this.maskedVpa,
    this.label,
    this.verified = false,
    this.isDefault = false,
  });

  factory SavedUpiEntry.fromJson(Map<String, dynamic> json) {
    return SavedUpiEntry(
      id: json['id']?.toString() ?? '',
      maskedVpa: json['masked_vpa']?.toString() ?? '',
      label: json['label']?.toString(),
      verified: json['verified'] == true,
      isDefault: json['is_default'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'masked_vpa': maskedVpa,
        if (label != null) 'label': label,
        'verified': verified,
        'is_default': isDefault,
      };
}

class GBUser {
  final String id;
  final String phone;
  final String? name;
  final String? email;
  final String role; // customer, vendor, runner, admin
  final String preferredLanguage;
  final String preferredVoice;
  final String? avatarUrl;
  final String? primaryVillage;
  final String? primaryPanchayat;
  final String? preferredPaymentMethod;
  final String? preferredNetbankingBank;
  final String? savedUpiId;
  final List<SavedUpiEntry> savedUpiIds;
  final bool isActive;
  final String kycStatus;
  final bool aadhaarVerified;
  final bool manualKycSubmitted;
  final String? aadhaarDob;
  final String? verifiedIdentityName;
  final bool payoutAccountVerified;
  final int consecutiveAbusiveCancels;
  final bool codDisabled;
  final String? codDisabledReason;
  final DateTime? codDisabledAt;
  final bool orderingRestricted;
  final String orderingRestrictionType;
  final String? orderingRestrictionReason;
  final DateTime? orderingRestrictedUntil;
  final int warningsCount;
  final bool isPilot;
  final String? pilotTag;
  final bool isReviewer;

  GBUser({
    required this.id,
    required this.phone,
    this.name,
    this.email,
    required this.role,
    this.preferredLanguage = 'hi',
    this.preferredVoice = 'female',
    this.avatarUrl,
    this.primaryVillage,
    this.primaryPanchayat,
    this.preferredPaymentMethod,
    this.preferredNetbankingBank,
    this.savedUpiId,
    this.savedUpiIds = const [],
    this.isActive = true,
    this.kycStatus = 'unverified',
    this.aadhaarVerified = false,
    this.manualKycSubmitted = false,
    this.aadhaarDob,
    this.verifiedIdentityName,
    this.payoutAccountVerified = false,
    this.consecutiveAbusiveCancels = 0,
    this.codDisabled = false,
    this.codDisabledReason,
    this.codDisabledAt,
    this.orderingRestricted = false,
    this.orderingRestrictionType = 'NONE',
    this.orderingRestrictionReason,
    this.orderingRestrictedUntil,
    this.warningsCount = 0,
    this.isPilot = false,
    this.pilotTag,
    this.isReviewer = false,
  });

  factory GBUser.fromJson(Map<String, dynamic> json) {
    final rawList = json['saved_upi_ids'];
    final parsedUpis = rawList is List
        ? rawList
            .whereType<Map>()
            .map((e) => SavedUpiEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <SavedUpiEntry>[];
    final kycSt = json['kyc_status'] as String? ?? 'unverified';
    final aadhaarVer = (json['aadhaar_verified'] as bool?) ?? (kycSt == 'aadhaar_qr_verified');
    final manualSub = (json['manual_kyc_submitted'] as bool?) ?? (kycSt == 'manual_review_pending');
    return GBUser(
      id: json['id'] as String,
      phone: json['phone'] as String,
      name: json['name'] as String?,
      email: json['email'] as String?,
      role: json['role'] as String? ?? 'customer',
      preferredLanguage: json['preferred_language'] as String? ?? 'hi',
      preferredVoice: (json['preferred_voice'] as String?) == 'male' ? 'male' : 'female',
      avatarUrl: json['avatar_url'] as String?,
      primaryVillage: json['primary_village'] as String?,
      primaryPanchayat: json['primary_panchayat'] as String?,
      preferredPaymentMethod: json['preferred_payment_method'] as String?,
      preferredNetbankingBank: json['preferred_netbanking_bank'] as String?,
      savedUpiId: json['saved_upi_id'] as String?,
      savedUpiIds: parsedUpis,
      isActive: json['is_active'] as bool? ?? true,
      kycStatus: kycSt,
      aadhaarVerified: aadhaarVer,
      manualKycSubmitted: manualSub,
      aadhaarDob: json['aadhaar_dob'] as String?,
      verifiedIdentityName: json['verified_identity_name'] as String?,
      payoutAccountVerified: json['payout_account_verified'] as bool? ?? false,
      consecutiveAbusiveCancels: (json['consecutive_abusive_cancels'] as num?)?.toInt() ?? 0,
      codDisabled: json['cod_disabled'] as bool? ?? false,
      codDisabledReason: json['cod_disabled_reason'] as String?,
      codDisabledAt: json['cod_disabled_at'] != null
          ? DateTime.tryParse(json['cod_disabled_at'].toString())?.toLocal()
          : null,
      orderingRestricted: json['ordering_restricted'] as bool? ?? false,
      orderingRestrictionType: (json['ordering_restriction_type'] as String?) ?? 'NONE',
      orderingRestrictionReason: json['ordering_restriction_reason'] as String?,
      orderingRestrictedUntil: json['ordering_restricted_until'] != null
          ? DateTime.tryParse(json['ordering_restricted_until'].toString())?.toLocal()
          : null,
      warningsCount: (json['warnings_count'] as num?)?.toInt() ?? 0,
      isPilot: json['is_pilot'] as bool? ?? false,
      pilotTag: json['pilot_tag'] as String?,
      isReviewer: json['is_reviewer'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'phone': phone,
      'name': name,
      'email': email,
      'role': role,
      'preferred_language': preferredLanguage,
      'preferred_voice': preferredVoice,
      'avatar_url': avatarUrl,
      'primary_village': primaryVillage,
      'primary_panchayat': primaryPanchayat,
      'preferred_payment_method': preferredPaymentMethod,
      'preferred_netbanking_bank': preferredNetbankingBank,
      'saved_upi_id': savedUpiId,
      'saved_upi_ids': savedUpiIds.map((e) => e.toJson()).toList(),
      'is_active': isActive,
      'kyc_status': kycStatus,
      'aadhaar_verified': aadhaarVerified,
      'manual_kyc_submitted': manualKycSubmitted,
      'aadhaar_dob': aadhaarDob,
      'verified_identity_name': verifiedIdentityName,
      'payout_account_verified': payoutAccountVerified,
      'consecutive_abusive_cancels': consecutiveAbusiveCancels,
      'cod_disabled': codDisabled,
      'cod_disabled_reason': codDisabledReason,
      'cod_disabled_at': codDisabledAt?.toIso8601String(),
      'ordering_restricted': orderingRestricted,
      'ordering_restriction_type': orderingRestrictionType,
      'ordering_restriction_reason': orderingRestrictionReason,
      'ordering_restricted_until': orderingRestrictedUntil?.toIso8601String(),
      'warnings_count': warningsCount,
      'is_pilot': isPilot,
      'pilot_tag': pilotTag,
      'is_reviewer': isReviewer,
    };
  }

  GBUser copyWith({
    String? name,
    String? email,
    String? preferredLanguage,
    String? preferredVoice,
    String? avatarUrl,
    String? primaryVillage,
    String? primaryPanchayat,
    String? preferredPaymentMethod,
    bool clearPreferredPaymentMethod = false,
    String? preferredNetbankingBank,
    bool clearPreferredNetbankingBank = false,
    String? savedUpiId,
    bool clearSavedUpiId = false,
    List<SavedUpiEntry>? savedUpiIds,
    bool? isActive,
    String? kycStatus,
    bool? aadhaarVerified,
    bool? manualKycSubmitted,
    String? aadhaarDob,
    String? verifiedIdentityName,
    bool? payoutAccountVerified,
    int? consecutiveAbusiveCancels,
    bool? codDisabled,
    String? codDisabledReason,
    DateTime? codDisabledAt,
    bool? orderingRestricted,
    String? orderingRestrictionType,
    String? orderingRestrictionReason,
    DateTime? orderingRestrictedUntil,
    int? warningsCount,
    bool? isPilot,
    String? pilotTag,
    bool? isReviewer,
  }) {
    return GBUser(
      id: id,
      phone: phone,
      name: name ?? this.name,
      email: email ?? this.email,
      role: role,
      preferredLanguage: preferredLanguage ?? this.preferredLanguage,
      preferredVoice: preferredVoice ?? this.preferredVoice,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      primaryVillage: primaryVillage ?? this.primaryVillage,
      primaryPanchayat: primaryPanchayat ?? this.primaryPanchayat,
      preferredPaymentMethod: clearPreferredPaymentMethod ? null : (preferredPaymentMethod ?? this.preferredPaymentMethod),
      preferredNetbankingBank: clearPreferredPaymentMethod ? null : (clearPreferredNetbankingBank ? null : (preferredNetbankingBank ?? this.preferredNetbankingBank)),
      savedUpiId: clearSavedUpiId ? null : (savedUpiId ?? this.savedUpiId),
      savedUpiIds: savedUpiIds ?? this.savedUpiIds,
      isActive: isActive ?? this.isActive,
      kycStatus: kycStatus ?? this.kycStatus,
      aadhaarVerified: aadhaarVerified ?? this.aadhaarVerified,
      manualKycSubmitted: manualKycSubmitted ?? this.manualKycSubmitted,
      aadhaarDob: aadhaarDob ?? this.aadhaarDob,
      verifiedIdentityName: verifiedIdentityName ?? this.verifiedIdentityName,
      payoutAccountVerified: payoutAccountVerified ?? this.payoutAccountVerified,
      consecutiveAbusiveCancels: consecutiveAbusiveCancels ?? this.consecutiveAbusiveCancels,
      codDisabled: codDisabled ?? this.codDisabled,
      codDisabledReason: codDisabledReason ?? this.codDisabledReason,
      codDisabledAt: codDisabledAt ?? this.codDisabledAt,
      orderingRestricted: orderingRestricted ?? this.orderingRestricted,
      orderingRestrictionType: orderingRestrictionType ?? this.orderingRestrictionType,
      orderingRestrictionReason: orderingRestrictionReason ?? this.orderingRestrictionReason,
      orderingRestrictedUntil: orderingRestrictedUntil ?? this.orderingRestrictedUntil,
      warningsCount: warningsCount ?? this.warningsCount,
      isPilot: isPilot ?? this.isPilot,
      pilotTag: pilotTag ?? this.pilotTag,
      isReviewer: isReviewer ?? this.isReviewer,
    );
  }
}
