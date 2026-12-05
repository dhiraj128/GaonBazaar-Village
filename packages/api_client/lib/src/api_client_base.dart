import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:shared_models/shared_models.dart';
import 'endpoints.dart';

class ApiResponse<T> {
  final bool isSuccess;
  final T? data;
  final String? errorMessage;
  final int statusCode;

  ApiResponse({
    required this.isSuccess,
    this.data,
    this.errorMessage,
    required this.statusCode,
  });
}

class GBApiClient {
  String baseUrl;
  String? _authToken;
  String currentLanguage = "en";
  final http.Client? _customHttpClient;
  http.Client? _cachedHttpClient;
  Zone? _cachedHttpClientZone;
  DateTime? _lastHealthProbeOk;
  final Map<String, Future<ApiResponse<Map<String, dynamic>>>> _inFlightOtpSends = {};

  GBApiClient({
    String? customBaseUrl,
    String initialLanguage = "en",
    http.Client? httpClient,
  })  : baseUrl = customBaseUrl ?? Endpoints.baseUrl,
        currentLanguage = initialLanguage,
        _customHttpClient = httpClient;

  http.Client get _httpClient {
    final custom = _customHttpClient;
    if (custom != null) return custom;
    final currentZone = Zone.current;
    if (_cachedHttpClient != null && identical(_cachedHttpClientZone, currentZone)) {
      return _cachedHttpClient!;
    }
    if (_cachedHttpClient != null) {
      // Child Zone (e.g. test HttpOverrides.runZoned) creates client inside that zone's overrides.
      return http.Client();
    }
    _cachedHttpClientZone = currentZone;
    _cachedHttpClient = http.Client();
    return _cachedHttpClient!;
  }

  void setAuthToken(String token) {
    _authToken = token;
  }

  void clearAuthToken() {
    _authToken = null;
  }

  void setLanguage(String lang) {
    currentLanguage = lang.toLowerCase() == "hi" ? "hi" : "en";
  }

  Map<String, String> _headers() {
    final headers = {
      "Content-Type": "application/json",
      "Accept": "application/json",
      "Accept-Language": currentLanguage,
    };
    if (_authToken != null) {
      headers["Authorization"] = "Bearer $_authToken";
    }
    return headers;
  }

  String _cleanErrorMessage(dynamic e) {
    final str = e.toString().toLowerCase();
    final isEn = currentLanguage == "en";
    if (str.contains("timed out") || str.contains("timeout")) {
      return isEn
          ? "Server response timed out. Please retry."
          : "सर्वर से संपर्क में समय लग रहा है। कृपया कुछ सेकंड बाद पुनः प्रयास करें।";
    }
    if (str.contains("socketexception") ||
        str.contains("operation not permitted") ||
        str.contains("connection refused") ||
        str.contains("connection closed") ||
        str.contains("handshakeexception") ||
        str.contains("httpexception") ||
        str.contains("clientexception") ||
        str.contains("network is unreachable") ||
        str.contains("failed host lookup")) {
      return isEn
          ? "Unable to connect to server. Please check your internet connection."
          : "इंटरनेट कनेक्शन नहीं मिल पा रहा है। कृपया नेटवर्क जांचें।";
    }
    return isEn
        ? "Something went wrong. Please try again."
        : "अनपेक्षित त्रुटि हुई। कृपया दोबारा प्रयास करें।";
  }

  String _sanitizeErrorMessage(int statusCode, dynamic detail) {
    final isEn = currentLanguage == "en";
    if (detail is String && detail.trim().isNotEmpty) {
      final text = detail.trim();
      final low = text.toLowerCase();
      if (low.contains("traceback") ||
          low.contains("sqlalchemy") ||
          low.contains("psycopg") ||
          low.contains("foreignkey") ||
          low.contains("integrityerror") ||
          low.contains("syntaxerror") ||
          low.contains("operationalerror") ||
          low.contains("internal server error") ||
          low.contains("stack trace")) {
        return isEn
            ? "Service temporarily busy. Please retry shortly."
            : "सेवा वर्तमान में व्यस्त है। कृपया कुछ क्षण बाद पुनः प्रयास करें।";
      }
      if (text.contains("(") && text.endsWith(")")) {
        final startIdx = text.lastIndexOf("(");
        final enPart = text.substring(startIdx + 1, text.length - 1).trim();
        final hiPart = text.substring(0, startIdx).trim();
        if (isEn && enPart.isNotEmpty) {
          return enPart;
        } else if (!isEn && hiPart.isNotEmpty) {
          return hiPart;
        }
      }
      if (low.contains("age_under_18") || low.contains("at least 18 years")) {
        return isEn
            ? "Partner age must be at least 18 years for onboarding."
            : "पंजीकरण के लिए उम्र कम से कम 18 वर्ष होनी चाहिए।";
      }
      if (low.contains("invalid_dob") || low.contains("parse date of birth")) {
        return isEn
            ? "Please enter a valid date of birth (DD-MM-YYYY). Age must be 18 years or above."
            : "कृपया सही जन्म तिथि (दिन-माह-वर्ष) दर्ज करें। उम्र 18 वर्ष या उससे अधिक होनी चाहिए।";
      }
      if (low.contains("invalid_kyc_document")) {
        return isEn
            ? "Please upload clear Aadhaar Front and Back photos or PDF (up to 8 MB)."
            : "कृपया आधार के आगे और पीछे की स्पष्ट फोटो या पीडीएफ (अधिकतम 8 एमबी) अपलोड करें।";
      }
      if (low.contains("aadhaar secure qr verification") && low.contains("mandatory")) {
        return isEn
            ? "Complete Aadhaar QR/PDF verification or manual Aadhaar document upload before submitting."
            : "आगे बढ़ने के लिए आधार क्यूआर/पीडीएफ सत्यापन या मैनुअल आधार दस्तावेज़ अपलोड पूरा करें।";
      }
      if (low.contains("consent must be accepted")) {
        return isEn
            ? "Please accept the Aadhaar verification consent before continuing."
            : "आगे बढ़ने से पहले कृपया आधार सत्यापन की सहमति स्वीकार करें।";
      }
      if (low.contains("invalid upi id")) {
        return isEn
            ? "Please enter a valid UPI ID (for example: name@okaxis)."
            : "कृपया सही यूपीआई आईडी दर्ज करें।";
      }
      if (low.contains("invalid ifsc")) {
        return isEn
            ? "Please enter a valid 11-character IFSC code."
            : "कृपया सही 11 अक्षरों का आईएफएससी कोड दर्ज करें।";
      }
      if (low.contains("invalid bank account")) {
        return isEn
            ? "Please enter a valid 9 to 18 digit bank account number."
            : "कृपया 9 से 18 अंकों का सही बैंक खाता नंबर दर्ज करें।";
      }
      if (low.contains("either a bank account or upi id")) {
        return isEn
            ? "Please provide either a bank account or UPI ID for payouts."
            : "पेआउट के लिए कृपया बैंक खाता या यूपीआई आईडी में से कम से कम एक विवरण दर्ज करें।";
      }
      if (low.contains("bank account and upi payout details do not match")) {
        return isEn
            ? "Please select either bank transfer or UPI so payout details are consistent."
            : "कृपया बैंक खाता या यूपीआई में से एक ही भुगतान माध्यम चुनें।";
      }
      return text;
    }
    if (detail is List && detail.isNotEmpty) {
      final first = detail.first;
      if (first is Map && first.containsKey("msg")) {
        return "${first['msg']}";
      }
      return isEn ? "Please check the entered details." : "कृपया दर्ज की गई जानकारी की जांच करें।";
    }
    switch (statusCode) {
      case 400:
        return isEn ? "Invalid request. Please verify details and retry." : "अमान्य अनुरोध। कृपया पुनः प्रयास करें।";
      case 401:
        return isEn ? "Session expired. Please sign in again." : "सत्र समाप्त हो गया है। कृपया पुनः लॉगिन करें।";
      case 403:
        return isEn ? "You do not have permission for this action." : "इस कार्रवाई की अनुमति नहीं है।";
      case 404:
        return isEn ? "Requested information not found." : "अनुरोधित जानकारी उपलब्ध नहीं है।";
      case 409:
        return isEn ? "Status updated. Please refresh." : "ऑर्डर स्थिति बदल चुकी है। कृपया स्क्रीन ताज़ा करें।";
      case 422:
        return isEn ? "Please verify the entered details." : "कृपया दर्ज की गई जानकारी जांचें।";
      case 429:
        return isEn ? "Too many requests. Please wait before retrying." : "कृपया पुनः प्रयास करने से पहले प्रतीक्षा करें।";
      case 500:
      case 502:
      case 503:
      case 504:
        return isEn
            ? "Service unavailable. Please check your connection and retry shortly."
            : "सेवा अस्थायी रूप से अनुपलब्ध है। कृपया थोड़ी देर बाद पुनः प्रयास करें।";
      default:
        return isEn ? "Unable to complete request. Please try again." : "अनपेक्षित समस्या हुई। कृपया दोबारा प्रयास करें।";
    }
  }

  String _extractErrorMessage(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic> && decoded.containsKey('detail')) {
        return _sanitizeErrorMessage(response.statusCode, decoded['detail']);
      }
    } catch (_) {}
    return _sanitizeErrorMessage(response.statusCode, null);
  }

  /// Automatically verifies backend host connectivity using persistent HTTP keep-alive.
  /// If the configured baseUrl is HTTPS, it warms only that endpoint without falling back to LAN probes.
  Future<void> probeAndSelectHost() async {
    if (baseUrl.startsWith('https://')) {
      final lastOk = _lastHealthProbeOk;
      if (lastOk != null && DateTime.now().difference(lastOk) < const Duration(seconds: 60)) {
        return;
      }
      try {
        final healthUri = Uri.parse(baseUrl.replaceAll('/api/v1', '/health'));
        final response = await _httpClient.get(healthUri).timeout(const Duration(seconds: 8));
        if (response.statusCode == 200) {
          _lastHealthProbeOk = DateTime.now();
        }
      } catch (_) {
        // Cold-start or transient network glitch; baseUrl remains unchanged
      }
      return;
    }

    for (final candidate in Endpoints.candidateBaseUrls) {
      try {
        final healthUri = Uri.parse(candidate.replaceAll('/api/v1', '/health'));
        final response = await _httpClient.get(healthUri).timeout(const Duration(milliseconds: 1200));
        if (response.statusCode == 200) {
          baseUrl = candidate;
          _lastHealthProbeOk = DateTime.now();
          return;
        }
      } catch (_) {
        // Try next candidate
      }
    }
  }

  /// Executes an idempotent GET with bounded retry for transient weak-network glitches.
  Future<http.Response> _getWithRetry(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 20),
    int maxAttempts = 2,
  }) async {
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        return await _httpClient.get(uri, headers: headers ?? _headers()).timeout(timeout);
      } catch (e) {
        final msg = e.toString().toLowerCase();
        final isTransient = e is TimeoutException ||
            msg.contains('timed out') ||
            msg.contains('socketexception') ||
            msg.contains('connection closed') ||
            msg.contains('clientexception');
        if (!isTransient || attempt >= maxAttempts) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 350 * attempt));
      }
    }
    throw StateError('Unreachable');
  }

  // --- Auth APIs ---
  Future<ApiResponse<Map<String, dynamic>>> sendOtp({
    required String phone,
    String role = 'customer',
  }) {
    final cleanPhone = phone.trim();
    final key = '$role:$cleanPhone';
    final inflight = _inFlightOtpSends[key];
    if (inflight != null) {
      return inflight;
    }
    final fut = _performSendOtp(phone: cleanPhone, role: role).whenComplete(() {
      _inFlightOtpSends.remove(key);
    });
    _inFlightOtpSends[key] = fut;
    return fut;
  }

  Future<ApiResponse<Map<String, dynamic>>> _performSendOtp({
    required String phone,
    required String role,
  }) async {
    try {
      final response = await _httpClient
          .post(
            Uri.parse('$baseUrl${Endpoints.sendOtp}'),
            headers: _headers(),
            body: jsonEncode({'phone': phone, 'role': role}),
          )
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> verifyOtp({
    required String phone,
    required String otp,
    String? sessionId,
    String role = 'customer',
    String? preferredLanguage,
  }) async {
    try {
      final response = await _httpClient
          .post(
            Uri.parse('$baseUrl${Endpoints.verifyOtp}'),
            headers: _headers(),
            body: jsonEncode({
              'phone': phone,
              'otp': otp,
              'session_id': sessionId,
              'role': role,
              if (preferredLanguage != null) 'preferred_language': preferredLanguage,
            }),
          )
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (data.containsKey('access_token')) {
          setAuthToken(data['access_token'] as String);
        }
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> refreshSessionToken(String refreshToken) async {
    try {
      final response = await _httpClient
          .post(
            Uri.parse('$baseUrl${Endpoints.refreshToken}'),
            headers: _headers(),
            body: jsonEncode({'refresh_token': refreshToken}),
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (data['access_token'] is String && (data['access_token'] as String).isNotEmpty) {
          setAuthToken(data['access_token'] as String);
        }
        return ApiResponse(isSuccess: true, data: data, statusCode: 200);
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<bool>> logoutSession({String? refreshToken}) async {
    try {
      final hasRefresh = refreshToken != null && refreshToken.trim().isNotEmpty;
      final response = await _httpClient
          .post(
            Uri.parse('$baseUrl${Endpoints.logout}'),
            headers: _headers(),
            body: hasRefresh ? jsonEncode({'refresh_token': refreshToken.trim()}) : null,
          )
          .timeout(const Duration(seconds: 8));
      return ApiResponse(isSuccess: response.statusCode == 200, data: response.statusCode == 200, statusCode: response.statusCode);
    } catch (_) {
      return ApiResponse(isSuccess: false, data: false, statusCode: 500);
    }
  }

  Future<ApiResponse<GBUser>> getCurrentUser() async {
    try {
      final response = await _getWithRetry(
        Uri.parse('$baseUrl${Endpoints.currentUser}'),
        timeout: const Duration(seconds: 20),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: GBUser.fromJson(data), statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<GBUser>> updateProfile({
    String? name,
    String? email,
    String? preferredLanguage,
    String? avatarUrl,
    String? primaryVillage,
    String? primaryPanchayat,
    String? preferredPaymentMethod,
    String? savedUpiId,
  }) async {
    try {
      final payload = <String, dynamic>{};
      if (name != null) payload['name'] = name;
      if (email != null) payload['email'] = email;
      if (preferredLanguage != null) payload['preferred_language'] = preferredLanguage;
      if (avatarUrl != null) payload['avatar_url'] = avatarUrl;
      if (primaryVillage != null) payload['primary_village'] = primaryVillage;
      if (primaryPanchayat != null) payload['primary_panchayat'] = primaryPanchayat;
      if (preferredPaymentMethod != null) payload['preferred_payment_method'] = preferredPaymentMethod;
      if (savedUpiId != null) payload['saved_upi_id'] = savedUpiId;

      final response = await http.patch(
        Uri.parse('$baseUrl${Endpoints.updateProfile}'),
        headers: _headers(),
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: GBUser.fromJson(data), statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<GBUser>> uploadAvatar(String avatarData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl${Endpoints.uploadAvatar}'),
        headers: _headers(),
        body: jsonEncode({'avatar_data': avatarData}),
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: GBUser.fromJson(data), statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> deleteAccount({String? reason}) async {
    try {
      final response = await http.delete(
        Uri.parse('$baseUrl${Endpoints.currentUser}'),
        headers: _headers(),
        body: jsonEncode({
          'reason': reason ?? 'User requested account deletion',
          'confirm': true,
        }),
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode == 200 || response.statusCode == 204) {
        final data = response.body.isNotEmpty
            ? jsonDecode(response.body) as Map<String, dynamic>
            : <String, dynamic>{'status': 'SUCCESS'};
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Store & Catalog APIs ---
  Future<ApiResponse<List<GBStore>>> getNearbyStores({
    required double latitude,
    required double longitude,
    double radiusKm = 8.0,
    bool featuredOnly = false,
  }) async {
    try {
      var urlStr = '$baseUrl${Endpoints.nearbyStores}?latitude=$latitude&longitude=$longitude&radius_km=$radiusKm';
      if (featuredOnly) {
        urlStr += '&featured_only=true';
      }
      final response = await _getWithRetry(
        Uri.parse(urlStr),
        timeout: const Duration(seconds: 20),
      );

      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List)
            .map((item) => GBStore.fromJson(item as Map<String, dynamic>))
            .toList();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<GBStore>> getStoreDetails(String storeId) async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.storeDetails(storeId)}'), headers: _headers())
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: GBStore.fromJson(data), statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<List<GBProduct>>> getStoreProducts(String storeId) async {
    try {
      final response = await _getWithRetry(
        Uri.parse('$baseUrl${Endpoints.storeProducts(storeId)}'),
        timeout: const Duration(seconds: 20),
      );

      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List)
            .map((item) => GBProduct.fromJson(item as Map<String, dynamic>))
            .toList();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<List<GBCategory>>> getCategories() async {
    try {
      final response = await _getWithRetry(
        Uri.parse('$baseUrl${Endpoints.categories}'),
        timeout: const Duration(seconds: 20),
      );

      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List)
            .map((item) => GBCategory.fromJson(item as Map<String, dynamic>))
            .toList();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<List<Map<String, dynamic>>>> getGlobalCatalog({
    String? query,
    String? category,
  }) async {
    try {
      final params = <String, String>{};
      if (query != null && query.trim().isNotEmpty) {
        params['query'] = query.trim();
      }
      if (category != null && category.trim().isNotEmpty && category != 'All') {
        params['category'] = category.trim();
      }
      final uri = Uri.parse('$baseUrl${Endpoints.globalCatalog}')
          .replace(queryParameters: params.isEmpty ? null : params);
      final response = await http
          .get(uri, headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List).cast<Map<String, dynamic>>();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> uploadVendorProductImage(
    Uint8List bytes,
    String filename,
  ) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.vendorProductUploadImage}'),
            headers: _headers(),
            body: jsonEncode({
              'filename': filename,
              'content_base64': base64Encode(bytes),
            }),
          )
          .timeout(const Duration(seconds: 50));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Orders APIs ---
  Future<ApiResponse<GBOrder>> createOrder({
    required String storeId,
    required String deliveryAddressId,
    required String paymentMethod,
    required List<Map<String, dynamic>> items,
    String? customerNotes,
    String? idempotencyKey,
  }) async {
    try {
      final headers = Map<String, String>.from(_headers());
      if (idempotencyKey != null && idempotencyKey.trim().isNotEmpty) {
        headers['X-Idempotency-Key'] = idempotencyKey.trim();
      }
      final response = await http.post(
        Uri.parse('$baseUrl${Endpoints.createOrder}'),
        headers: headers,
        body: jsonEncode({
          'store_id': storeId,
          'delivery_address_id': deliveryAddressId,
          'payment_method': paymentMethod,
          'items': items,
          'customer_notes': customerNotes,
        }),
      ).timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 || response.statusCode == 201) {
        return ApiResponse(
          isSuccess: true,
          data: GBOrder.fromJson(data),
          statusCode: response.statusCode,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<List<GBOrder>>> getCustomerOrders() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.customerOrders}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List)
            .map((item) => GBOrder.fromJson(item as Map<String, dynamic>))
            .toList();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<GBOrder>> getOrderDetails(String orderId) async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.orderDetails(orderId)}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: GBOrder.fromJson(data),
          statusCode: response.statusCode,
        );
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<GBOrderTracking>> getOrderTracking(String orderId) async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.orderTracking(orderId)}'), headers: _headers())
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(
          isSuccess: true,
          data: GBOrderTracking.fromJson(data),
          statusCode: response.statusCode,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> syncCart({
    required String storeId,
    double? deliveryLatitude,
    double? deliveryLongitude,
    String paymentMethod = 'ONLINE',
    required List<Map<String, dynamic>> items,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl${Endpoints.syncCart}'),
        headers: _headers(),
        body: jsonEncode({
          'store_id': storeId,
          if (deliveryLatitude != null) 'delivery_latitude': deliveryLatitude,
          if (deliveryLongitude != null) 'delivery_longitude': deliveryLongitude,
          'payment_method': paymentMethod,
          'items': items,
        }),
      ).timeout(const Duration(seconds: 20));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }
  Future<ApiResponse<Map<String, dynamic>>> cancelOrder(String orderId, String reason) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl${Endpoints.cancelOrder(orderId)}'),
        headers: _headers(),
        body: jsonEncode({'reason': reason}),
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Addresses APIs ---
  Future<ApiResponse<List<GBAddress>>> getSavedAddresses() async {
    try {
      final response = await _getWithRetry(
        Uri.parse('$baseUrl${Endpoints.addresses}'),
        timeout: const Duration(seconds: 20),
      );

      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List)
            .map((item) => GBAddress.fromJson(item as Map<String, dynamic>))
            .toList();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<GBAddress>> createAddress(GBAddress address) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl${Endpoints.addresses}'),
        headers: _headers(),
        body: jsonEncode(address.toJson()),
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode == 201 || response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: GBAddress.fromJson(data), statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<GBAddress>> updateAddress(GBAddress address) async {
    try {
      final response = await http.put(
        Uri.parse('$baseUrl${Endpoints.addressDetails(address.id)}'),
        headers: _headers(),
        body: jsonEncode(address.toJson()),
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: GBAddress.fromJson(data), statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<List<Map<String, dynamic>>>> getPilotLocalities() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.pilotLocalities}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final list = (data['localities'] as List? ?? []).cast<Map<String, dynamic>>();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<List<Map<String, dynamic>>>> searchAddressPlaces(
    String query, {
    double? lat,
    double? lng,
  }) async {
    try {
      final params = <String, String>{'q': query};
      if (lat != null && lng != null) {
        params['lat'] = lat.toString();
        params['lng'] = lng.toString();
      }
      final uri = Uri.parse('$baseUrl${Endpoints.searchPlaces}').replace(queryParameters: params);
      final response = await http.get(uri, headers: _headers()).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final list = (data['results'] as List? ?? []).cast<Map<String, dynamic>>();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> reverseGeocodeCoordinates(
    double lat,
    double lng,
  ) async {
    try {
      final uri = Uri.parse('$baseUrl${Endpoints.reverseGeocode}').replace(
        queryParameters: {'lat': lat.toString(), 'lng': lng.toString()},
      );
      final response = await http.get(uri, headers: _headers()).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> lookupPostalPincode(String pinCode) async {
    try {
      final cleanPin = pinCode.replaceAll(RegExp(r'[^0-9]'), '');
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.postalPincode(cleanPin)}'), headers: _headers())
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<bool>> deleteAddress(String addressId) async {
    try {
      final response = await http
          .delete(Uri.parse('$baseUrl${Endpoints.addressDetails(addressId)}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 204 || response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: true, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<GBAddress>> setDefaultAddress(String addressId) async {
    try {
      final response = await http
          .patch(Uri.parse('$baseUrl${Endpoints.defaultAddress(addressId)}'), headers: _headers())
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: GBAddress.fromJson(data), statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- AI Voice Assistant Query ---
  Future<ApiResponse<Map<String, dynamic>>> queryAI({
    required String query,
    String? storeId,
    String language = 'hi',
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl${Endpoints.aiQuery}'),
        headers: _headers(),
        body: jsonEncode({
          'query': query,
          'store_id': storeId,
          'language': language,
        }),
      ).timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Support Desk & AI Chat ---
  Future<ApiResponse<Map<String, dynamic>>> createSupportTicket({
    String? orderId,
    String category = "GENERAL_HELP",
    required String subject,
    required String message,
    String? affectedProductId,
    String? attachmentUrl,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl${Endpoints.supportTickets}'),
        headers: _headers(),
        body: jsonEncode({
          'order_id': orderId,
          'category': category,
          'subject': subject,
          'message': message,
          'affected_product_id': affectedProductId,
          'attachment_url': attachmentUrl,
        }),
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode == 201 || response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<List<Map<String, dynamic>>>> getCustomerTickets() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.supportTickets}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List).cast<Map<String, dynamic>>();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getTicketDetails(String ticketId) async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.supportTickets}/$ticketId'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> replyToTicket(
    String ticketId,
    String message, {
    String? attachmentUrl,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl${Endpoints.supportTickets}/$ticketId/reply'),
        headers: _headers(),
        body: jsonEncode({
          'message': message,
          'attachment_url': attachmentUrl,
        }),
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> updateCustomerTicketStatus(
    String ticketId,
    String status, {
    String? resolutionNotes,
  }) async {
    try {
      final response = await http.patch(
        Uri.parse('$baseUrl${Endpoints.supportTickets}/$ticketId/status'),
        headers: _headers(),
        body: jsonEncode({
          'status': status,
          'resolution_notes': resolutionNotes,
        }),
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<List<Map<String, dynamic>>>> getRefundStatus() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl/support/refund-status'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List).cast<Map<String, dynamic>>();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> querySupportAI({
    required String query,
    String language = 'hi',
    String? orderId,
    double? latitude,
    double? longitude,
    List<Map<String, dynamic>>? history,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl${Endpoints.supportAiChat}'),
        headers: _headers(),
        body: jsonEncode({
          'query': query,
          'language': language,
          'preferred_language': language,
          'order_id': orderId,
          if (latitude != null) 'latitude': latitude,
          if (longitude != null) 'longitude': longitude,
          if (history != null) 'history': history,
        }),
      ).timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Vendor APIs ---
  Future<ApiResponse<GBStore>> getMyStore() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.myStore}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: GBStore.fromJson(data), statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> updateStoreStatus(bool isOnline) async {
    try {
      final response = await http
          .patch(
            Uri.parse('$baseUrl${Endpoints.storeStatus}'),
            headers: _headers(),
            body: jsonEncode({'is_online': isOnline}),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<GBStore>> onboardStore(Map<String, dynamic> storeData) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.storeOnboard}'),
            headers: _headers(),
            body: jsonEncode(storeData),
          )
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: GBStore.fromJson(data), statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<List<GBOrder>>> getVendorOrders() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.vendorOrders}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List)
            .map((item) => GBOrder.fromJson(item as Map<String, dynamic>))
            .toList();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getVendorFinances() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.vendorFinances}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> vendorOrderAction(String orderId, String action) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.vendorOrderAction(orderId)}'),
            headers: _headers(),
            body: jsonEncode({'action': action}),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<GBProduct>> addVendorProduct(Map<String, dynamic> productData) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.vendorProducts}'),
            headers: _headers(),
            body: jsonEncode(productData),
          )
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: GBProduct.fromJson(data), statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> updateProductStock(
    String productId, {
    bool? inStock,
    int? stockQuantity,
    double? price,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (inStock != null) body['in_stock'] = inStock;
      if (stockQuantity != null) body['stock_quantity'] = stockQuantity;
      if (price != null) body['price'] = price;

      final response = await http
          .patch(
            Uri.parse('$baseUrl${Endpoints.productStock(productId)}'),
            headers: _headers(),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Runner APIs ---
  Future<ApiResponse<Map<String, dynamic>>> onboardRunner(Map<String, dynamic> runnerData) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.runnerOnboard}'),
            headers: _headers(),
            body: jsonEncode(runnerData),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 || response.statusCode == 201) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getRunnerMe() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.runnerMe}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> updateRunnerStatus(bool isOnline) async {
    try {
      final response = await http
          .patch(
            Uri.parse('$baseUrl${Endpoints.runnerStatus}'),
            headers: _headers(),
            body: jsonEncode({'is_online': isOnline}),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<List<GBOrder>>> getRunnerJobs() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.runnerJobs}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List)
            .map((item) => GBOrder.fromJson(item as Map<String, dynamic>))
            .toList();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getRunnerFinances() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.runnerFinances}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> runnerJobAction(
    String orderId,
    String action, {
    String? deliveryOtp,
    bool? cashCollected,
  }) async {
    try {
      final body = <String, dynamic>{'action': action};
      if (deliveryOtp != null) body['delivery_otp'] = deliveryOtp;
      if (cashCollected != null) body['cash_collected'] = cashCollected;

      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.runnerJobAction(orderId)}'),
            headers: _headers(),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }


  // --- Razorpay Payment Gateway ---
  Future<ApiResponse<Map<String, dynamic>>> createRazorpayOrder(String orderId) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.razorpayOrder}'),
            headers: _headers(),
            body: jsonEncode({'order_id': orderId}),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> verifyRazorpayPayment({
    required String orderId,
    required String razorpayOrderId,
    required String razorpayPaymentId,
    required String razorpaySignature,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.razorpayVerify}'),
            headers: _headers(),
            body: jsonEncode({
              'order_id': orderId,
              'razorpay_order_id': razorpayOrderId,
              'razorpay_payment_id': razorpayPaymentId,
              'razorpay_signature': razorpaySignature,
            }),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Payment Gateway Status ---
  Future<ApiResponse<Map<String, dynamic>>> getPaymentStatus() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.paymentStatus}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getUpiStatus(String orderId) async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.upiStatus(orderId)}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> markRazorpayFailed({
    required String orderId,
    String? reason,
    bool pendingVerification = false,
    bool abandon = false,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.razorpayMarkFailed}'),
            headers: _headers(),
            body: jsonEncode({
              'order_id': orderId,
              if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
              'pending_verification': pendingVerification,
              'abandon': abandon,
            }),
          )
          .timeout(const Duration(seconds: 20));
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getPendingVerifications() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.pendingVerifications}'), headers: _headers())
          .timeout(const Duration(seconds: 20));
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Switch Online Order to Cash on Delivery (COD) ---
  Future<ApiResponse<Map<String, dynamic>>> switchToCod(String orderId) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.switchToCod(orderId)}'),
            headers: _headers(),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: 200);
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Confirmed Merchant UPI Configuration ---
  Future<ApiResponse<Map<String, dynamic>>> getMerchantConfig() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.merchantConfig}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Native UPI Verification (Pending Settlement Verification) ---
  Future<ApiResponse<Map<String, dynamic>>> verifyUpiPayment({
    required String orderId,
    String? utrNumber,
    String? upiApp,
    double? amount,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.verifyUpi}'),
            headers: _headers(),
            body: jsonEncode({
              'order_id': orderId,
              if (utrNumber != null) 'utr_number': utrNumber,
              'upi_app': upiApp ?? 'upi',
              if (amount != null) 'amount': amount,
            }),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: 200);
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Order-Scoped Chat & Live Location Messages ---
  Future<ApiResponse<List<GBOrderMessage>>> getOrderMessages(String orderId) async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.orderMessages(orderId)}'), headers: _headers())
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List)
            .map((item) => GBOrderMessage.fromJson(item as Map<String, dynamic>))
            .toList();
        return ApiResponse(isSuccess: true, data: list, statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<GBOrderMessage>> sendOrderMessage(
    String orderId, {
    required String messageType,
    String? content,
    double? latitude,
    double? longitude,
    String? locationTitle,
  }) async {
    try {
      final body = <String, dynamic>{
        'message_type': messageType,
        'content': content,
        'latitude': latitude,
        'longitude': longitude,
        'location_title': locationTitle,
      };

      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.orderMessages(orderId)}'),
            headers: _headers(),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 || response.statusCode == 201) {
        return ApiResponse(isSuccess: true, data: GBOrderMessage.fromJson(data), statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }


  Future<ApiResponse<List<GBNotification>>> getNotifications() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl${Endpoints.notifications}'),
            headers: _headers(),
          )
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final list = jsonDecode(response.body) as List<dynamic>;
        final notifs = list.map((item) => GBNotification.fromJson(item as Map<String, dynamic>)).toList();
        return ApiResponse(isSuccess: true, data: notifs, statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<bool>> markAllNotificationsRead() async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.notificationsMarkAllRead}'),
            headers: _headers(),
          )
          .timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: true, statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> createRefund({
    required String orderId,
    double? amount,
    String? reason,
    String? refundType,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/payments/refund'),
        headers: _headers(),
        body: jsonEncode({
          'order_id': orderId,
          if (amount != null) 'amount': amount,
          if (reason != null) 'reason': reason,
          if (refundType != null) 'refund_type': refundType,
        }),
      ).timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 || response.statusCode == 201) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> requestReplacement({
    required String orderId,
    required String reason,
    required String itemsJson,
    String? ticketId,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/orders/$orderId/replacement'),
        headers: _headers(),
        body: jsonEncode({
          'reason': reason,
          'items_json': itemsJson,
          if (ticketId != null) 'ticket_id': ticketId,
        }),
      ).timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 || response.statusCode == 201) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<List<GBProduct>>> getVendorProducts([String? storeId]) async {
    if (storeId == null || storeId.trim().isEmpty) {
      try {
        final response = await http
            .get(Uri.parse('$baseUrl${Endpoints.vendorProducts}'), headers: _headers())
            .timeout(const Duration(seconds: 25));

        if (response.statusCode == 200) {
          final list = (jsonDecode(response.body) as List)
              .map((item) => GBProduct.fromJson(item as Map<String, dynamic>))
              .toList();
          return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
        }
        return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
      } catch (e) {
        return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
      }
    }
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.vendorProducts}'), headers: _headers())
          .timeout(const Duration(seconds: 25));
      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List)
            .map((item) => GBProduct.fromJson(item as Map<String, dynamic>))
            .toList();
        return ApiResponse(isSuccess: true, data: list, statusCode: response.statusCode);
      }
    } catch (_) {}
    return getStoreProducts(storeId);
  }

  Future<ApiResponse<Map<String, dynamic>>> updateOrderStatus(String orderId, String status) async {
    return vendorOrderAction(orderId, status);
  }

  Future<ApiResponse<Map<String, dynamic>>> toggleProductStock(String productId, bool inStock) async {
    return updateProductStock(productId, inStock: inStock);
  }

  Future<ApiResponse<Map<String, dynamic>>> updateProductInventory(String productId, double price, int stock) async {
    return updateProductStock(productId, price: price, stockQuantity: stock);
  }

  Future<ApiResponse<GBProduct>> createVendorProduct(Map<String, dynamic> productData) async {
    return addVendorProduct(productData);
  }

  Future<ApiResponse<Map<String, dynamic>>> verifyPennyDrop({
    required String accountHolderName,
    String? accountNumber,
    String? ifscCode,
    String? upiId,
  }) async {
    try {
      final response = await http.post(
        Uri.parse("$baseUrl/payments/verify-penny-drop"),
        headers: _headers(),
        body: jsonEncode({
          'account_holder_name': accountHolderName,
          if (accountNumber != null) 'account_number': accountNumber,
          if (ifscCode != null) 'ifsc_code': ifscCode,
          if (upiId != null) 'upi_id': upiId,
        }),
      ).timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 || response.statusCode == 201) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> updateStoreBank({
    required String accountHolderName,
    required String accountNumber,
    required String ifscCode,
    required String otp,
  }) async {
    try {
      final response = await http.post(
        Uri.parse("$baseUrl/stores/update-bank"),
        headers: _headers(),
        body: jsonEncode({
          'account_holder_name': accountHolderName,
          'account_number': accountNumber,
          'ifsc_code': ifscCode,
          'otp': otp,
        }),
      ).timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> updateRunnerBank({
    required String accountHolderName,
    required String accountNumber,
    required String ifscCode,
    required String otp,
  }) async {
    try {
      final response = await http.post(
        Uri.parse("$baseUrl/runner/update-bank"),
        headers: _headers(),
        body: jsonEncode({
          'account_holder_name': accountHolderName,
          'account_number': accountNumber,
          'ifsc_code': ifscCode,
          'otp': otp,
        }),
      ).timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> updateRunnerVehicle({
    required String vehicleType,
    String? vehicleNumber,
  }) async {
    try {
      final response = await http.post(
        Uri.parse("$baseUrl/runner/update-vehicle"),
        headers: _headers(),
        body: jsonEncode({
          'vehicle_type': vehicleType,
          if (vehicleNumber != null) 'vehicle_number': vehicleNumber,
        }),
      ).timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> updateRunnerLocation({
    required double latitude,
    required double longitude,
  }) async {
    try {
      final response = await http.put(
        Uri.parse('$baseUrl${Endpoints.runnerLocation}'),
        headers: _headers(),
        body: jsonEncode({
          'latitude': latitude,
          'longitude': longitude,
        }),
      ).timeout(const Duration(seconds: 5));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> vendorHandoffOrder(String orderId, String handoverCode) async {
    try {
      final response = await http.post(
        Uri.parse("$baseUrl/orders/vendor/orders/$orderId/action"),
        headers: _headers(),
        body: jsonEncode({
          'action': 'HANDOFF',
          'handover_code': handoverCode,
        }),
      ).timeout(const Duration(seconds: 25));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: data, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Address Serviceability (Strictly Approved Online Store -> Customer Address) ---
  Future<ApiResponse<Map<String, dynamic>>> checkAddressServiceability({
    required double latitude,
    required double longitude,
    String? storeId,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.checkServiceability}'),
            headers: _headers(),
            body: jsonEncode({
              'latitude': latitude,
              'longitude': longitude,
              if (storeId != null) 'store_id': storeId,
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Smart Shopping Assistant (Gemini / Grounded Backend) ---
  Future<ApiResponse<Map<String, dynamic>>> querySmartAssistant({
    required String query,
    String? storeId,
    String preferredLanguage = 'hi',
    double? latitude,
    double? longitude,
    List<Map<String, dynamic>>? history,
    List<Map<String, dynamic>>? cartItems,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.aiQuery}'),
            headers: _headers(),
            body: jsonEncode({
              'query': query,
              'language_code': preferredLanguage,
              'preferred_language': preferredLanguage,
              if (storeId != null) 'store_id': storeId,
              if (latitude != null) 'latitude': latitude,
              if (longitude != null) 'longitude': longitude,
              if (history != null) 'history': history,
              if (cartItems != null) 'cart_items': cartItems,
            }),
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Monthly Ration List APIs ---
  Future<ApiResponse<List<Map<String, dynamic>>>> getRationLists() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.rationLists}'), headers: _headers())
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        final list = (jsonDecode(response.body) as List).cast<Map<String, dynamic>>();
        return ApiResponse(isSuccess: true, data: list, statusCode: 200);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> createRationList({
    required String name,
    List<Map<String, dynamic>>? items,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.rationLists}'),
            headers: _headers(),
            body: jsonEncode({
              'name': name,
              if (items != null) 'items': items,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200 || response.statusCode == 201) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: response.statusCode,
        );
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> updateRationList(
    String listId, {
    String? name,
    List<Map<String, dynamic>>? items,
  }) async {
    try {
      final response = await http
          .put(
            Uri.parse('$baseUrl${Endpoints.rationListDetails(listId)}'),
            headers: _headers(),
            body: jsonEncode({
              if (name != null) 'name': name,
              if (items != null) 'items': items,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<bool>> deleteRationList(String listId) async {
    try {
      final response = await http
          .delete(Uri.parse('$baseUrl${Endpoints.rationListDetails(listId)}'), headers: _headers())
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 204 || response.statusCode == 200) {
        return ApiResponse(isSuccess: true, data: true, statusCode: response.statusCode);
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> validateRationListCart(
    String listId, {
    String? storeId,
    double? latitude,
    double? longitude,
  }) async {
    try {
      final qp = <String, String>{};
      if (storeId != null && storeId.isNotEmpty) qp['store_id'] = storeId;
      if (latitude != null) qp['latitude'] = latitude.toString();
      if (longitude != null) qp['longitude'] = longitude.toString();
      final uri = Uri.parse('$baseUrl${Endpoints.rationValidateCart(listId)}')
          .replace(queryParameters: qp.isEmpty ? null : qp);
      final response = await http.post(uri, headers: _headers()).timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Customer Payment Preferences ---
  Future<ApiResponse<Map<String, dynamic>>> getCustomerPaymentPreferences() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.customerPaymentPreferences}'), headers: _headers())
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> updateCustomerPaymentPreferences({
    String? preferredPaymentMethod,
    String? savedUpiId,
    List<Map<String, dynamic>>? savedUpiIds,
  }) async {
    try {
      final payload = <String, dynamic>{};
      if (preferredPaymentMethod != null) {
        payload['preferred_payment_method'] = preferredPaymentMethod;
      }
      if (savedUpiId != null) {
        payload['saved_upi_id'] = savedUpiId;
      }
      if (savedUpiIds != null) {
        payload['saved_upi_ids'] = savedUpiIds;
      }
      final response = await http
          .put(
            Uri.parse('$baseUrl${Endpoints.customerPaymentPreferences}'),
            headers: _headers(),
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> validateCustomerUpiVpa(String vpa) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.customerUpiValidate}'),
            headers: _headers(),
            body: jsonEncode({'vpa': vpa.trim().toLowerCase()}),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getSavedBanks() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.customerSavedBanks}'), headers: _headers())
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> addSavedBank({
    required String accountHolderName,
    required String accountNumber,
    required String ifscCode,
    String? bankName,
    String accountType = 'SAVINGS',
    bool isDefault = false,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.customerSavedBanks}'),
            headers: _headers(),
            body: jsonEncode({
              'account_holder_name': accountHolderName,
              'account_number': accountNumber,
              'ifsc_code': ifscCode,
              if (bankName != null && bankName.trim().isNotEmpty) 'bank_name': bankName.trim(),
              'account_type': accountType,
              'is_default': isDefault,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> deleteSavedBank(String bankId) async {
    try {
      final response = await http
          .delete(Uri.parse('$baseUrl${Endpoints.deleteSavedBank(bankId)}'), headers: _headers())
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> lookupIfscDetails(String ifscCode) async {
    final clean = ifscCode.trim().toUpperCase();
    try {
      final response = await http
          .get(Uri.parse('$baseUrl${Endpoints.lookupIfsc(clean)}'), headers: _headers())
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      if (response.statusCode == 404) {
        // Fallback directly to Razorpay IFSC public directory if backend route is not yet deployed
        try {
          final rzpIfsc = await http
              .get(Uri.parse('https://ifsc.razorpay.com/$clean'))
              .timeout(const Duration(seconds: 8));
          if (rzpIfsc.statusCode == 200) {
            final meta = jsonDecode(rzpIfsc.body) as Map<String, dynamic>;
            return ApiResponse(
              isSuccess: true,
              data: {
                'valid': true,
                'ifsc': clean,
                'bank': meta['BANK'] ?? '',
                'branch': meta['BRANCH'] ?? '',
                'city': meta['CITY'] ?? '',
                'state': meta['STATE'] ?? '',
              },
              statusCode: 200,
            );
          }
          if (rzpIfsc.statusCode == 404) {
            return ApiResponse(isSuccess: false, errorMessage: 'IFSC not found in bank directory.', statusCode: 404);
          }
        } catch (_) {}
      }
      return ApiResponse(isSuccess: false, errorMessage: _extractErrorMessage(response), statusCode: response.statusCode);
    } catch (e) {
      return ApiResponse(isSuccess: false, errorMessage: _cleanErrorMessage(e), statusCode: 500);
    }
  }

  // --- Privacy Center APIs ---
  Future<ApiResponse<Map<String, dynamic>>> requestMyDataExport() async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.privacyDataExport}'),
            headers: _headers(),
          )
          .timeout(const Duration(seconds: 25));
      if (response.statusCode == 200 || response.statusCode == 201) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: response.statusCode,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getPrivacyConsents() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl${Endpoints.privacyConsents}'),
            headers: _headers(),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> updatePrivacyConsents({
    bool? promotionalUpdates,
    bool? personalizedSuggestions,
    bool? analyticsDiagnostics,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (promotionalUpdates != null) body['promotional_updates'] = promotionalUpdates;
      if (personalizedSuggestions != null) body['personalized_suggestions'] = personalizedSuggestions;
      if (analyticsDiagnostics != null) body['analytics_diagnostics'] = analyticsDiagnostics;
      final response = await http
          .put(
            Uri.parse('$baseUrl${Endpoints.privacyConsents}'),
            headers: _headers(),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getPrivacyGrievances() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl${Endpoints.privacyGrievances}'),
            headers: _headers(),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> submitPrivacyGrievance({
    required String category,
    required String subject,
    required String description,
    String? contactEmail,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.privacyGrievances}'),
            headers: _headers(),
            body: jsonEncode({
              'category': category,
              'subject': subject,
              'description': description,
              if (contactEmail != null && contactEmail.trim().isNotEmpty)
                'contact_email': contactEmail.trim(),
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (response.statusCode == 200 || response.statusCode == 201) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: response.statusCode,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> deactivateAccount({String? reason}) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.privacyDeactivate}'),
            headers: _headers(),
            body: jsonEncode({
              'reason': reason ?? 'Customer requested temporary deactivation',
              'confirm': true,
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  /// Verifies a UIDAI Aadhaar Secure QR string, Aadhaar image, e-Aadhaar PDF, or Offline e-KYC XML ZIP.
  Future<ApiResponse<Map<String, dynamic>>> verifyAadhaarQr({
    String? qrData,
    String? fileBase64,
    String? fileName,
    String? pdfPassword,
    String? shareCode,
    String role = 'vendor',
    bool consentAccepted = true,
  }) async {
    try {
      final response = await _httpClient
          .post(
            Uri.parse('$baseUrl${Endpoints.aadhaarVerifyQr}'),
            headers: _headers(),
            body: jsonEncode({
              if (qrData != null && qrData.isNotEmpty) 'qr_data': qrData,
              if (fileBase64 != null && fileBase64.isNotEmpty) 'file_base64': fileBase64,
              if (fileName != null && fileName.isNotEmpty) 'file_name': fileName,
              if (pdfPassword != null && pdfPassword.isNotEmpty) 'pdf_password': pdfPassword,
              if (shareCode != null && shareCode.isNotEmpty) 'share_code': shareCode,
              'role': role,
              'consent_accepted': consentAccepted,
            }),
          )
          .timeout(const Duration(seconds: 50));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  /// Submits manual Aadhaar Front/Back/Selfie documents with 18+ DOB for Super Admin review.
  /// Never marks the partner as UIDAI cryptographically verified.
  Future<ApiResponse<Map<String, dynamic>>> submitManualAadhaarKyc({
    required String fullName,
    required String dob,
    String? last4Digits,
    required String aadhaarFrontBase64,
    String? aadhaarFrontFileName,
    required String aadhaarBackBase64,
    String? aadhaarBackFileName,
    String? selfieBase64,
    String? selfieFileName,
    String role = 'vendor',
    bool consentAccepted = true,
  }) async {
    try {
      final response = await _httpClient
          .post(
            Uri.parse('$baseUrl${Endpoints.aadhaarManualSubmit}'),
            headers: _headers(),
            body: jsonEncode({
              'full_name': fullName.trim(),
              'dob': dob.trim(),
              if (last4Digits != null && last4Digits.trim().isNotEmpty)
                'last_4_digits': last4Digits.trim(),
              'aadhaar_front_base64': aadhaarFrontBase64,
              if (aadhaarFrontFileName != null && aadhaarFrontFileName.trim().isNotEmpty)
                'aadhaar_front_file_name': aadhaarFrontFileName.trim(),
              'aadhaar_back_base64': aadhaarBackBase64,
              if (aadhaarBackFileName != null && aadhaarBackFileName.trim().isNotEmpty)
                'aadhaar_back_file_name': aadhaarBackFileName.trim(),
              if (selfieBase64 != null && selfieBase64.trim().isNotEmpty)
                'selfie_base64': selfieBase64,
              if (selfieFileName != null && selfieFileName.trim().isNotEmpty)
                'selfie_file_name': selfieFileName.trim(),
              'role': role,
              'consent_accepted': consentAccepted,
            }),
          )
          .timeout(const Duration(seconds: 60));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  /// Fetches saved KYC status for the current authenticated partner.
  Future<ApiResponse<Map<String, dynamic>>> getKycStatus(String userId) async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl${Endpoints.kycStatus(userId)}'),
            headers: _headers(),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  /// Updates only the Vendor store's registered geographic location and village hierarchy.
  Future<ApiResponse<Map<String, dynamic>>> updateStoreLocation({
    required double latitude,
    required double longitude,
    required String village,
    String? panchayat,
    String? landmark,
    String? block,
    String? district,
    String? state,
    String? pinCode,
  }) async {
    try {
      final response = await http
          .put(
            Uri.parse('$baseUrl${Endpoints.storeLocation}'),
            headers: _headers(),
            body: jsonEncode({
              'latitude': latitude,
              'longitude': longitude,
              'village': village,
              if (panchayat != null && panchayat.isNotEmpty) 'panchayat': panchayat,
              if (landmark != null && landmark.isNotEmpty) 'landmark': landmark,
              if (block != null && block.isNotEmpty) 'block': block,
              if (district != null && district.isNotEmpty) 'district': district,
              if (state != null && state.isNotEmpty) 'state': state,
              if (pinCode != null && pinCode.isNotEmpty) 'pin_code': pinCode,
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  /// Updates the Runner's preferred 8 km delivery service-area centre independently of live GPS.
  Future<ApiResponse<Map<String, dynamic>>> updateRunnerServiceArea({
    required double latitude,
    required double longitude,
    String? village,
    String? panchayat,
    String? block,
    String? district,
    String? state,
    String? pinCode,
  }) async {
    try {
      final response = await http
          .put(
            Uri.parse('$baseUrl${Endpoints.runnerServiceArea}'),
            headers: _headers(),
            body: jsonEncode({
              'latitude': latitude,
              'longitude': longitude,
              if (village != null && village.isNotEmpty) 'village': village,
              if (panchayat != null && panchayat.isNotEmpty) 'panchayat': panchayat,
              if (block != null && block.isNotEmpty) 'block': block,
              if (district != null && district.isNotEmpty) 'district': district,
              if (state != null && state.isNotEmpty) 'state': state,
              if (pinCode != null && pinCode.isNotEmpty) 'pin_code': pinCode,
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  /// Checks whether target coordinates fall within the Runner's registered 8 km delivery area.
  Future<ApiResponse<Map<String, dynamic>>> checkRunnerServiceArea({
    required double targetLat,
    required double targetLng,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl${Endpoints.runnerServiceAreaCheck}').replace(
        queryParameters: {
          'target_lat': targetLat.toString(),
          'target_lng': targetLng.toString(),
        },
      );
      final response = await http
          .get(uri, headers: _headers())
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }

  /// Configures or updates partner payout method (Bank Account or UPI ID) honestly without fake verification.
  Future<ApiResponse<Map<String, dynamic>>> setupPartnerPayout({
    required String role,
    required String payoutMethod,
    required String accountHolderName,
    String? shopName,
    String? accountNumber,
    String? confirmAccountNumber,
    String? ifscCode,
    String? upiId,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl${Endpoints.payoutSetup}'),
            headers: _headers(),
            body: jsonEncode({
              'role': role,
              'payout_method': payoutMethod,
              'account_holder_name': accountHolderName,
              if (shopName != null && shopName.isNotEmpty) 'shop_name': shopName,
              if (accountNumber != null && accountNumber.isNotEmpty) 'account_number': accountNumber,
              if (confirmAccountNumber != null && confirmAccountNumber.isNotEmpty)
                'confirm_account_number': confirmAccountNumber,
              if (ifscCode != null && ifscCode.isNotEmpty) 'ifsc_code': ifscCode,
              if (upiId != null && upiId.isNotEmpty) 'upi_id': upiId,
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (response.statusCode == 200) {
        return ApiResponse(
          isSuccess: true,
          data: jsonDecode(response.body) as Map<String, dynamic>,
          statusCode: 200,
        );
      }
      return ApiResponse(
        isSuccess: false,
        errorMessage: _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: _cleanErrorMessage(e),
        statusCode: 500,
      );
    }
  }
}
