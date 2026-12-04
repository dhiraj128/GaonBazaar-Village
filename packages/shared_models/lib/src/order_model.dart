DateTime parseApiDateTimeToLocal(dynamic raw) {
  final str = (raw ?? '').toString().trim();
  if (str.isEmpty) return DateTime.now();
  final hasOffset = str.endsWith('Z') ||
      str.endsWith('z') ||
      RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(str);
  return DateTime.parse(hasOffset ? str : '${str}Z').toLocal();
}

class GBOrderItem {
  final String id;
  final String productId;
  final String nameEn;
  final String nameHi;
  final String unit;
  final double unitPrice;
  final int quantity;
  final double totalPrice;
  final String? imageUrl;

  GBOrderItem({
    required this.id,
    required this.productId,
    required this.nameEn,
    required this.nameHi,
    required this.unit,
    required this.unitPrice,
    required this.quantity,
    required this.totalPrice,
    this.imageUrl,
  });

  factory GBOrderItem.fromJson(Map<String, dynamic> json) {
    return GBOrderItem(
      id: json['id'] as String,
      productId: json['product_id'] as String,
      nameEn: json['name_en'] as String,
      nameHi: json['name_hi'] as String,
      unit: json['unit'] as String,
      unitPrice: (json['unit_price'] as num).toDouble(),
      quantity: (json['quantity'] as num).toInt(),
      totalPrice: (json['total_price'] as num).toDouble(),
      imageUrl: json['image_url'] as String?,
    );
  }
}

class GBOrderTimelineItem {
  final String status;
  final String title;
  final String? description;
  final DateTime timestamp;

  GBOrderTimelineItem({
    required this.status,
    required this.title,
    this.description,
    required this.timestamp,
  });

  factory GBOrderTimelineItem.fromJson(Map<String, dynamic> json) {
    return GBOrderTimelineItem(
      status: json['status'] as String,
      title: json['title'] as String,
      description: json['description'] as String?,
      timestamp: parseApiDateTimeToLocal(json['timestamp']),
    );
  }
}

class GBOrder {
  final String id;
  final String customerId;
  final String? customerName;
  final String? customerPhone;
  final String storeId;
  final String storeName;
  final String? storePhone;
  final String? runnerId;
  final String? runnerName;
  final String? runnerPhone;
  final String deliveryAddress;
  final double? storeLatitude;
  final double? storeLongitude;
  final String? storeAddress;
  final double? deliveryLatitude;
  final double? deliveryLongitude;
  final double? distanceKm;
  final String? cancellationReason;
  final String status; // PLACED, ACCEPTED, PACKED, RUNNER_ASSIGNED, PICKED_UP, OUT_FOR_DELIVERY, DELIVERED, CANCELLED
  final double subtotal;
  final double deliveryFee;
  final double platformFee;
  final double codFee;
  final double totalAmount;
  final String paymentMethod;
  final String paymentStatus;
  final String? collectionMode;
  final String? paymentOrderId;
  final String? transactionId;
  final double? vendorProcessingDeduction;
  final double? vendorProcessingGst;
  final String? deductionPolicyVersion;
  final String deliveryOtp;
  final double? runnerPayout;
  final DateTime placedAt;
  final DateTime cancelUntil;
  final bool canCancel;
  final int cancelSecondsRemaining;
  final List<GBOrderItem> items;
  final List<GBOrderTimelineItem> timeline;

  GBOrder({
    required this.id,
    required this.customerId,
    this.customerName,
    this.customerPhone,
    required this.storeId,
    required this.storeName,
    this.storePhone,
    this.runnerId,
    this.runnerName,
    this.runnerPhone,
    required this.deliveryAddress,
    this.storeLatitude,
    this.storeLongitude,
    this.storeAddress,
    this.deliveryLatitude,
    this.deliveryLongitude,
    this.distanceKm,
    this.cancellationReason,
    required this.status,
    required this.subtotal,
    required this.deliveryFee,
    required this.platformFee,
    this.codFee = 0.0,
    required this.totalAmount,
    required this.paymentMethod,
    required this.paymentStatus,
    this.collectionMode,
    this.paymentOrderId,
    this.transactionId,
    this.vendorProcessingDeduction,
    this.vendorProcessingGst,
    this.deductionPolicyVersion,
    required this.deliveryOtp,
    this.runnerPayout,
    required this.placedAt,
    required this.cancelUntil,
    required this.canCancel,
    required this.cancelSecondsRemaining,
    required this.items,
    required this.timeline,
  });

  factory GBOrder.fromJson(Map<String, dynamic> json) {
    return GBOrder(
      id: json['id'] as String,
      customerId: json['customer_id'] as String,
      customerName: json['customer_name'] as String?,
      customerPhone: json['customer_phone'] as String?,
      storeId: json['store_id'] as String,
      storeName: json['store_name'] as String,
      storePhone: json['store_phone'] as String?,
      runnerId: json['runner_id'] as String?,
      runnerName: json['runner_name'] as String?,
      runnerPhone: json['runner_phone'] as String?,
      deliveryAddress: json['delivery_address'] as String,
      storeLatitude: (json['store_latitude'] as num?)?.toDouble(),
      storeLongitude: (json['store_longitude'] as num?)?.toDouble(),
      storeAddress: json['store_address'] as String?,
      deliveryLatitude: (json['delivery_latitude'] as num?)?.toDouble(),
      deliveryLongitude: (json['delivery_longitude'] as num?)?.toDouble(),
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
      cancellationReason: json['cancellation_reason'] as String?,
      status: json['status'] as String,
      subtotal: (json['subtotal'] as num).toDouble(),
      deliveryFee: (json['delivery_fee'] as num).toDouble(),
      platformFee: (json['platform_fee'] as num).toDouble(),
      codFee: (json['cod_fee'] as num?)?.toDouble() ?? 0.0,
      totalAmount: (json['total_amount'] as num).toDouble(),
      paymentMethod: json['payment_method'] as String,
      paymentStatus: json['payment_status'] as String,
      collectionMode: json['collection_mode'] as String?,
      paymentOrderId: json['payment_order_id'] as String?,
      transactionId: json['transaction_id'] as String?,
      vendorProcessingDeduction: (json['vendor_processing_deduction'] as num?)?.toDouble(),
      vendorProcessingGst: (json['vendor_processing_gst'] as num?)?.toDouble(),
      deductionPolicyVersion: json['deduction_policy_version'] as String?,
      deliveryOtp: json['delivery_otp'] as String? ?? '',
      runnerPayout: (json['runner_payout'] as num?)?.toDouble() ?? _deriveRunnerPayout((json['delivery_fee'] as num).toDouble()),
      placedAt: parseApiDateTimeToLocal(json['placed_at']),
      cancelUntil: parseApiDateTimeToLocal(json['cancel_until']),
      canCancel: json['can_cancel'] as bool? ?? false,
      cancelSecondsRemaining: (json['cancel_seconds_remaining'] as num?)?.toInt() ?? 0,
      items: (json['items'] as List<dynamic>?)
              ?.map((item) => GBOrderItem.fromJson(item as Map<String, dynamic>))
              .toList() ??
          [],
      timeline: (json['timeline'] as List<dynamic>?)
              ?.map((item) => GBOrderTimelineItem.fromJson(item as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  GBOrder copyWith({
    String? status,
    double? codFee,
    double? totalAmount,
    String? paymentMethod,
    String? paymentStatus,
    String? collectionMode,
    String? paymentOrderId,
    String? transactionId,
  }) {
    return GBOrder(
      id: id,
      customerId: customerId,
      customerName: customerName,
      customerPhone: customerPhone,
      storeId: storeId,
      storeName: storeName,
      storePhone: storePhone,
      runnerId: runnerId,
      runnerName: runnerName,
      runnerPhone: runnerPhone,
      deliveryAddress: deliveryAddress,
      storeLatitude: storeLatitude,
      storeLongitude: storeLongitude,
      storeAddress: storeAddress,
      deliveryLatitude: deliveryLatitude,
      deliveryLongitude: deliveryLongitude,
      distanceKm: distanceKm,
      cancellationReason: cancellationReason,
      status: status ?? this.status,
      subtotal: subtotal,
      deliveryFee: deliveryFee,
      platformFee: platformFee,
      codFee: codFee ?? this.codFee,
      totalAmount: totalAmount ?? this.totalAmount,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      collectionMode: collectionMode ?? this.collectionMode,
      paymentOrderId: paymentOrderId ?? this.paymentOrderId,
      transactionId: transactionId ?? this.transactionId,
      vendorProcessingDeduction: vendorProcessingDeduction,
      vendorProcessingGst: vendorProcessingGst,
      deductionPolicyVersion: deductionPolicyVersion,
      deliveryOtp: deliveryOtp,
      runnerPayout: runnerPayout,
      placedAt: placedAt,
      cancelUntil: cancelUntil,
      canCancel: canCancel,
      cancelSecondsRemaining: cancelSecondsRemaining,
      items: items,
      timeline: timeline,
    );
  }

  static double _deriveRunnerPayout(double deliveryFee) {
    if (deliveryFee <= 15.0) return 12.0;
    if (deliveryFee <= 20.0) return 16.0;
    if (deliveryFee <= 25.0) return 20.0;
    return 28.0;
  }
}

class GBOrderTracking {
  final String orderId;
  final String status;
  final bool isLiveTrackingActive;
  final String gpsStatus; // LIVE, STALE, UNAVAILABLE, AWAITING_PICKUP, AWAITING_RUNNER, COMPLETED, STOPPED
  final int? gpsAgeSeconds;
  final String? runnerName;
  final String? runnerPhone;
  final String? runnerVehicle;
  final double? runnerLatitude;
  final double? runnerLongitude;
  final DateTime? lastLocationUpdatedAt;
  final double? orderDistanceKm;
  final double? remainingDistanceKm;
  final int? estimatedArrivalMinutes;
  final String? distanceType;
  final bool distanceIsApproximate;
  final double? destinationLatitude;
  final double? destinationLongitude;
  final String? destinationAddress;
  final String? destinationVillage;
  final String? destinationLandmark;
  final String? storeName;
  final double? storeLatitude;
  final double? storeLongitude;
  final List<GBOrderTimelineItem> timeline;

  GBOrderTracking({
    required this.orderId,
    required this.status,
    required this.isLiveTrackingActive,
    required this.gpsStatus,
    this.gpsAgeSeconds,
    this.runnerName,
    this.runnerPhone,
    this.runnerVehicle,
    this.runnerLatitude,
    this.runnerLongitude,
    this.lastLocationUpdatedAt,
    this.orderDistanceKm,
    this.remainingDistanceKm,
    this.estimatedArrivalMinutes,
    this.distanceType,
    this.distanceIsApproximate = true,
    this.destinationLatitude,
    this.destinationLongitude,
    this.destinationAddress,
    this.destinationVillage,
    this.destinationLandmark,
    this.storeName,
    this.storeLatitude,
    this.storeLongitude,
    this.timeline = const [],
  });

  factory GBOrderTracking.fromJson(Map<String, dynamic> json) {
    DateTime? parsedLastUpdated;
    final rawUpdated = json['last_location_updated_at'];
    if (rawUpdated != null && rawUpdated.toString().trim().isNotEmpty) {
      parsedLastUpdated = parseApiDateTimeToLocal(rawUpdated);
    }

    return GBOrderTracking(
      orderId: (json['order_id'] ?? '').toString(),
      status: (json['status'] ?? 'PLACED').toString(),
      isLiveTrackingActive: json['is_live_tracking_active'] as bool? ?? false,
      gpsStatus: (json['gps_status'] ?? 'UNAVAILABLE').toString(),
      gpsAgeSeconds: (json['gps_age_seconds'] as num?)?.toInt(),
      runnerName: json['runner_name'] as String?,
      runnerPhone: json['runner_phone'] as String?,
      runnerVehicle: json['runner_vehicle'] as String?,
      runnerLatitude: (json['runner_latitude'] as num?)?.toDouble(),
      runnerLongitude: (json['runner_longitude'] as num?)?.toDouble(),
      lastLocationUpdatedAt: parsedLastUpdated,
      orderDistanceKm: (json['order_distance_km'] as num?)?.toDouble(),
      remainingDistanceKm: (json['remaining_distance_km'] as num?)?.toDouble(),
      estimatedArrivalMinutes: (json['estimated_arrival_minutes'] as num?)?.toInt(),
      distanceType: json['distance_type'] as String?,
      distanceIsApproximate: json['distance_is_approximate'] as bool? ?? true,
      destinationLatitude: (json['destination_latitude'] as num?)?.toDouble(),
      destinationLongitude: (json['destination_longitude'] as num?)?.toDouble(),
      destinationAddress: json['destination_address'] as String?,
      destinationVillage: json['destination_village'] as String?,
      destinationLandmark: json['destination_landmark'] as String?,
      storeName: json['store_name'] as String?,
      storeLatitude: (json['store_latitude'] as num?)?.toDouble(),
      storeLongitude: (json['store_longitude'] as num?)?.toDouble(),
      timeline: (json['timeline'] as List<dynamic>?)
              ?.map((item) => GBOrderTimelineItem.fromJson(item as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }
}


class GBOrderMessage {
  final String id;
  final String orderId;
  final String senderId;
  final String senderRole;
  final String senderName;
  final String messageType; // TEXT, LOCATION_PIN, LIVE_LOCATION_START, LIVE_LOCATION_STOP
  final String? content;
  final double? latitude;
  final double? longitude;
  final String? locationTitle;
  final DateTime createdAt;

  GBOrderMessage({
    required this.id,
    required this.orderId,
    required this.senderId,
    required this.senderRole,
    required this.senderName,
    required this.messageType,
    this.content,
    this.latitude,
    this.longitude,
    this.locationTitle,
    required this.createdAt,
  });

  factory GBOrderMessage.fromJson(Map<String, dynamic> json) {
    return GBOrderMessage(
      id: json['id'] as String,
      orderId: json['order_id'] as String,
      senderId: json['sender_id'] as String,
      senderRole: json['sender_role'] as String,
      senderName: json['sender_name'] as String,
      messageType: json['message_type'] as String? ?? 'TEXT',
      content: json['content'] as String?,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      locationTitle: json['location_title'] as String?,
      createdAt: parseApiDateTimeToLocal(json['created_at']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'order_id': orderId,
      'sender_id': senderId,
      'sender_role': senderRole,
      'sender_name': senderName,
      'message_type': messageType,
      'content': content,
      'latitude': latitude,
      'longitude': longitude,
      'location_title': locationTitle,
      'created_at': createdAt.toIso8601String(),
    };
  }
}