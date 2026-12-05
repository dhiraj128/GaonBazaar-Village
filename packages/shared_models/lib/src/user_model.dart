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
  final String? avatarUrl;
  final String? primaryVillage;
  final String? primaryPanchayat;
  final String? preferredPaymentMethod;
  final String? savedUpiId;
  final List<SavedUpiEntry> savedUpiIds;
  final bool isActive;
  final String kycStatus;
  final bool aadhaarVerified;
  final bool manualKycSubmitted;
  final String? aadhaarDob;
  final String? verifiedIdentityName;
  final bool payoutAccountVerified;

  GBUser({
    required this.id,
    required this.phone,
    this.name,
    this.email,
    required this.role,
    this.preferredLanguage = 'hi',
    this.avatarUrl,
    this.primaryVillage,
    this.primaryPanchayat,
    this.preferredPaymentMethod,
    this.savedUpiId,
    this.savedUpiIds = const [],
    this.isActive = true,
    this.kycStatus = 'unverified',
    this.aadhaarVerified = false,
    this.manualKycSubmitted = false,
    this.aadhaarDob,
    this.verifiedIdentityName,
    this.payoutAccountVerified = false,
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
      avatarUrl: json['avatar_url'] as String?,
      primaryVillage: json['primary_village'] as String?,
      primaryPanchayat: json['primary_panchayat'] as String?,
      preferredPaymentMethod: json['preferred_payment_method'] as String?,
      savedUpiId: json['saved_upi_id'] as String?,
      savedUpiIds: parsedUpis,
      isActive: json['is_active'] as bool? ?? true,
      kycStatus: kycSt,
      aadhaarVerified: aadhaarVer,
      manualKycSubmitted: manualSub,
      aadhaarDob: json['aadhaar_dob'] as String?,
      verifiedIdentityName: json['verified_identity_name'] as String?,
      payoutAccountVerified: json['payout_account_verified'] as bool? ?? false,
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
      'avatar_url': avatarUrl,
      'primary_village': primaryVillage,
      'primary_panchayat': primaryPanchayat,
      'preferred_payment_method': preferredPaymentMethod,
      'saved_upi_id': savedUpiId,
      'saved_upi_ids': savedUpiIds.map((e) => e.toJson()).toList(),
      'is_active': isActive,
      'kyc_status': kycStatus,
      'aadhaar_verified': aadhaarVerified,
      'manual_kyc_submitted': manualKycSubmitted,
      'aadhaar_dob': aadhaarDob,
      'verified_identity_name': verifiedIdentityName,
      'payout_account_verified': payoutAccountVerified,
    };
  }

  GBUser copyWith({
    String? name,
    String? email,
    String? preferredLanguage,
    String? avatarUrl,
    String? primaryVillage,
    String? primaryPanchayat,
    String? preferredPaymentMethod,
    String? savedUpiId,
    List<SavedUpiEntry>? savedUpiIds,
    bool? isActive,
    String? kycStatus,
    bool? aadhaarVerified,
    bool? manualKycSubmitted,
    String? aadhaarDob,
    String? verifiedIdentityName,
    bool? payoutAccountVerified,
  }) {
    return GBUser(
      id: id,
      phone: phone,
      name: name ?? this.name,
      email: email ?? this.email,
      role: role,
      preferredLanguage: preferredLanguage ?? this.preferredLanguage,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      primaryVillage: primaryVillage ?? this.primaryVillage,
      primaryPanchayat: primaryPanchayat ?? this.primaryPanchayat,
      preferredPaymentMethod: preferredPaymentMethod ?? this.preferredPaymentMethod,
      savedUpiId: savedUpiId ?? this.savedUpiId,
      savedUpiIds: savedUpiIds ?? this.savedUpiIds,
      isActive: isActive ?? this.isActive,
      kycStatus: kycStatus ?? this.kycStatus,
      aadhaarVerified: aadhaarVerified ?? this.aadhaarVerified,
      manualKycSubmitted: manualKycSubmitted ?? this.manualKycSubmitted,
      aadhaarDob: aadhaarDob ?? this.aadhaarDob,
      verifiedIdentityName: verifiedIdentityName ?? this.verifiedIdentityName,
      payoutAccountVerified: payoutAccountVerified ?? this.payoutAccountVerified,
    );
  }
}
