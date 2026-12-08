class GBStore {
  String get address {
    final parts = <String>[
      village,
      if (panchayat != null && panchayat!.trim().isNotEmpty && panchayat!.trim().toLowerCase() != village.trim().toLowerCase())
        panchayat!.trim(),
      if (landmark != null && landmark!.trim().isNotEmpty) landmark!.trim(),
      if (block.trim().isNotEmpty) block.trim(),
      if (district.trim().isNotEmpty) district.trim(),
      if (state.trim().isNotEmpty) state.trim(),
    ];
    final joined = parts.where((p) => p.isNotEmpty).join(', ');
    if (pinCode != null && pinCode!.trim().isNotEmpty) {
      return '$joined - ${pinCode!.trim()}';
    }
    return joined;
  }

  final String id;
  final String ownerId;
  final String shopName;
  final String ownerName;
  final String category;
  final double latitude;
  final double longitude;
  final String village;
  final String? panchayat;
  final String? landmark;
  final String block;
  final String district;
  final String state;
  final String? pinCode;
  final bool isOnline;
  final bool isApproved;
  final bool onboardingSubmitted;
  final String? rejectionReason;
  final bool isSuspended;
  final bool isFeatured;
  final double rating;
  final String? bannerUrl;
  final double? distanceKm;
  final double deliveryRadiusKm;
  final String? upiId;
  final String? payoutMethod;
  final String? payoutVerificationStatus;
  final String? payoutAccountSummary;
  final String? fssaiLicense;
  final bool fssaiVerified;
  final bool supportsPreparedFood;
  final int defaultPrepMinutes;
  final String? gstNumber;
  final String? gstVerificationStatus;
  final Map<String, dynamic>? operatingHours;
  final String? openTime;
  final String? closeTime;
  final List<String> weeklyHolidays;
  final bool temporaryClosed;
  final String? temporaryClosedReason;
  final bool isPayoutVerified;
  final double commissionRate;
  final String kycStatus;
  final bool aadhaarVerified;
  final bool manualKycSubmitted;

  bool get isRejected =>
      !isApproved &&
      ((rejectionReason != null && rejectionReason!.trim().isNotEmpty) ||
          (landmark?.trim().toUpperCase() == 'REJECTED'));

  bool get hasPayoutConfigured =>
      (payoutMethod != null && payoutMethod!.trim().isNotEmpty) ||
      (upiId != null && upiId!.trim().isNotEmpty && upiId!.trim().toUpperCase() != 'NOT_CONFIGURED');

  GBStore({
    required this.id,
    required this.ownerId,
    required this.shopName,
    required this.ownerName,
    required this.category,
    required this.latitude,
    required this.longitude,
    required this.village,
    this.panchayat,
    this.landmark,
    this.block = '',
    this.district = '',
    this.state = '',
    this.pinCode,
    this.isOnline = true,
    this.isApproved = false,
    this.onboardingSubmitted = true,
    this.rejectionReason,
    this.isSuspended = false,
    this.isFeatured = false,
    this.rating = 4.8,
    this.bannerUrl,
    this.distanceKm,
    this.deliveryRadiusKm = 8.0,
    this.upiId,
    this.payoutMethod,
    this.payoutVerificationStatus,
    this.payoutAccountSummary,
    this.fssaiLicense,
    this.fssaiVerified = false,
    this.supportsPreparedFood = false,
    this.defaultPrepMinutes = 20,
    this.gstNumber,
    this.gstVerificationStatus,
    this.operatingHours,
    this.openTime,
    this.closeTime,
    this.weeklyHolidays = const [],
    this.temporaryClosed = false,
    this.temporaryClosedReason,
    this.isPayoutVerified = false,
    this.commissionRate = 0.0,
    this.kycStatus = 'unverified',
    this.aadhaarVerified = false,
    this.manualKycSubmitted = false,
  });

  factory GBStore.fromJson(Map<String, dynamic> json) {
    final kycSt = json['kyc_status'] as String? ?? 'unverified';
    final aadhaarVer = (json['aadhaar_verified'] as bool?) ?? (kycSt == 'aadhaar_qr_verified');
    final manualSub = (json['manual_kyc_submitted'] as bool?) ?? (kycSt == 'manual_review_pending');
    return GBStore(
      id: json['id'] as String,
      ownerId: json['owner_id'] as String? ?? '',
      shopName: json['shop_name'] as String,
      ownerName: json['owner_name'] as String? ?? '',
      category: json['category'] as String,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      village: json['village'] as String,
      panchayat: json['panchayat'] as String?,
      landmark: json['landmark'] as String?,
      block: json['block'] as String? ?? '',
      district: json['district'] as String? ?? '',
      state: json['state'] as String? ?? '',
      pinCode: json['pin_code'] as String?,
      isOnline: json['is_online'] as bool? ?? true,
      isApproved: json['is_approved'] as bool? ?? false,
      onboardingSubmitted: json['onboarding_submitted'] as bool? ?? true,
      rejectionReason: json['rejection_reason'] as String?,
      isSuspended: json['is_suspended'] as bool? ?? false,
      isFeatured: json['is_featured'] as bool? ?? false,
      rating: (json['rating'] as num?)?.toDouble() ?? 4.8,
      bannerUrl: json['banner_url'] as String?,
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
      deliveryRadiusKm: (json['delivery_radius_km'] as num?)?.toDouble() ?? 8.0,
      upiId: json['upi_id'] as String?,
      payoutMethod: json['payout_method'] as String?,
      payoutVerificationStatus: json['payout_verification_status'] as String?,
      payoutAccountSummary: json['payout_account_summary'] as String?,
      fssaiLicense: json['fssai_license'] as String?,
      fssaiVerified: json['fssai_verified'] as bool? ?? false,
      supportsPreparedFood: json['supports_prepared_food'] as bool? ?? false,
      defaultPrepMinutes: (json['default_prep_minutes'] as num?)?.toInt() ?? 20,
      gstNumber: json['gst_number'] as String?,
      gstVerificationStatus: json['gst_verification_status'] as String?,
      operatingHours: json['operating_hours'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(json['operating_hours'] as Map)
          : null,
      openTime: json['open_time'] as String? ??
          (json['operating_hours'] is Map ? (json['operating_hours']['open_time']?.toString()) : null),
      closeTime: json['close_time'] as String? ??
          (json['operating_hours'] is Map ? (json['operating_hours']['close_time']?.toString()) : null),
      weeklyHolidays: (json['weekly_holidays'] as List?)?.map((e) => e.toString()).toList() ??
          const [],
      temporaryClosed: json['temporary_closed'] as bool? ?? false,
      temporaryClosedReason: json['temporary_closed_reason'] as String?,
      isPayoutVerified: json['is_payout_verified'] as bool? ??
          (json['payout_verification_status'] == 'VERIFIED'),
      commissionRate: (json['commission_rate'] as num?)?.toDouble() ?? 0.0,
      kycStatus: kycSt,
      aadhaarVerified: aadhaarVer,
      manualKycSubmitted: manualSub,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'owner_id': ownerId,
      'shop_name': shopName,
      'owner_name': ownerName,
      'category': category,
      'latitude': latitude,
      'longitude': longitude,
      'village': village,
      'panchayat': panchayat,
      'landmark': landmark,
      'block': block,
      'district': district,
      'state': state,
      'pin_code': pinCode,
      'is_online': isOnline,
      'is_approved': isApproved,
      'onboarding_submitted': onboardingSubmitted,
      'rejection_reason': rejectionReason,
      'is_suspended': isSuspended,
      'is_featured': isFeatured,
      'rating': rating,
      'banner_url': bannerUrl,
      'distance_km': distanceKm,
      'delivery_radius_km': deliveryRadiusKm,
      'upi_id': upiId,
      'payout_method': payoutMethod,
      'payout_verification_status': payoutVerificationStatus,
      'payout_account_summary': payoutAccountSummary,
      'fssai_license': fssaiLicense,
      'fssai_verified': fssaiVerified,
      'supports_prepared_food': supportsPreparedFood,
      'default_prep_minutes': defaultPrepMinutes,
      'gst_number': gstNumber,
      'gst_verification_status': gstVerificationStatus,
      'operating_hours': operatingHours,
      'open_time': openTime,
      'close_time': closeTime,
      'weekly_holidays': weeklyHolidays,
      'temporary_closed': temporaryClosed,
      'temporary_closed_reason': temporaryClosedReason,
      'is_payout_verified': isPayoutVerified,
      'commission_rate': commissionRate,
      'kyc_status': kycStatus,
      'aadhaar_verified': aadhaarVerified,
      'manual_kyc_submitted': manualKycSubmitted,
    };
  }

  GBStore copyWith({
    String? id,
    String? ownerId,
    String? shopName,
    String? ownerName,
    String? category,
    double? latitude,
    double? longitude,
    String? village,
    String? panchayat,
    String? landmark,
    String? block,
    String? district,
    String? state,
    String? pinCode,
    bool? isOnline,
    bool? isApproved,
    bool? onboardingSubmitted,
    String? rejectionReason,
    bool? isSuspended,
    bool? isFeatured,
    double? rating,
    String? bannerUrl,
    double? distanceKm,
    double? deliveryRadiusKm,
    String? upiId,
    String? payoutMethod,
    String? payoutVerificationStatus,
    String? payoutAccountSummary,
    String? fssaiLicense,
    bool? fssaiVerified,
    bool? supportsPreparedFood,
    int? defaultPrepMinutes,
    String? gstNumber,
    String? gstVerificationStatus,
    Map<String, dynamic>? operatingHours,
    String? openTime,
    String? closeTime,
    List<String>? weeklyHolidays,
    bool? temporaryClosed,
    String? temporaryClosedReason,
    bool? isPayoutVerified,
    double? commissionRate,
    String? kycStatus,
    bool? aadhaarVerified,
    bool? manualKycSubmitted,
  }) {
    return GBStore(
      id: id ?? this.id,
      ownerId: ownerId ?? this.ownerId,
      shopName: shopName ?? this.shopName,
      ownerName: ownerName ?? this.ownerName,
      category: category ?? this.category,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      village: village ?? this.village,
      panchayat: panchayat ?? this.panchayat,
      landmark: landmark ?? this.landmark,
      block: block ?? this.block,
      district: district ?? this.district,
      state: state ?? this.state,
      pinCode: pinCode ?? this.pinCode,
      isOnline: isOnline ?? this.isOnline,
      isApproved: isApproved ?? this.isApproved,
      onboardingSubmitted: onboardingSubmitted ?? this.onboardingSubmitted,
      rejectionReason: rejectionReason ?? this.rejectionReason,
      isSuspended: isSuspended ?? this.isSuspended,
      isFeatured: isFeatured ?? this.isFeatured,
      rating: rating ?? this.rating,
      bannerUrl: bannerUrl ?? this.bannerUrl,
      distanceKm: distanceKm ?? this.distanceKm,
      deliveryRadiusKm: deliveryRadiusKm ?? this.deliveryRadiusKm,
      upiId: upiId ?? this.upiId,
      payoutMethod: payoutMethod ?? this.payoutMethod,
      payoutVerificationStatus: payoutVerificationStatus ?? this.payoutVerificationStatus,
      payoutAccountSummary: payoutAccountSummary ?? this.payoutAccountSummary,
      fssaiLicense: fssaiLicense ?? this.fssaiLicense,
      fssaiVerified: fssaiVerified ?? this.fssaiVerified,
      supportsPreparedFood: supportsPreparedFood ?? this.supportsPreparedFood,
      defaultPrepMinutes: defaultPrepMinutes ?? this.defaultPrepMinutes,
      gstNumber: gstNumber ?? this.gstNumber,
      gstVerificationStatus: gstVerificationStatus ?? this.gstVerificationStatus,
      operatingHours: operatingHours ?? this.operatingHours,
      openTime: openTime ?? this.openTime,
      closeTime: closeTime ?? this.closeTime,
      weeklyHolidays: weeklyHolidays ?? this.weeklyHolidays,
      temporaryClosed: temporaryClosed ?? this.temporaryClosed,
      temporaryClosedReason: temporaryClosedReason ?? this.temporaryClosedReason,
      isPayoutVerified: isPayoutVerified ?? this.isPayoutVerified,
      commissionRate: commissionRate ?? this.commissionRate,
      kycStatus: kycStatus ?? this.kycStatus,
      aadhaarVerified: aadhaarVerified ?? this.aadhaarVerified,
      manualKycSubmitted: manualKycSubmitted ?? this.manualKycSubmitted,
    );
  }
}
