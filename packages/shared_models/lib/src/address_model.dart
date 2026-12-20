class GBAddress {
  final String id;
  final String userId;
  final String title;
  final String recipientName;
  final String phone;
  final double latitude;
  final double longitude;
  final String village;
  final String? tola;
  final String? landmark;
  final String? houseNumber;
  final String? street;
  final String? panchayat;
  final String? postOffice;
  final String? pinCode;
  final String block;
  final String district;
  final String state;
  final bool isDefault;

  GBAddress({
    required this.id,
    required this.userId,
    this.title = 'Home',
    required this.recipientName,
    required this.phone,
    required this.latitude,
    required this.longitude,
    required this.village,
    this.tola,
    this.landmark,
    this.houseNumber,
    this.street,
    this.panchayat,
    this.postOffice,
    this.pinCode,
    this.block = '',
    this.district = '',
    this.state = '',
    this.isDefault = false,
  });

  /// Generic all-India headline: finest village/hamlet FIRST; only falls back to
  /// tola, block, or district when village is empty. Never displays a "Division".
  String get displayHeadline {
    bool isDiv(String s) => s.toLowerCase().contains('division');
    final v = village.trim();
    if (v.isNotEmpty && !isDiv(v)) return v;
    final t = (tola ?? '').trim();
    if (t.isNotEmpty && !isDiv(t)) return t;
    final b = block.trim();
    if (b.isNotEmpty && !isDiv(b)) return b;
    final d = district.trim();
    if (d.isNotEmpty && !isDiv(d)) return d;
    return '';
  }

  /// Generic subline shown underneath [displayHeadline]: Near <landmark>,
  /// <district if different from headline>, <PIN>.
  String get displaySubline {
    final headLow = displayHeadline.toLowerCase();
    final parts = <String>[];
    final lm = (landmark ?? '').trim();
    if (lm.isNotEmpty && lm.toLowerCase() != headLow) {
      parts.add(lm.toLowerCase().startsWith('near ') ? lm : 'Near $lm');
    }
    final d = district.trim();
    if (d.isNotEmpty && !d.toLowerCase().contains('division') && d.toLowerCase() != headLow) {
      parts.add(d);
    }
    final p = (pinCode ?? '').trim();
    if (p.isNotEmpty) {
      parts.add(p);
    }
    return parts.join(', ');
  }

  String get readableAddress {
    final parts = <String>[];
    if (houseNumber != null && houseNumber!.isNotEmpty) parts.add(houseNumber!);
    if (tola != null && tola!.isNotEmpty) parts.add(tola!);
    if (street != null && street!.isNotEmpty) parts.add(street!);
    if (village.trim().isNotEmpty) parts.add(village);
    if (landmark != null && landmark!.isNotEmpty) parts.add('Near $landmark');
    if (panchayat != null && panchayat!.isNotEmpty) parts.add('Panchayat: $panchayat');
    if (postOffice != null && postOffice!.isNotEmpty) parts.add('PO: $postOffice');
    if (block.trim().isNotEmpty) parts.add(block);
    if (district.trim().isNotEmpty) parts.add(district);
    if (state.trim().isNotEmpty) parts.add(state);
    if (pinCode != null && pinCode!.isNotEmpty) parts.add(pinCode!);
    return parts.join(', ');
  }

  factory GBAddress.fromJson(Map<String, dynamic> json) {
    return GBAddress(
      id: json['id'] as String? ?? 'addr_local',
      userId: json['user_id'] as String? ?? '',
      title: json['title'] as String? ?? 'Home',
      recipientName: json['recipient_name'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0.0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0.0,
      village: json['village'] as String? ?? '',
      tola: json['tola'] as String?,
      landmark: json['landmark'] as String?,
      houseNumber: json['house_number'] as String?,
      street: json['street'] as String?,
      panchayat: json['panchayat'] as String?,
      postOffice: json['post_office'] as String?,
      pinCode: json['pin_code'] as String?,
      block: json['block'] as String? ?? '',
      district: json['district'] as String? ?? '',
      state: json['state'] as String? ?? '',
      isDefault: json['is_default'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'title': title,
      'recipient_name': recipientName,
      'phone': phone,
      'latitude': latitude,
      'longitude': longitude,
      'village': village,
      'tola': tola,
      'landmark': landmark,
      'house_number': houseNumber,
      'street': street,
      'panchayat': panchayat,
      'post_office': postOffice,
      'pin_code': pinCode,
      'block': block,
      'district': district,
      'state': state,
      'is_default': isDefault,
    };
  }
}
