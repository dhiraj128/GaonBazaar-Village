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
  final String? category;
  final String? selectedVariantId;
  final String? selectedVariantLabel;
  final String? selectedSize;
  final String? selectedColour;
  final List<Map<String, dynamic>> selectedAddons;
  final int returnWindowHours;
  final String? deviceSerialMasked;
  final String? deviceSerialOrImei;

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
    this.category,
    this.selectedVariantId,
    this.selectedVariantLabel,
    this.selectedSize,
    this.selectedColour,
    this.selectedAddons = const [],
    this.returnWindowHours = 24,
    this.deviceSerialMasked,
    this.deviceSerialOrImei,
  });

  factory GBOrderItem.fromJson(Map<String, dynamic> json) {
    final rawAddons = json['selected_addons'];
    final parsedAddons = rawAddons is List
        ? rawAddons.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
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
      category: json['category'] as String?,
      selectedVariantId: json['selected_variant_id'] as String?,
      selectedVariantLabel: json['selected_variant_label'] as String?,
      selectedSize: json['selected_size'] as String?,
      selectedColour: json['selected_colour'] as String?,
      selectedAddons: parsedAddons,
      returnWindowHours: (json['return_window_hours'] as num?)?.toInt() ?? 24,
      deviceSerialMasked: json['device_serial_masked'] as String?,
      deviceSerialOrImei: json['device_serial_or_imei'] as String?,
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
  final double? originalDeliveryFee;
  final String? offerTag;
  final double platformFee;
  final double codFee;
  final double totalAmount;
  final String paymentMethod;
  final String? paymentSubmethod;
  final String paymentStatus;
  final String? collectionMode;
  final String? foodPrepStatus;
  final int? estimatedPrepMinutes;
  final String? activeReturnStatus;
  final double heldVendorAmount;
  final String? paymentOrderId;
  final String? transactionId;
  final double? vendorProcessingDeduction;
  final double? vendorProcessingGst;
  final String? deductionPolicyVersion;
  final String deliveryOtp;
  final double? runnerPayout;
  final String? cancelReasonCode;
  final bool isAbusiveCancel;
  final String? responsibility;
  final double runnerCancelCompensation;
  final String? handoverCode;
  final String? refundMethod;
  final String? refundTimeline;
  final DateTime placedAt;
  final DateTime? deliveredAt;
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
    this.originalDeliveryFee,
    this.offerTag,
    required this.platformFee,
    this.codFee = 0.0,
    required this.totalAmount,
    required this.paymentMethod,
    this.paymentSubmethod,
    required this.paymentStatus,
    this.collectionMode,
    this.foodPrepStatus,
    this.estimatedPrepMinutes,
    this.activeReturnStatus,
    this.heldVendorAmount = 0.0,
    this.paymentOrderId,
    this.transactionId,
    this.vendorProcessingDeduction,
    this.vendorProcessingGst,
    this.deductionPolicyVersion,
    required this.deliveryOtp,
    this.runnerPayout,
    this.cancelReasonCode,
    this.isAbusiveCancel = false,
    this.responsibility,
    this.runnerCancelCompensation = 0.0,
    this.handoverCode,
    this.refundMethod,
    this.refundTimeline,
    required this.placedAt,
    this.deliveredAt,
    required this.cancelUntil,
    required this.canCancel,
    required this.cancelSecondsRemaining,
    required this.items,
    required this.timeline,
  });

  static String formatShortOrderId(String rawId) {
    final trimmed = rawId.trim();
    if (trimmed.startsWith('rev_ord_') && trimmed.length > 8) {
      return 'REV-${trimmed.substring(8).toUpperCase()}';
    }
    if (trimmed.length > 8) {
      final prefix = trimmed.substring(0, 8).replaceAll(RegExp(r'_+$'), '');
      return prefix.isNotEmpty ? prefix : trimmed.substring(0, 8);
    }
    return trimmed;
  }

  String get shortDisplayId => formatShortOrderId(id);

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
      originalDeliveryFee: (json['original_delivery_fee'] as num?)?.toDouble(),
      offerTag: json['offer_tag'] as String?,
      platformFee: (json['platform_fee'] as num).toDouble(),
      codFee: (json['cod_fee'] as num?)?.toDouble() ?? 0.0,
      totalAmount: (json['total_amount'] as num).toDouble(),
      paymentMethod: json['payment_method'] as String,
      paymentSubmethod: json['payment_submethod'] as String?,
      paymentStatus: json['payment_status'] as String,
      collectionMode: json['collection_mode'] as String?,
      foodPrepStatus: json['food_prep_status'] as String?,
      estimatedPrepMinutes: (json['estimated_prep_minutes'] as num?)?.toInt(),
      activeReturnStatus: json['active_return_status'] as String?,
      heldVendorAmount: (json['held_vendor_amount'] as num?)?.toDouble() ?? 0.0,
      paymentOrderId: json['payment_order_id'] as String?,
      transactionId: json['transaction_id'] as String?,
      vendorProcessingDeduction: (json['vendor_processing_deduction'] as num?)?.toDouble(),
      vendorProcessingGst: (json['vendor_processing_gst'] as num?)?.toDouble(),
      deductionPolicyVersion: json['deduction_policy_version'] as String?,
      deliveryOtp: json['delivery_otp'] as String? ?? '',
      runnerPayout: (json['runner_payout'] as num?)?.toDouble() ?? _deriveRunnerPayout((json['delivery_fee'] as num).toDouble()),
      cancelReasonCode: json['cancel_reason_code'] as String?,
      isAbusiveCancel: json['is_abusive_cancel'] == true,
      responsibility: json['responsibility'] as String?,
      runnerCancelCompensation: (json['runner_cancel_compensation'] as num?)?.toDouble() ?? 0.0,
      handoverCode: json['handover_code'] as String?,
      refundMethod: json['refund_method'] as String?,
      refundTimeline: json['refund_timeline'] as String?,
      placedAt: parseApiDateTimeToLocal(json['placed_at']),
      deliveredAt: json['delivered_at'] != null ? parseApiDateTimeToLocal(json['delivered_at']) : null,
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
    String? paymentSubmethod,
    String? paymentStatus,
    String? collectionMode,
    String? foodPrepStatus,
    int? estimatedPrepMinutes,
    String? activeReturnStatus,
    double? heldVendorAmount,
    String? paymentOrderId,
    String? transactionId,
    String? cancelReasonCode,
    bool? isAbusiveCancel,
    String? responsibility,
    double? runnerCancelCompensation,
    String? handoverCode,
    String? refundMethod,
    String? refundTimeline,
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
      originalDeliveryFee: originalDeliveryFee,
      offerTag: offerTag,
      platformFee: platformFee,
      codFee: codFee ?? this.codFee,
      totalAmount: totalAmount ?? this.totalAmount,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      paymentSubmethod: paymentSubmethod ?? this.paymentSubmethod,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      collectionMode: collectionMode ?? this.collectionMode,
      foodPrepStatus: foodPrepStatus ?? this.foodPrepStatus,
      estimatedPrepMinutes: estimatedPrepMinutes ?? this.estimatedPrepMinutes,
      activeReturnStatus: activeReturnStatus ?? this.activeReturnStatus,
      heldVendorAmount: heldVendorAmount ?? this.heldVendorAmount,
      paymentOrderId: paymentOrderId ?? this.paymentOrderId,
      transactionId: transactionId ?? this.transactionId,
      vendorProcessingDeduction: vendorProcessingDeduction,
      vendorProcessingGst: vendorProcessingGst,
      deductionPolicyVersion: deductionPolicyVersion,
      deliveryOtp: deliveryOtp,
      runnerPayout: runnerPayout,
      cancelReasonCode: cancelReasonCode ?? this.cancelReasonCode,
      isAbusiveCancel: isAbusiveCancel ?? this.isAbusiveCancel,
      responsibility: responsibility ?? this.responsibility,
      runnerCancelCompensation: runnerCancelCompensation ?? this.runnerCancelCompensation,
      handoverCode: handoverCode ?? this.handoverCode,
      refundMethod: refundMethod ?? this.refundMethod,
      refundTimeline: refundTimeline ?? this.refundTimeline,
      placedAt: placedAt,
      deliveredAt: deliveredAt,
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
  final List<List<double>> routePoints;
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
    this.routePoints = const [],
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
      routePoints: (json['route_points'] as List<dynamic>?)
              ?.whereType<List>()
              .where((pt) => pt.length >= 2 && pt[0] is num && pt[1] is num)
              .map((pt) => [(pt[0] as num).toDouble(), (pt[1] as num).toDouble()])
              .toList() ??
          const [],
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
    final senderRole = (json['sender_role'] as String?) ?? 'partner';
    return GBOrderMessage(
      id: (json['id'] ?? '').toString(),
      orderId: (json['order_id'] ?? '').toString(),
      senderId: (json['sender_id'] ?? '').toString(),
      senderRole: senderRole,
      senderName: (json['sender_name'] as String?) ?? senderRole,
      messageType: (json['message_type'] as String? ?? 'TEXT').toUpperCase(),
      content: (json['content'] ?? json['message']) as String?,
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

class GBReturnRequest {
  final String id;
  final String orderId;
  final String? orderItemId;
  final String? productId;
  final String? productNameEn;
  final String? productNameHi;
  final String customerId;
  final String? customerName;
  final String storeId;
  final String? storeName;
  final String? runnerId;
  final String? runnerName;
  final String? category;
  final int quantity;
  final String requestType;
  final String? complaintSubtype;
  final String reason;
  final String? notes;
  final List<String> evidenceUrls;
  final String? requestedVariantId;
  final String? requestedVariantLabel;
  final String? requestedSize;
  final String? requestedColour;
  final bool noPickupRequired;
  final bool statutoryException;
  final int returnWindowHours;
  final String status;
  final String vendorStatus;
  final String? vendorNotes;
  final String adminStatus;
  final String? adminNotes;
  final String? responsibility;
  final String? responsibilityNotes;
  final double runnerCompensationAmount;
  final String? rejectionReason;
  final String? pickupOtp;
  final String? exchangeDeliveryOtp;
  final double refundAmount;
  final double heldVendorAmount;
  final String? refundStatus;
  final String? gatewayRefundId;
  final String? refundMethod;
  final String? refundTimeline;
  final bool refundProcessed;
  final bool restockApplied;
  final String? orderPaymentMethod;
  final String? orderPaymentStatus;
  final DateTime? createdAt;

  GBReturnRequest({
    required this.id,
    required this.orderId,
    this.orderItemId,
    this.productId,
    this.productNameEn,
    this.productNameHi,
    required this.customerId,
    this.customerName,
    required this.storeId,
    this.storeName,
    this.runnerId,
    this.runnerName,
    this.category,
    this.quantity = 1,
    this.requestType = 'RETURN',
    this.complaintSubtype,
    required this.reason,
    this.notes,
    this.evidenceUrls = const [],
    this.requestedVariantId,
    this.requestedVariantLabel,
    this.requestedSize,
    this.requestedColour,
    this.noPickupRequired = false,
    this.statutoryException = false,
    this.returnWindowHours = 24,
    required this.status,
    this.vendorStatus = 'PENDING',
    this.vendorNotes,
    this.adminStatus = 'PENDING',
    this.adminNotes,
    this.responsibility,
    this.responsibilityNotes,
    this.runnerCompensationAmount = 0.0,
    this.rejectionReason,
    this.pickupOtp,
    this.exchangeDeliveryOtp,
    this.refundAmount = 0.0,
    this.heldVendorAmount = 0.0,
    this.refundStatus,
    this.gatewayRefundId,
    this.refundMethod,
    this.refundTimeline,
    this.refundProcessed = false,
    this.restockApplied = false,
    this.orderPaymentMethod,
    this.orderPaymentStatus,
    this.createdAt,
  });

  factory GBReturnRequest.fromJson(Map<String, dynamic> json) {
    final rawEv = json['evidence_urls'];
    return GBReturnRequest(
      id: (json['id'] ?? '').toString(),
      orderId: (json['order_id'] ?? '').toString(),
      orderItemId: json['order_item_id']?.toString(),
      productId: json['product_id']?.toString(),
      productNameEn: json['product_name_en']?.toString(),
      productNameHi: json['product_name_hi']?.toString(),
      customerId: (json['customer_id'] ?? '').toString(),
      customerName: json['customer_name']?.toString(),
      storeId: (json['store_id'] ?? '').toString(),
      storeName: json['store_name']?.toString(),
      runnerId: json['runner_id']?.toString(),
      runnerName: json['runner_name']?.toString(),
      category: json['category']?.toString(),
      quantity: (json['quantity'] as num?)?.toInt() ?? 1,
      requestType: (json['request_type'] ?? 'RETURN').toString(),
      complaintSubtype: json['complaint_subtype']?.toString(),
      reason: (json['reason'] ?? '').toString(),
      notes: json['notes']?.toString(),
      evidenceUrls: rawEv is List ? rawEv.map((e) => e.toString()).toList() : const [],
      requestedVariantId: json['requested_variant_id']?.toString(),
      requestedVariantLabel: json['requested_variant_label']?.toString(),
      requestedSize: json['requested_size']?.toString(),
      requestedColour: json['requested_colour']?.toString(),
      noPickupRequired: json['no_pickup_required'] == true,
      statutoryException: json['statutory_exception'] == true,
      returnWindowHours: (json['return_window_hours'] as num?)?.toInt() ?? 24,
      status: (json['status'] ?? 'REQUESTED').toString(),
      vendorStatus: (json['vendor_status'] ?? 'PENDING').toString(),
      vendorNotes: json['vendor_notes']?.toString(),
      adminStatus: (json['admin_status'] ?? 'PENDING').toString(),
      adminNotes: json['admin_notes']?.toString(),
      responsibility: json['responsibility']?.toString(),
      responsibilityNotes: json['responsibility_notes']?.toString(),
      runnerCompensationAmount: (json['runner_compensation_amount'] as num?)?.toDouble() ?? 0.0,
      rejectionReason: json['rejection_reason']?.toString(),
      pickupOtp: json['pickup_otp']?.toString(),
      exchangeDeliveryOtp: json['exchange_delivery_otp']?.toString(),
      refundAmount: (json['refund_amount'] as num?)?.toDouble() ?? 0.0,
      heldVendorAmount: (json['held_vendor_amount'] as num?)?.toDouble() ?? 0.0,
      refundStatus: json['refund_status']?.toString(),
      gatewayRefundId: json['gateway_refund_id']?.toString(),
      refundMethod: json['refund_method']?.toString(),
      refundTimeline: json['refund_timeline']?.toString(),
      refundProcessed: json['refund_processed'] == true,
      restockApplied: json['restock_applied'] == true,
      orderPaymentMethod: json['order_payment_method']?.toString(),
      orderPaymentStatus: json['order_payment_status']?.toString(),
      createdAt: json['created_at'] != null ? parseApiDateTimeToLocal(json['created_at']) : null,
    );
  }
}

class GBPaymentCapabilities {
  final bool onlineEnabled;
  final bool codEnabled;
  final String mode;
  final bool upiIntentEnabled;
  final bool cardsEnabled;
  final bool debitCardEnabled;
  final bool creditCardEnabled;
  final bool netbankingEnabled;
  final List<Map<String, String>> netbankingBanks;
  final bool emiEnabled;
  final bool creditCardEmiEnabled;
  final bool debitCardEmiEnabled;
  final int emiMinAmountInr;
  final List<String> emiProviders;
  final List<Map<String, dynamic>> emiPlans;
  final bool cardlessEmiEnabled;
  final List<String> cardlessEmiProviders;
  final bool savedCardsEnabled;
  final String savedCardsStatus;
  final bool noCostEmiEnabled;
  final bool splitPaymentsEnabled;
  final List<String> supportedMethods;

  const GBPaymentCapabilities({
    this.onlineEnabled = true,
    this.codEnabled = true,
    this.mode = 'live',
    this.upiIntentEnabled = true,
    this.cardsEnabled = true,
    this.debitCardEnabled = true,
    this.creditCardEnabled = true,
    this.netbankingEnabled = true,
    this.netbankingBanks = const [],
    this.emiEnabled = false,
    this.creditCardEmiEnabled = false,
    this.debitCardEmiEnabled = false,
    this.emiMinAmountInr = 3000,
    this.emiProviders = const [],
    this.emiPlans = const [],
    this.cardlessEmiEnabled = false,
    this.cardlessEmiProviders = const [],
    this.savedCardsEnabled = false,
    this.savedCardsStatus = 'PENDING_PROVIDER_ACTIVATION',
    this.noCostEmiEnabled = false,
    this.splitPaymentsEnabled = false,
    this.supportedMethods = const ['UPI_GPAY', 'UPI_PHONEPE', 'UPI_PAYTM', 'UPI_OTHER', 'CARD', 'NETBANKING', 'COD'],
  });

  factory GBPaymentCapabilities.fromJson(Map<String, dynamic> json) {
    final hasExplicitCaps = json.containsKey('cards_enabled') || json.containsKey('supported_methods');
    if (!hasExplicitCaps) {
      return const GBPaymentCapabilities();
    }
    final rawBanks = json['netbanking_banks'];
    final banks = rawBanks is List
        ? rawBanks.whereType<Map>().map((b) => {
              'code': (b['code'] ?? '').toString(),
              'name': (b['name'] ?? b['code'] ?? '').toString(),
            }).toList()
        : <Map<String, String>>[];
    final rawEmiPlans = json['emi_plans'];
    final emiPlans = rawEmiPlans is List
        ? rawEmiPlans.whereType<Map>().map((p) => Map<String, dynamic>.from(p)).toList()
        : <Map<String, dynamic>>[];
    final emiOn = json['emi_enabled'] == true;
    final creditOn = json['credit_card_enabled'] == true;
    final debitOn = json['debit_card_enabled'] == true;
    return GBPaymentCapabilities(
      onlineEnabled: json['online_enabled'] != false,
      codEnabled: json['cod_enabled'] != false,
      mode: (json['mode'] ?? 'live').toString(),
      upiIntentEnabled: json['upi_intent_enabled'] != false,
      cardsEnabled: json['cards_enabled'] == true,
      debitCardEnabled: debitOn,
      creditCardEnabled: creditOn,
      netbankingEnabled: json['netbanking_enabled'] == true,
      netbankingBanks: banks,
      emiEnabled: emiOn,
      creditCardEmiEnabled: json['credit_card_emi_enabled'] != null
          ? json['credit_card_emi_enabled'] == true
          : (emiOn && creditOn),
      debitCardEmiEnabled: json['debit_card_emi_enabled'] != null
          ? json['debit_card_emi_enabled'] == true
          : (emiOn && debitOn),
      emiMinAmountInr: (json['emi_min_amount_inr'] as num?)?.toInt() ?? 3000,
      emiProviders: (json['emi_providers'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      emiPlans: emiPlans,
      cardlessEmiEnabled: json['cardless_emi_enabled'] == true,
      cardlessEmiProviders: (json['cardless_emi_providers'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      savedCardsEnabled: json['saved_cards_enabled'] == true,
      savedCardsStatus: (json['saved_cards_status'] ?? 'PENDING_PROVIDER_ACTIVATION').toString(),
      noCostEmiEnabled: json['no_cost_emi_enabled'] == true,
      splitPaymentsEnabled: json['split_payments_enabled'] == true,
      supportedMethods: (json['supported_methods'] as List?)?.map((e) => e.toString()).toList() ?? const ['COD'],
    );
  }
}

class GBSavedCard {
  final String id;
  final String tokenId;
  final String network;
  final String cardType;
  final String? issuer;
  final String last4;
  final String? expiryMonth;
  final String? expiryYear;

  const GBSavedCard({
    required this.id,
    required this.tokenId,
    required this.network,
    this.cardType = 'card',
    this.issuer,
    required this.last4,
    this.expiryMonth,
    this.expiryYear,
  });

  factory GBSavedCard.fromJson(Map<String, dynamic> json) {
    return GBSavedCard(
      id: (json['id'] ?? json['token_id'] ?? '').toString(),
      tokenId: (json['token_id'] ?? json['id'] ?? '').toString(),
      network: (json['network'] ?? 'CARD').toString(),
      cardType: (json['card_type'] ?? 'card').toString(),
      issuer: json['issuer']?.toString(),
      last4: (json['last4'] ?? '0000').toString(),
      expiryMonth: json['expiry_month']?.toString(),
      expiryYear: json['expiry_year']?.toString(),
    );
  }

  String get maskedDisplay => '•••• $last4';

  String get expiryLabel {
    if (expiryMonth == null || expiryMonth!.isEmpty || expiryYear == null || expiryYear!.isEmpty) {
      return '';
    }
    final m = expiryMonth!.padLeft(2, '0');
    final y = expiryYear!.length > 2 ? expiryYear!.substring(expiryYear!.length - 2) : expiryYear!;
    return '$m/$y';
  }
}