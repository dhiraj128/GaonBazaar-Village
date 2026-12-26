class Endpoints {
  // Live Cloud Render Backend URL (Default for Release builds and Web Previews)
  static const String stagingBaseUrl = 'https://gaonbazaar-village.onrender.com/api/v1';

  // Configured at build time via --dart-define=API_BASE_URL=https://...
  // Defaults to the Render HTTPS URL for real internet access on mobile data / Wi-Fi / Web
  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: stagingBaseUrl,
  );

  static const String localBaseUrl = 'http://127.0.0.1:8000/api/v1';
  static const String emulatorBaseUrl = 'http://10.0.2.2:8000/api/v1';

  static const List<String> candidateBaseUrls = [
    baseUrl,
    'https://gaonbazaar-village.onrender.com/api/v1',
    'http://127.0.0.1:8000/api/v1',
    'http://localhost:8000/api/v1',
    'http://10.0.2.2:8000/api/v1',
  ];

  // Auth
  static const String sendOtp = '/auth/otp/send';
  static const String verifyOtp = '/auth/otp/verify';
  static const String refreshToken = '/auth/refresh';
  static const String logout = '/auth/logout';
  static const String currentUser = '/auth/me';
  static const String updateProfile = '/auth/me';
  static const String uploadAvatar = '/auth/avatar';

  // KYC
  static const String aadhaarVerifyQr = '/kyc/aadhaar/verify-qr';
  static const String aadhaarManualSubmit = '/kyc/aadhaar/manual-submit';
  static String kycStatus(String userId) => '/kyc/status/$userId';

  // Stores & Products
  static const String nearbyStores = '/stores/nearby';
  static String storeDetails(String id) => '/stores/$id';
  static String storeProducts(String id) => '/stores/$id/products';
  static const String storeMyProfile = '/stores/me/profile';
  static const String globalCatalog = '/catalog/global';
  static String catalogBarcode(String code) => '/catalog/barcode/${Uri.encodeComponent(code)}';
  static const String catalogTranslate = '/catalog/translate';
  static const String categories = '/categories';
  static const String vendorProductUploadImage = '/vendor/products/upload-image';
  static String vendorProduct(String id) => '/vendor/products/$id';

  // Addresses
  static const String addresses = '/addresses';
  static String addressDetails(String id) => '/addresses/$id';
  static String defaultAddress(String id) => '/addresses/$id/default';
  static const String checkServiceability = '/addresses/serviceability/check';
  static const String deliveryConfig = '/addresses/delivery-config';
  static const String appConfig = '/app-config';
  static const String pilotLocalities = '/addresses/pilot-localities';
  static const String searchPlaces = '/addresses/search';
  static const String reverseGeocode = '/addresses/reverse-geocode';
  static String postalPincode(String pin) => '/addresses/postal-pincode/$pin';

  // Cart & Orders
  static const String syncCart = '/cart/sync';
  static const String createOrder = '/orders';
  static const String customerOrders = '/orders';
  static String orderDetails(String id) => '/orders/$id';
  static String orderTracking(String id) => '/orders/$id/tracking';
  static String cancelOrder(String id) => '/orders/$id/cancel';
  static String orderMessages(String id) => '/orders/$id/messages';
  static const String runnerLocation = '/runner/location';

  // Support & Tickets
  static const String supportTickets = '/support/tickets';
  static const String supportUploadEvidence = '/support/upload-evidence';
  static const String supportRefundStatus = '/support/refund-status';
  static const String supportAiChat = '/support/ai-chat';

  // AI Assistant
  static const String aiConversation = '/ai/conversation';
  static const String aiConversationStream = '/ai/conversation/stream';
  static const String aiVoiceTurnStream = '/ai/voice-turn/stream';
  static const String aiUsage = '/ai/usage';
  static const String aiVoicePreference = '/ai/voice-preference';
  static const String aiVoicePreview = '/ai/voice-preview';
  static const String aiSpeak = '/ai/speak';
  static const String aiTranscribe = '/ai/transcribe';
  static const String aiLiveTicket = '/ai/live/ticket';
  static const String aiLiveWs = '/ai/live/ws';

  // Vendor actions
  static const String myStore = '/stores/me';
  static const String storeStatus = '/stores/status';
  static const String storeLocation = '/stores/location';
  static const String storeOnboard = '/stores/onboard';
  static const String vendorOrders = '/vendor/orders';
  static const String vendorFinances = '/vendor/finances';
  static String vendorOrderAction(String id) => '/vendor/orders/$id/action';
  static const String vendorProducts = '/vendor/products';
  static String productStock(String id) => '/stores/products/$id/stock';

  // Runner actions
  static const String runnerMe = '/runner/me';
  static const String runnerStatus = '/runner/status';
  static const String runnerServiceArea = '/runner/service-area';
  static const String runnerServiceAreaCheck = '/runner/service-area/check';
  static const String runnerOnboard = '/runner/onboard';
  static const String runnerJobs = '/runner/jobs';
  static const String runnerFinances = '/runner/finances';
  static String runnerJobAction(String id) => '/runner/jobs/$id/action';
  static const String payoutSetup = '/payments/payout-setup';

  // AI Assistant & Monthly Ration
  static const String aiQuery = '/ai/query';
  static const String rationLists = '/ration-lists';
  static String rationListDetails(String id) => '/ration-lists/$id';
  static String rationValidateCart(String id) => '/ration-lists/$id/validate-cart';

  // Payments & Settlements
  static const String paymentStatus = '/payments/status';
  static const String paymentCapabilities = '/payments/capabilities';
  static const String merchantConfig = '/payments/merchant-config';
  static const String customerPaymentPreferences = '/payments/customer-preferences';
  static const String customerUpiValidate = '/payments/customer-upi/validate';
  static const String customerSavedBanks = '/payments/saved-banks';
  static String deleteSavedBank(String bankId) => '/payments/saved-banks/$bankId';
  static String lookupIfsc(String ifscCode) => '/payments/ifsc/$ifscCode';
  static const String savedCards = '/payments/saved-cards';
  static String deleteSavedCard(String tokenId) => '/payments/saved-cards/$tokenId';
  static const String cardEnrollmentStart = '/payments/card-enrollment/create';
  static const String cardEnrollmentVerify = '/payments/card-enrollment/verify';
  static const String razorpayOrder = '/payments/razorpay/order';
  static const String razorpayVerify = '/payments/razorpay/verify';
  static const String razorpayMarkFailed = '/payments/razorpay/mark-failed';
  static const String reviewerDemoSimulate = '/payments/reviewer-demo/simulate';
  static const String pendingVerifications = '/payments/pending-verifications';
  static const String verifyUpi = '/payments/verify-upi';
  static String upiStatus(String id) => '/payments/upi-status/$id';
  static String switchToCod(String id) => '/orders/$id/switch-to-cod';
  static const String recordManualPayout = '/admin/settlements/record-payout';
  static const String payoutHistory = '/admin/settlements/payout-history';
  static const String codDeposit = '/admin/settlements/cod-deposit';

  // Returns, Exchanges & Category Refunds
  static String orderReturns(String orderId) => '/orders/$orderId/returns';
  static const String myReturns = '/returns/my';
  static const String vendorReturns = '/vendor/returns';
  static String vendorReturnReview(String returnId) => '/vendor/returns/$returnId/review';
  static const String runnerReturns = '/runner/returns';
  static String runnerReturnAction(String returnId) => '/runner/returns/$returnId/action';

  // Notifications
  static const String notifications = '/notifications';
  static const String notificationsMarkAllRead = '/notifications/mark-all-read';
  static String notificationMarkRead(String id) => '/notifications/$id/read';

  // Refunds
  static String orderRefunds(String orderId) => '/payments/refunds/$orderId';

  // Privacy Center (DPDP Act & Consumer Grievance Redressal)
  static const String privacyDataExport = '/privacy/data-export';
  static const String privacyConsents = '/privacy/consents';
  static const String privacyGrievances = '/privacy/grievances';
  static const String privacyDeactivate = '/privacy/deactivate';
}
