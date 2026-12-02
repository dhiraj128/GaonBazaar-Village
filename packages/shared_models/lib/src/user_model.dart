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
  });

  factory GBUser.fromJson(Map<String, dynamic> json) {
    final rawList = json['saved_upi_ids'];
    final parsedUpis = rawList is List
        ? rawList
            .whereType<Map>()
            .map((e) => SavedUpiEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <SavedUpiEntry>[];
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
    );
  }
}
