import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:api_client/api_client.dart';
import 'package:shared_models/shared_models.dart';

class RazorpayFlowOutcome {
  final bool paid;
  final bool cancelledOrFailed;
  final bool pendingConfirmation;
  final String? paymentId;
  final String? message;
  final GBOrder? updatedOrder;

  const RazorpayFlowOutcome({
    required this.paid,
    this.cancelledOrFailed = false,
    this.pendingConfirmation = false,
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
      return installed ?? false;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> hasAnyUpiApp() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return true;
    }
    try {
      final any = await _channel.invokeMethod<bool>('hasAnyUpiApp');
      return any ?? true;
    } catch (_) {
      return true;
    }
  }
}

/// Manages official Razorpay Standard Checkout (`razorpay_flutter`) restricted strictly to UPI.
/// Never trusts client callbacks alone: verifies payment signature and server-side capture via FastAPI.
class RazorpayCheckoutHelper {
  Razorpay? _razorpay;
  Completer<RazorpayFlowOutcome>? _activeCompleter;
  GBApiClient? _apiClient;
  String? _activeOrderId;
  String? _activeRzpOrderId;

  Future<RazorpayFlowOutcome> payForOrder({
    required GBApiClient apiClient,
    required GBOrder order,
    required String customerName,
    required String customerPhone,
  }) async {
    dispose();

    // 1. Create verified Razorpay order on FastAPI backend (authoritative amount calculation & 9km geofence check)
    final rzpOrderRes = await apiClient.createRazorpayOrder(order.id);
    if (!rzpOrderRes.isSuccess || rzpOrderRes.data == null) {
      // Check if order was already paid via asynchronous webhook before erroring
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

    final rzp = Razorpay();
    _razorpay = rzp;
    rzp.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onSuccess);
    rzp.on(Razorpay.EVENT_PAYMENT_ERROR, _onError);
    rzp.on(Razorpay.EVENT_EXTERNAL_WALLET, _onExternalWallet);

    // Restrict Razorpay Checkout strictly to UPI Intent so no card/netbanking/wallet forms or QR screens appear unnecessarily.
    // Note: Direct headless 1-tap app launching bypassing Razorpay's UI sheet requires Razorpay Custom UI Merchant ID whitelisting
    // (razorpay_flutter_customui) on top of standard Dashboard UPI activation.
    final options = <String, dynamic>{
      'key': keyId,
      'amount': amountPaise,
      'currency': currency,
      'order_id': rzpOrderId,
      'name': 'Apna GaonBazaar',
      'description': description,
      'timeout': 300,
      'retry': {'enabled': true, 'max_count': 2},
      'prefill': {
        if (customerPhone.isNotEmpty) 'contact': customerPhone,
        if (customerName.isNotEmpty) 'name': customerName,
        'method': 'upi',
      },
      'config': {
        'display': {
          'blocks': {
            'upi_only': {
              'name': 'Pay with UPI App',
              'instruments': [
                {
                  'method': 'upi',
                  'flows': ['intent'],
                }
              ],
            }
          },
          'hide': [
            {'method': 'card'},
            {'method': 'netbanking'},
            {'method': 'wallet'},
            {'method': 'emi'},
            {'method': 'paylater'},
          ],
          'sequence': ['block.upi_only'],
          'preferences': {'show_default_blocks': false},
        }
      },
      'theme': {'color': '#1B5E20'},
    };

    try {
      rzp.open(options);
    } catch (e) {
      dispose();
      return RazorpayFlowOutcome(
        paid: false,
        cancelledOrFailed: true,
        message: 'Could not launch Razorpay UPI checkout: $e',
      );
    }

    return completer.future;
  }

  Future<void> _onSuccess(PaymentSuccessResponse response) async {
    final completer = _activeCompleter;
    final apiClient = _apiClient;
    final orderId = _activeOrderId;
    final expectedRzpOrderId = _activeRzpOrderId;
    if (completer == null || completer.isCompleted || apiClient == null || orderId == null) {
      return;
    }

    final rzpOrderId = (response.orderId?.isNotEmpty ?? false) ? response.orderId! : (expectedRzpOrderId ?? '');
    final rzpPaymentId = response.paymentId ?? '';
    final rzpSignature = response.signature ?? '';

    // Never trust client success callback until FastAPI verifies HMAC signature and Razorpay server capture status.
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

    // Check if webhook already confirmed transaction despite client verification timeout/mismatch
    final pollRes = await apiClient.getUpiStatus(orderId);
    if (pollRes.isSuccess && pollRes.data?['payment_status'] == 'PAID') {
      final freshOrder = await apiClient.getOrderDetails(orderId);
      dispose();
      completer.complete(
        RazorpayFlowOutcome(
          paid: true,
          paymentId: pollRes.data?['transaction_id'] as String?,
          updatedOrder: freshOrder.isSuccess ? freshOrder.data : null,
          message: 'Payment confirmed via Razorpay webhook.',
        ),
      );
      return;
    }

    dispose();
    completer.complete(
      RazorpayFlowOutcome(
        paid: false,
        pendingConfirmation: true,
        message: verifyRes.errorMessage ?? 'Payment authorization could not be verified yet. Please check status or retry.',
      ),
    );
  }

  Future<void> _onError(PaymentFailureResponse response) async {
    final completer = _activeCompleter;
    final apiClient = _apiClient;
    final orderId = _activeOrderId;
    if (completer == null || completer.isCompleted) {
      return;
    }

    // Check server status once in case asynchronous UPI intent succeeded via webhook before sheet closed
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

    dispose();
    final rawMsg = (response.message ?? '').trim();
    final isCancelled = response.code == Razorpay.PAYMENT_CANCELLED ||
        rawMsg.toLowerCase().contains('cancel') ||
        rawMsg.toLowerCase().contains('back');
    completer.complete(
      RazorpayFlowOutcome(
        paid: false,
        cancelledOrFailed: true,
        message: isCancelled
            ? 'Payment cancelled. Your order is preserved safely — retry UPI payment or switch to Cash on Delivery.'
            : (rawMsg.isNotEmpty ? rawMsg : 'Online payment failed or was interrupted.'),
      ),
    );
  }

  Future<void> _onExternalWallet(ExternalWalletResponse response) async {
    final completer = _activeCompleter;
    if (completer == null || completer.isCompleted) return;
    dispose();
    completer.complete(
      RazorpayFlowOutcome(
        paid: false,
        pendingConfirmation: true,
        message: 'External wallet selected (${response.walletName ?? 'Wallet'}). Refresh status or switch to COD.',
      ),
    );
  }

  void dispose() {
    _razorpay?.clear();
    _razorpay = null;
    _activeCompleter = null;
  }
}
