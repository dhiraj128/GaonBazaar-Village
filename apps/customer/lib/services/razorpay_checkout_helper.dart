import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:razorpay_flutter_customui/razorpay_flutter_customui.dart' as rzp_custom;
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:shared_models/shared_models.dart';
import '../widgets/payment_logos.dart';

class DetectedUpiApp {
  final String packageName;
  final String appName;
  final String? optionKey;
  final Uint8List? iconBytes;

  const DetectedUpiApp({
    required this.packageName,
    required this.appName,
    this.optionKey,
    this.iconBytes,
  });
}

/// Renders the genuine Android launcher icon extracted from PackageManager when available,
/// and falls back cleanly to official-style brand badges when running outside Android or in tests.
class UpiAppLogoBadge extends StatelessWidget {
  final String? optionKey;
  final Uint8List? iconBytes;
  final double size;

  const UpiAppLogoBadge({
    super.key,
    this.optionKey,
    this.iconBytes,
    this.size = 34,
  });

  @override
  Widget build(BuildContext context) {
    final bytes = iconBytes;
    if (bytes != null && bytes.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.memory(
          bytes,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _buildBrandFallback(),
        ),
      );
    }
    return _buildBrandFallback();
  }

  Widget _buildBrandFallback() {
    return UpiBrandLogo(optionKey: optionKey, size: size);
  }
}

class RazorpayFlowOutcome {
  final bool paid;
  final bool cancelledOrFailed;
  final bool pendingConfirmation;
  final bool customUiUnsupported;
  final String? paymentId;
  final String? message;
  final GBOrder? updatedOrder;

  const RazorpayFlowOutcome({
    required this.paid,
    this.cancelledOrFailed = false,
    this.pendingConfirmation = false,
    this.customUiUnsupported = false,
    this.paymentId,
    this.message,
    this.updatedOrder,
  });
}

class UpiAppAvailability {
  static const MethodChannel _channel = MethodChannel('com.gaonbazaar.customer/upi_apps');

  static const Map<String, String> knownPackages = {
    'UPI_GPAY': 'com.google.android.apps.nbu.paisa.user',
    'UPI_PHONEPE': 'com.phonepe.app',
    'UPI_PAYTM': 'net.one97.paytm',
    'UPI_BHIM': 'in.org.npci.upiapp',
  };

  static const Map<String, String> knownNames = {
    'com.google.android.apps.nbu.paisa.user': 'Google Pay',
    'com.phonepe.app': 'PhonePe',
    'net.one97.paytm': 'Paytm',
    'com.myairtelapp': 'Airtel Thanks',
    'com.sbi.lotusintouch': 'SBI YONO / BHIM',
    'in.org.npci.upiapp': 'BHIM',
    'com.dreamplug.androidapp': 'CRED',
    'in.amazon.mShop.android.shopping': 'Amazon Pay',
    'com.flipkart.android': 'Flipkart UPI',
  };

  static String? optionKeyForPackage(String packageName) {
    final lower = packageName.toLowerCase();
    for (final entry in knownPackages.entries) {
      if (entry.value.toLowerCase() == lower) return entry.key;
    }
    return null;
  }

  /// Queries genuinely installed UPI apps via Android PackageManager (with launcher icon PNG bytes)
  /// and Razorpay Custom UI SDK.
  static Future<List<DetectedUpiApp>> getInstalledUpiApps() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const [
        DetectedUpiApp(packageName: 'com.google.android.apps.nbu.paisa.user', appName: 'Google Pay', optionKey: 'UPI_GPAY'),
        DetectedUpiApp(packageName: 'com.phonepe.app', appName: 'PhonePe', optionKey: 'UPI_PHONEPE'),
        DetectedUpiApp(packageName: 'net.one97.paytm', appName: 'Paytm', optionKey: 'UPI_PAYTM'),
      ];
    }

    final Map<String, DetectedUpiApp> found = {};

    // 1. Native Android PackageManager queryIntentActivities + real PNG launcher icons
    try {
      final rawNative = await _channel.invokeMethod<List<dynamic>>('getInstalledUpiAppsWithIcons');
      if (rawNative != null) {
        for (final item in rawNative) {
          if (item is! Map) continue;
          final pkg = item['packageName']?.toString().trim() ?? '';
          if (pkg.isEmpty) continue;
          final label = item['appName']?.toString().trim() ?? '';
          final rawIcon = item['iconBytes'];
          final Uint8List? iconBytes = rawIcon is Uint8List ? rawIcon : null;
          found[pkg] = DetectedUpiApp(
            packageName: pkg,
            appName: label.isNotEmpty ? label : (knownNames[pkg] ?? pkg),
            optionKey: optionKeyForPackage(pkg),
            iconBytes: iconBytes,
          );
        }
      }
    } catch (_) {}

    // 2. Supplement with Razorpay Custom UI SDK UPI discovery + fetch icon bytes natively
    try {
      final customUi = rzp_custom.Razorpay();
      final dynamic rawApps = await customUi.getAppsWhichSupportUpi();
      if (rawApps is Map) {
        for (final entry in rawApps.entries) {
          final pkg = entry.key?.toString().trim() ?? '';
          if (pkg.isEmpty) continue;
          if (found.containsKey(pkg)) continue;
          final label = (entry.value?.toString().trim().isNotEmpty ?? false)
              ? entry.value.toString().trim()
              : (knownNames[pkg] ?? pkg);
          Uint8List? iconBytes;
          try {
            final res = await _channel.invokeMethod<Uint8List>('getAppIcon', {'packageName': pkg});
            iconBytes = res;
          } catch (_) {}
          found[pkg] = DetectedUpiApp(
            packageName: pkg,
            appName: label,
            optionKey: optionKeyForPackage(pkg),
            iconBytes: iconBytes,
          );
        }
      }
      customUi.clear();
    } catch (_) {}

    // 3. Fallback known-package check via native Android PackageManager
    for (final entry in knownPackages.entries) {
      if (!found.containsKey(entry.value)) {
        try {
          final installed = await _channel.invokeMethod<bool>('isAppInstalled', {'packageName': entry.value});
          if (installed == true) {
            Uint8List? iconBytes;
            try {
              iconBytes = await _channel.invokeMethod<Uint8List>('getAppIcon', {'packageName': entry.value});
            } catch (_) {}
            found[entry.value] = DetectedUpiApp(
              packageName: entry.value,
              appName: knownNames[entry.value] ?? entry.key,
              optionKey: entry.key,
              iconBytes: iconBytes,
            );
          }
        } catch (_) {}
      }
    }

    return found.values.toList();
  }

  static Future<bool> isSelectedAppInstalled(String paymentOption) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return true;
    }
    final pkg = knownPackages[paymentOption];
    if (pkg == null) {
      return hasAnyUpiApp();
    }
    try {
      final installed = await _channel.invokeMethod<bool>('isAppInstalled', {'packageName': pkg});
      if (installed == true) return true;
      final sdkApps = await getInstalledUpiApps();
      return sdkApps.any((a) => a.packageName.toLowerCase() == pkg.toLowerCase());
    } catch (_) {
      return false;
    }
  }

  static Future<bool> hasAnyUpiApp() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return true;
    }
    try {
      final apps = await getInstalledUpiApps();
      if (apps.isNotEmpty) return true;
      final any = await _channel.invokeMethod<bool>('hasAnyUpiApp');
      return any ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// Manages official Razorpay Direct UPI App Intent (`razorpay_flutter_customui`) and
/// Razorpay Standard UPI Checkout (`razorpay_flutter`) fallback.
/// Never trusts client callbacks alone: verifies payment signature and server-side capture via FastAPI.
class RazorpayCheckoutHelper {
  Razorpay? _standardRazorpay;
  rzp_custom.Razorpay? _customUiRazorpay;
  Completer<RazorpayFlowOutcome>? _activeCompleter;
  GBApiClient? _apiClient;
  String? _activeOrderId;
  String? _activeRzpOrderId;
  bool _usedCustomUi = false;

  Future<RazorpayFlowOutcome> payForOrder({
    required GBApiClient apiClient,
    required GBOrder order,
    required String customerName,
    required String customerPhone,
    String? customerEmail,
    String? preferredMethod,
    String? preferredBankCode,
    String? targetUpiPackageName,
    Map<String, String>? ephemeralCard,
    bool forceStandardFallback = false,
  }) async {
    dispose();

    final digitsOnlyPhone = customerPhone.replaceAll(RegExp(r'[^0-9]'), '');
    final cleanPhone = digitsOnlyPhone.length >= 10
        ? digitsOnlyPhone.substring(digitsOnlyPhone.length - 10)
        : '9999999999';

    // 1. Create verified Razorpay order on FastAPI backend (authoritative amount calculation & geofence validation)
    final rzpOrderRes = await apiClient.createRazorpayOrder(order.id);
    if (!rzpOrderRes.isSuccess || rzpOrderRes.data == null) {
      final poll = await apiClient.getUpiStatus(order.id);
      if (poll.isSuccess && poll.data?['payment_status'] == 'PAID') {
        final refreshed = await apiClient.getOrderDetails(order.id);
        return RazorpayFlowOutcome(
          paid: true,
          paymentId: poll.data?['transaction_id'] as String?,
          updatedOrder: refreshed.isSuccess ? refreshed.data : order.copyWith(paymentStatus: 'PAID', paymentMethod: 'ONLINE'),
          message: 'Payment confirmed.',
        );
      }
      return RazorpayFlowOutcome(
        paid: false,
        cancelledOrFailed: true,
        message: rzpOrderRes.errorMessage ?? 'Unable to initialize Razorpay order. You may switch to Cash on Delivery (COD).',
      );
    }

    final rzpData = rzpOrderRes.data!;
    final keyId = (rzpData['key_id'] as String?) ?? '';
    final rzpOrderId = (rzpData['razorpay_order_id'] as String?) ?? (rzpData['id'] as String?) ?? '';
    final rzpCustomerId = (rzpData['customer_id'] as String?) ?? '';
    final amountPaise = (rzpData['amount'] as num?)?.toInt() ?? (order.totalAmount * 100).round();
    final currency = (rzpData['currency'] as String?) ?? 'INR';
    final description = (rzpData['description'] as String?) ?? 'Order #${order.id.length >= 8 ? order.id.substring(0, 8) : order.id}';

    if (keyId.isEmpty || rzpOrderId.isEmpty) {
      return const RazorpayFlowOutcome(
        paid: false,
        cancelledOrFailed: true,
        message: 'Razorpay gateway configuration unavailable. Please choose Cash on Delivery (COD).',
      );
    }

    final completer = Completer<RazorpayFlowOutcome>();
    _activeCompleter = completer;
    _apiClient = apiClient;
    _activeOrderId = order.id;
    _activeRzpOrderId = rzpOrderId;

    final resolvedPackage = targetUpiPackageName ?? UpiAppAvailability.knownPackages[preferredMethod];
    final isDirectUpiIntent = !forceStandardFallback &&
        (preferredMethod == null || preferredMethod.startsWith('UPI_')) &&
        resolvedPackage != null &&
        resolvedPackage.isNotEmpty;

    final isDirectCustomCard = !forceStandardFallback &&
        (preferredMethod == 'CARD' || preferredMethod == 'DEBIT_CARD' || preferredMethod == 'CREDIT_CARD') &&
        ephemeralCard != null &&
        (ephemeralCard['number'] ?? '').isNotEmpty;

    if (isDirectCustomCard) {
      _usedCustomUi = true;
      final customUi = rzp_custom.Razorpay();
      _customUiRazorpay = customUi;
      customUi.on(rzp_custom.Razorpay.EVENT_PAYMENT_SUCCESS, _onCustomSuccess, unwrapData: true);
      customUi.on(rzp_custom.Razorpay.EVENT_PAYMENT_ERROR, _onCustomError, unwrapData: true);

      try {
        customUi.initilizeSDK(keyId);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        final resolvedEmail = (customerEmail != null && customerEmail.contains('@'))
            ? customerEmail.trim()
            : 'customer@apnagaonbazaar.in';
        final cardName = (ephemeralCard['name'] ?? customerName).trim();
        final customCardOptions = <String, dynamic>{
          'key': keyId,
          'order_id': rzpOrderId,
          'amount': amountPaise,
          'currency': currency,
          'name': 'Apna GaonBazaar',
          'description': description,
          'contact': cleanPhone,
          'email': resolvedEmail,
          if (rzpCustomerId.isNotEmpty) 'customer_id': rzpCustomerId,
          if (rzpCustomerId.isNotEmpty) 'remember_customer': true,
          if (rzpCustomerId.isNotEmpty) 'save': 1,
          'method': 'card',
          'card[number]': ephemeralCard['number'],
          'card[name]': cardName.isEmpty ? 'Cardholder' : cardName,
          'card[expiry_month]': ephemeralCard['expiry_month'],
          'card[expiry_year]': ephemeralCard['expiry_year'],
          'card[cvv]': ephemeralCard['cvv'],
        };
        ephemeralCard.clear();
        customUi.submit(customCardOptions);
      } catch (_) {
        ephemeralCard.clear();
        dispose();
        return const RazorpayFlowOutcome(
          paid: false,
          cancelledOrFailed: true,
          customUiUnsupported: true,
          message: 'Direct card submit unavailable; opening Razorpay Checkout.',
        );
      }
      return completer.future;
    }

    if (isDirectUpiIntent) {
      _usedCustomUi = true;
      final customUi = rzp_custom.Razorpay();
      _customUiRazorpay = customUi;
      customUi.on(rzp_custom.Razorpay.EVENT_PAYMENT_SUCCESS, _onCustomSuccess, unwrapData: true);
      customUi.on(rzp_custom.Razorpay.EVENT_PAYMENT_ERROR, _onCustomError, unwrapData: true);

      try {
        customUi.initilizeSDK(keyId);
        // Yield briefly so platform channel SDK initialization finishes before direct intent submit
        await Future<void>.delayed(const Duration(milliseconds: 60));
        final resolvedEmail = (customerEmail != null && customerEmail.contains('@'))
            ? customerEmail.trim()
            : 'customer@apnagaonbazaar.in';
        final customOptions = <String, dynamic>{
          'key': keyId,
          'order_id': rzpOrderId,
          'amount': amountPaise,
          'currency': currency,
          'name': 'Apna GaonBazaar',
          'description': description,
          'contact': cleanPhone,
          'email': resolvedEmail,
          'method': 'upi',
          '_[flow]': 'intent',
          'upi_app_package_name': resolvedPackage,
        };
        customUi.submit(customOptions);
      } catch (e) {
        dispose();
        return RazorpayFlowOutcome(
          paid: false,
          cancelledOrFailed: true,
          customUiUnsupported: true,
          message: 'Direct UPI app launch failed: $e',
        );
      }
      return completer.future;
    }

    // Standard Razorpay Checkout supporting UPI fallback, Cards, Net Banking, and EMI
    _usedCustomUi = false;
    final rzp = Razorpay();
    _standardRazorpay = rzp;
    rzp.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onStandardSuccess);
    rzp.on(Razorpay.EVENT_PAYMENT_ERROR, _onStandardError);
    rzp.on(Razorpay.EVENT_EXTERNAL_WALLET, _onExternalWallet);

    final normMethod = (preferredMethod ?? 'UPI').trim().toUpperCase();
    String rzpPrefillMethod = 'upi';
    String blockKey = 'upi_block';
    String blockTitle = 'Pay via UPI';
    String instrumentMethod = 'upi';

    if (normMethod == 'CARD' || normMethod == 'DEBIT_CARD' || normMethod == 'CREDIT_CARD') {
      rzpPrefillMethod = 'card';
      blockKey = 'card_block';
      blockTitle = 'Debit / Credit Card';
      instrumentMethod = 'card';
    } else if (normMethod == 'NETBANKING') {
      rzpPrefillMethod = 'netbanking';
      blockKey = 'nb_block';
      blockTitle = 'Net Banking';
      instrumentMethod = 'netbanking';
    } else if (normMethod == 'EMI' || normMethod == 'CARDLESS_EMI') {
      rzpPrefillMethod = normMethod == 'CARDLESS_EMI' ? 'cardless_emi' : 'emi';
      blockKey = 'emi_block';
      blockTitle = 'Easy EMI';
      instrumentMethod = rzpPrefillMethod;
    }

    final prefillMap = <String, dynamic>{
      'contact': cleanPhone,
      if (customerName.isNotEmpty) 'name': customerName,
      'method': rzpPrefillMethod,
      if (rzpPrefillMethod == 'netbanking' && preferredBankCode != null && preferredBankCode.trim().isNotEmpty)
        'bank': preferredBankCode.trim().toUpperCase(),
    };

    final options = <String, dynamic>{
      'key': keyId,
      'amount': amountPaise,
      'currency': currency,
      'order_id': rzpOrderId,
      if (rzpCustomerId.isNotEmpty && (rzpPrefillMethod == 'upi' || rzpPrefillMethod == 'card' || rzpPrefillMethod == 'netbanking'))
        'customer_id': rzpCustomerId,
      if (rzpCustomerId.isNotEmpty) 'remember_customer': true,
      if (rzpCustomerId.isNotEmpty && rzpPrefillMethod == 'card') 'save': 1,
      'name': 'Apna GaonBazaar',
      'description': description,
      'timeout': 300,
      'retry': {'enabled': true, 'max_count': 2},
      'prefill': prefillMap,
      'theme': {'color': '#1B5E20'},
      'config': {
        'display': {
          'blocks': {
            blockKey: {
              'name': blockTitle,
              'instruments': [
                {
                  'method': instrumentMethod,
                  if (instrumentMethod == 'upi' &&
                      !kIsWeb &&
                      defaultTargetPlatform == TargetPlatform.android)
                    'flows': ['intent'],
                }
              ],
            },
            if (instrumentMethod != 'upi')
              'upi_block': {
                'name': 'Pay via UPI',
                'instruments': [
                  {
                    'method': 'upi',
                    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                      'flows': ['intent'],
                  }
                ],
              },
            if (instrumentMethod != 'card')
              'card_block': {
                'name': 'Credit / Debit Card',
                'instruments': [
                  {'method': 'card'}
                ],
              },
            if (instrumentMethod != 'netbanking')
              'nb_block': {
                'name': 'Net Banking',
                'instruments': [
                  {'method': 'netbanking'}
                ],
              },
          },
          'sequence': [
            'block.$blockKey',
            if (instrumentMethod != 'upi') 'block.upi_block',
            if (instrumentMethod != 'card') 'block.card_block',
            if (instrumentMethod != 'netbanking') 'block.nb_block',
          ],
          'preferences': {'show_default_blocks': false},
        }
      },
    };

    try {
      rzp.open(options);
    } catch (e) {
      dispose();
      return RazorpayFlowOutcome(
        paid: false,
        cancelledOrFailed: true,
        message: 'Could not launch Razorpay checkout: $e',
      );
    }

    return completer.future;
  }

  Future<void> _onCustomSuccess(dynamic rawData) async {
    final map = rawData is Map ? Map<String, dynamic>.from(rawData) : <String, dynamic>{};
    await _verifyAndComplete(
      rzpOrderId: map['razorpay_order_id']?.toString() ?? (_activeRzpOrderId ?? ''),
      rzpPaymentId: map['razorpay_payment_id']?.toString() ?? '',
      rzpSignature: map['razorpay_signature']?.toString() ?? '',
    );
  }

  Future<void> _onCustomError(dynamic rawData) async {
    final completer = _activeCompleter;
    final apiClient = _apiClient;
    final orderId = _activeOrderId;
    if (completer == null || completer.isCompleted) return;

    final map = rawData is Map ? Map<String, dynamic>.from(rawData) : <String, dynamic>{};
    final rawCode = map['code'];
    final msg = (map['message'] ?? map['description'] ?? 'Payment was cancelled or could not complete.').toString();

    // Poll backend in case UPI settlement succeeded right as app returned
    if (apiClient != null && orderId != null) {
      final pollRes = await apiClient.getUpiStatus(orderId);
      if (pollRes.isSuccess && pollRes.data?['payment_status'] == 'PAID') {
        final freshOrder = await apiClient.getOrderDetails(orderId);
        dispose();
        completer.complete(
          RazorpayFlowOutcome(
            paid: true,
            paymentId: pollRes.data?['transaction_id'] as String?,
            updatedOrder: freshOrder.isSuccess ? freshOrder.data : null,
            message: 'Payment confirmed.',
          ),
        );
        return;
      }
    }

    final lowerMsg = msg.toLowerCase();
    final isCancelled = rawCode == rzp_custom.Razorpay.PAYMENT_CANCELLED ||
        rawCode == 0 ||
        lowerMsg.contains('cancel') ||
        lowerMsg.contains('back');
    final isMerchantUnsupported = !isCancelled &&
        (_usedCustomUi &&
            (lowerMsg.contains('custom') ||
                lowerMsg.contains('not enabled') ||
                lowerMsg.contains('not allowed') ||
                lowerMsg.contains('bad_request') ||
                lowerMsg.contains('invalid options') ||
                rawCode == rzp_custom.Razorpay.INVALID_OPTIONS));

    if (apiClient != null && orderId != null) {
      final failRes = await apiClient.markRazorpayFailed(
        orderId: orderId,
        reason: msg,
        pendingVerification: false,
      );
      if (failRes.isSuccess && failRes.data?['already_paid'] == true) {
        final freshOrder = await apiClient.getOrderDetails(orderId);
        dispose();
        completer.complete(
          RazorpayFlowOutcome(
            paid: true,
            paymentId: failRes.data?['transaction_id'] as String?,
            updatedOrder: freshOrder.isSuccess ? freshOrder.data : null,
            message: 'Payment confirmed.',
          ),
        );
        return;
      }
    }

    dispose();
    completer.complete(
      RazorpayFlowOutcome(
        paid: false,
        cancelledOrFailed: true,
        customUiUnsupported: isMerchantUnsupported,
        message: isCancelled
            ? 'Payment cancelled. No charge confirmed. You can retry or switch to Cash on Delivery (COD).'
            : msg,
      ),
    );
  }

  Future<void> _onStandardSuccess(PaymentSuccessResponse response) async {
    await _verifyAndComplete(
      rzpOrderId: (response.orderId?.isNotEmpty ?? false) ? response.orderId! : (_activeRzpOrderId ?? ''),
      rzpPaymentId: response.paymentId ?? '',
      rzpSignature: response.signature ?? '',
    );
  }

  Future<void> _verifyAndComplete({
    required String rzpOrderId,
    required String rzpPaymentId,
    required String rzpSignature,
  }) async {
    final completer = _activeCompleter;
    final apiClient = _apiClient;
    final orderId = _activeOrderId;
    if (completer == null || completer.isCompleted || apiClient == null || orderId == null) {
      return;
    }

    // Never trust client callback alone: verify cryptographic signature or server capture via FastAPI
    final verifyRes = await apiClient.verifyRazorpayPayment(
      orderId: orderId,
      razorpayOrderId: rzpOrderId,
      razorpayPaymentId: rzpPaymentId,
      razorpaySignature: rzpSignature,
    );

    if (verifyRes.isSuccess && verifyRes.data?['status'] == 'SUCCESS') {
      final freshOrder = await apiClient.getOrderDetails(orderId);
      dispose();
      completer.complete(
        RazorpayFlowOutcome(
          paid: true,
          paymentId: rzpPaymentId,
          updatedOrder: freshOrder.isSuccess ? freshOrder.data : null,
          message: 'Payment verified and confirmed.',
        ),
      );
      return;
    }

    final pollRes = await apiClient.getUpiStatus(orderId);
    if (pollRes.isSuccess && pollRes.data?['payment_status'] == 'PAID') {
      final freshOrder = await apiClient.getOrderDetails(orderId);
      dispose();
      completer.complete(
        RazorpayFlowOutcome(
          paid: true,
          paymentId: pollRes.data?['transaction_id'] as String?,
          updatedOrder: freshOrder.isSuccess ? freshOrder.data : null,
          message: 'Payment confirmed via Razorpay reconciliation.',
        ),
      );
      return;
    }

    await apiClient.markRazorpayFailed(
      orderId: orderId,
      reason: verifyRes.errorMessage ?? 'Pending bank/Razorpay confirmation',
      pendingVerification: true,
    );

    dispose();
    completer.complete(
      RazorpayFlowOutcome(
        paid: false,
        pendingConfirmation: true,
        message: verifyRes.errorMessage ?? 'Payment authorization could not be confirmed yet. Check status or retry safely.',
      ),
    );
  }

  Future<void> _onStandardError(PaymentFailureResponse response) async {
    final completer = _activeCompleter;
    final apiClient = _apiClient;
    final orderId = _activeOrderId;
    if (completer == null || completer.isCompleted) return;

    if (apiClient != null && orderId != null) {
      final pollRes = await apiClient.getUpiStatus(orderId);
      if (pollRes.isSuccess && pollRes.data?['payment_status'] == 'PAID') {
        final freshOrder = await apiClient.getOrderDetails(orderId);
        dispose();
        completer.complete(
          RazorpayFlowOutcome(
            paid: true,
            paymentId: pollRes.data?['transaction_id'] as String?,
            updatedOrder: freshOrder.isSuccess ? freshOrder.data : null,
            message: 'Payment confirmed.',
          ),
        );
        return;
      }
    }

    final isCancelled = response.code == Razorpay.PAYMENT_CANCELLED;
    final errMsg = isCancelled
        ? 'Payment cancelled. You can retry payment or switch to Cash on Delivery (COD).'
        : (response.message?.isNotEmpty == true ? response.message! : 'Payment failed. Please retry or choose Cash on Delivery.');

    if (apiClient != null && orderId != null) {
      await apiClient.markRazorpayFailed(
        orderId: orderId,
        reason: errMsg,
        pendingVerification: false,
      );
    }

    dispose();
    completer.complete(
      RazorpayFlowOutcome(
        paid: false,
        cancelledOrFailed: true,
        message: errMsg,
      ),
    );
  }

  void _onExternalWallet(ExternalWalletResponse response) {}

  /// Launches Razorpay's official RBI COFT tokenization flow without collecting raw PAN/CVV locally.
  Future<RazorpayFlowOutcome> enrollSavedCard({
    required GBApiClient apiClient,
    required String customerName,
    required String customerPhone,
    String? customerEmail,
  }) async {
    dispose();
    final enrollRes = await apiClient.createCardEnrollment(consentGiven: true);
    if (!enrollRes.isSuccess || enrollRes.data == null) {
      return RazorpayFlowOutcome(
        paid: false,
        cancelledOrFailed: true,
        message: enrollRes.errorMessage ?? 'Unable to start Razorpay card tokenization.',
      );
    }
    final data = enrollRes.data!;
    final keyId = (data['key_id'] ?? '').toString();
    final customerId = (data['customer_id'] ?? '').toString();
    if (keyId.isEmpty || customerId.isEmpty) {
      return const RazorpayFlowOutcome(
        paid: false,
        cancelledOrFailed: true,
        message: 'Razorpay Vault configuration missing.',
      );
    }

    final digits = customerPhone.replaceAll(RegExp(r'[^0-9]'), '');
    final cleanPhone = digits.length >= 10 ? digits.substring(digits.length - 10) : '9999999999';
    final completer = Completer<RazorpayFlowOutcome>();
    final rzp = Razorpay();
    _standardRazorpay = rzp;

    rzp.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse response) async {
      final verifyRes = await apiClient.verifyCardEnrollment(
        razorpayOrderId: response.orderId ?? '',
        razorpayPaymentId: response.paymentId ?? '',
        razorpaySignature: response.signature ?? '',
        consentGiven: true,
      );
      dispose();
      if (!completer.isCompleted) {
        completer.complete(
          RazorpayFlowOutcome(
            paid: verifyRes.isSuccess,
            cancelledOrFailed: !verifyRes.isSuccess,
            paymentId: response.paymentId,
            message: verifyRes.isSuccess
                ? 'Card saved securely via Razorpay tokenization.'
                : (verifyRes.errorMessage ?? 'Card tokenization could not be verified.'),
          ),
        );
      }
    });

    rzp.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse response) {
      dispose();
      if (!completer.isCompleted) {
        completer.complete(
          RazorpayFlowOutcome(
            paid: false,
            cancelledOrFailed: true,
            message: response.code == Razorpay.PAYMENT_CANCELLED
                ? 'Card saving cancelled.'
                : (response.message ?? 'Card enrollment failed.'),
          ),
        );
      }
    });

    final enrollOrderId = (data['order_id'] ?? '').toString().trim();
    try {
      rzp.open({
        'key': keyId,
        if (enrollOrderId.isNotEmpty) 'order_id': enrollOrderId,
        'amount': data['amount'] ?? 100,
        'currency': data['currency'] ?? 'INR',
        'customer_id': customerId,
        'save': 1,
        'name': 'Apna GaonBazaar',
        'description': (data['description'] ?? 'Save Card Securely (RBI COFT)').toString(),
        'prefill': {
          'contact': cleanPhone,
          if (customerName.isNotEmpty) 'name': customerName,
          if (customerEmail != null && customerEmail.isNotEmpty) 'email': customerEmail,
          'method': 'card',
        },
        'config': {
          'display': {
            'blocks': {
              'card_only': {
                'name': 'Save Debit / Credit Card',
                'instruments': [
                  {'method': 'card'}
                ],
              }
            },
            'sequence': ['block.card_only'],
            'preferences': {'show_default_blocks': false},
          }
        },
        'theme': {'color': '#0C8346'},
      });
    } catch (e) {
      dispose();
      return RazorpayFlowOutcome(
        paid: false,
        cancelledOrFailed: true,
        message: 'Could not launch Razorpay Card Vault: $e',
      );
    }
    return completer.future;
  }

  void dispose() {
    try {
      _standardRazorpay?.clear();
    } catch (_) {}
    try {
      _customUiRazorpay?.clear();
    } catch (_) {}
    _standardRazorpay = null;
    _customUiRazorpay = null;
    _activeCompleter = null;
    _apiClient = null;
    _activeOrderId = null;
    _activeRzpOrderId = null;
  }

  /// Isolated Play-Reviewer online payment simulator dialog.
  /// Keeps checkout & Order Tracking retry consistent while leaving live Razorpay
  /// flows strictly untouched for real/pilot users.
  static Future<RazorpayFlowOutcome> runReviewerDemoPaymentDialog({
    required BuildContext context,
    required GBApiClient apiClient,
    required GBOrder order,
    required String paymentOption,
    required String methodLabel,
    required bool isHi,
  }) async {
    final chosen = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.verified_user_outlined, color: GBColors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isHi ? 'समीक्षा डेमो ऑनलाइन भुगतान (Sandbox)' : 'Reviewer Demo Payment (Sandbox)',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: GBColors.primary.withValues(alpha: 0.25)),
              ),
              child: Text(
                isHi
                    ? 'चयनित विधि: $methodLabel\nराशि: ₹${order.totalAmount.toStringAsFixed(0)}\nनोट: यह अलग डेमो भुगतान मोड है — कोई असली पैसा या Razorpay चार्ज नहीं कटेगा।'
                    : 'Method: $methodLabel\nAmount: ₹${order.totalAmount.toStringAsFixed(0)}\nIsolated demo mode — zero real money, Razorpay charge, or payout impact.',
                style: const TextStyle(fontSize: 12.5, height: 1.4),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: GBColors.success, foregroundColor: Colors.white),
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: Text(isHi ? 'सफल भुगतान (Success)' : 'Simulate Payment Success'),
                onPressed: () => Navigator.of(ctx).pop('SUCCESS'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.hourglass_top_outlined, size: 18),
                label: Text(isHi ? 'लंबित स्थिति (Pending)' : 'Simulate Pending Status'),
                onPressed: () => Navigator.of(ctx).pop('PENDING'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: GBColors.error),
                icon: const Icon(Icons.error_outline, size: 18),
                label: Text(isHi ? 'असफल भुगतान (Failed)' : 'Simulate Failed Payment'),
                onPressed: () => Navigator.of(ctx).pop('FAILED'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                style: TextButton.styleFrom(foregroundColor: Colors.grey.shade700),
                onPressed: () => Navigator.of(ctx).pop('CANCELLED'),
                child: Text(isHi ? 'भुगतान रद्द करें (Cancelled)' : 'Simulate Cancelled Checkout'),
              ),
            ),
          ],
        ),
      ),
    );

    final outcomeStr = chosen ?? 'CANCELLED';
    final submethod = paymentOption.startsWith('UPI') ? 'UPI' : paymentOption;
    final simRes = await apiClient.simulateReviewerDemoPayment(
      orderId: order.id,
      outcome: outcomeStr,
      paymentSubmethod: submethod,
      upiApp: paymentOption.startsWith('UPI') ? methodLabel : null,
    );

    if (simRes.isSuccess && simRes.data != null) {
      final d = simRes.data!;
      if (d['payment_status'] == 'PAID') {
        final freshOrder = await apiClient.getOrderDetails(order.id);
        return RazorpayFlowOutcome(
          paid: true,
          paymentId: d['payment_id']?.toString(),
          updatedOrder: freshOrder.isSuccess ? freshOrder.data : null,
          message: d['message']?.toString(),
        );
      }
      if (outcomeStr == 'PENDING') {
        return RazorpayFlowOutcome(
          paid: false,
          pendingConfirmation: true,
          message: d['message']?.toString(),
        );
      }
      if (outcomeStr == 'CANCELLED') {
        return const RazorpayFlowOutcome(
          paid: false,
          cancelledOrFailed: true,
          message: 'CANCELLED_ORDER',
        );
      }
      return RazorpayFlowOutcome(
        paid: false,
        cancelledOrFailed: true,
        message: d['message']?.toString() ?? 'Simulated failed payment. Retry online or switch to COD.',
      );
    }

    return RazorpayFlowOutcome(
      paid: false,
      cancelledOrFailed: true,
      message: simRes.errorMessage ?? 'Unable to run reviewer demo payment simulation.',
    );
  }
}
