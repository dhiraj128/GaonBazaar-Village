import 'order_model.dart' show parseApiDateTimeToLocal;

class GBNotification {
  final String id;
  final String title;
  final String? titleHi;
  final String body;
  final String? bodyHi;
  final DateTime timestamp;
  final bool isRead;
  final String type; // 'order', 'delivery', 'payment', 'system', 'approval'
  final String? referenceType;
  final String? referenceId;
  final Map<String, dynamic>? metadata;

  const GBNotification({
    required this.id,
    required this.title,
    this.titleHi,
    required this.body,
    this.bodyHi,
    required this.timestamp,
    this.isRead = false,
    this.type = 'system',
    this.referenceType,
    this.referenceId,
    this.metadata,
  });

  String localizedTitle(bool isHindi) =>
      (isHindi && titleHi != null && titleHi!.trim().isNotEmpty) ? titleHi! : title;

  String localizedBody(bool isHindi) =>
      (isHindi && bodyHi != null && bodyHi!.trim().isNotEmpty) ? bodyHi! : body;

  GBNotification copyWith({
    String? id,
    String? title,
    String? titleHi,
    String? body,
    String? bodyHi,
    DateTime? timestamp,
    bool? isRead,
    String? type,
    String? referenceType,
    String? referenceId,
    Map<String, dynamic>? metadata,
  }) {
    return GBNotification(
      id: id ?? this.id,
      title: title ?? this.title,
      titleHi: titleHi ?? this.titleHi,
      body: body ?? this.body,
      bodyHi: bodyHi ?? this.bodyHi,
      timestamp: timestamp ?? this.timestamp,
      isRead: isRead ?? this.isRead,
      type: type ?? this.type,
      referenceType: referenceType ?? this.referenceType,
      referenceId: referenceId ?? this.referenceId,
      metadata: metadata ?? this.metadata,
    );
  }

  factory GBNotification.fromJson(Map<String, dynamic> json) {
    final rawTime = json['timestamp'] ?? json['created_at'];
    DateTime parsedTime;
    if (rawTime != null && rawTime.toString().trim().isNotEmpty) {
      try {
        parsedTime = parseApiDateTimeToLocal(rawTime);
      } catch (_) {
        parsedTime = DateTime.now();
      }
    } else {
      parsedTime = DateTime.now();
    }
    return GBNotification(
      id: json['id']?.toString() ?? 'notif_${DateTime.now().millisecondsSinceEpoch}',
      title: json['title']?.toString() ?? '',
      titleHi: json['title_hi']?.toString(),
      body: json['body']?.toString() ?? '',
      bodyHi: json['body_hi']?.toString(),
      timestamp: parsedTime,
      isRead: json['is_read'] as bool? ?? json['isRead'] as bool? ?? false,
      type: json['type']?.toString() ?? 'system',
      referenceType: json['reference_type']?.toString(),
      referenceId: json['reference_id']?.toString(),
      metadata: json['metadata'] is Map
          ? Map<String, dynamic>.from(json['metadata'] as Map)
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      if (titleHi != null) 'title_hi': titleHi,
      'body': body,
      if (bodyHi != null) 'body_hi': bodyHi,
      'timestamp': timestamp.toIso8601String(),
      'is_read': isRead,
      'type': type,
      if (referenceType != null) 'reference_type': referenceType,
      if (referenceId != null) 'reference_id': referenceId,
      if (metadata != null) 'metadata': metadata,
    };
  }
}
