import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:razorpay_flutter_customui/razorpay_flutter_customui.dart' as rzp_custom;
import 'package:api_client/api_client.dart';
import 'package:shared_models/shared_models.dart';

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
    switch (optionKey) {
      case 'UPI_GPAY':
        return Container(
          width: size,
          height: size,
          padding: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.grey.shade300),
          ),
          alignment: Alignment.center,
          child: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('G', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF4285F4))),
                Text('Pay', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Color(0xFF3C4043))),
              ],
            ),
          ),
        );
      case 'UPI_PHONEPE':
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: const Color(0xFF5F259F),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              'पे',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Colors.white),
            ),
          ),
        );
      case 'UPI_PAYTM':
        return Container(
          width: size,
          height: size,
          padding: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            color: const Color(0xFF002970),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: RichText(
              text: const TextSpan(
                children: [
                  TextSpan(text: 'Pay', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Colors.white)),
                  TextSpan(text: 'tm', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Color(0xFF00BAF2))),
                ],
              ),
            ),
          ),
        );
      default:
        return Container(
          width: size,
          height: size,
          padding: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFFFF9933), Color(0xFF138808)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              'UPI',
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 0.4),
            ),
          ),
        );
    }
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
/// Razorpay Standard Checkout (`razorpay_flutter`) for Card/NetBanking/fallback.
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
    String? targetUpiPackageName,
    String? savedCardTokenId,
    bool saveCard = false,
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

    // Standard Razorpay Checkout ONLY for Cards or explicitly requested standard UPI checkout (never QR popup)
    _usedCustomUi = false;
    final rzp = Razorpay();
    _standardRazorpay = rzp;
    rzp.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onStandardSuccess);
    rzp.on(Razorpay.EVENT_PAYMENT_ERROR, _onStandardError);
    rzp.on(Razorpay.EVENT_EXTERNAL_WALLET, _onExternalWallet);

    final prefillMethod = preferredMethod == 'CARD' ? 'card' : 'upi';

    final options = <String, dynamic>{
      'key': keyId,
      'amount': amountPaise,
      'currency': currency,
      'order_id': rzpOrderId,
      if (rzpCustomerId.isNotEmpty) 'customer_id': rzpCustomerId,
      'name': 'Apna GaonBazaar',
      'description': description,
      'timeout': 300,
      'retry': {'enabled': true, 'max_count': 2},
      'prefill': {
        'contact': cleanPhone,
        if (customerName.isNotEmpty) 'name': customerName,
        'method': prefillMethod,
      },
      'theme': {'color': '#1B5E20'},
    };

    if (prefillMethod == 'card') {
      if (savedCardTokenId != null && savedCardTokenId.isNotEmpty) {
        options['token'] = savedCardTokenId;
      } else if (saveCard && rzpCustomerId.isNotEmpty) {
        options['save'] = 1;
      }
      options['config'] = {
        'display': {
          'blocks': {
            'card_block': {
              'name': 'Debit / Credit Card',
              'instruments': [
                {'method': 'card'}
              ],
            }
          },
          'sequence': ['block.card_block'],
          'preferences': {'show_default_blocks': false},
        }
      };
    } else {
      options['config'] = {
        'display': {
          'blocks': {
            'upi_block': {
              'name': 'Pay via UPI App',
              'instruments': [
                {
                  'method': 'upi',
                  'flows': ['intent'],
                }
              ],
            }
          },
          'sequence': ['block.upi_block'],
          'preferences': {'show_default_blocks': false},
        }
      };
    }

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
}
