import 'package:shared_models/shared_models.dart';
import 'package:test/test.dart';

void main() {
  group('GBNotification.fromJson', () {
    test('parses title_hi, body_hi, reference fields and created_at fallback to local time', () {
      final n = GBNotification.fromJson({
        'id': 'notif_1',
        'title': 'Refund Completed',
        'title_hi': 'रिफंड पूरा हुआ',
        'body': '₹218 refunded to original UPI.',
        'body_hi': '₹218 आपके मूल UPI खाते में वापस भेजे गए।',
        'created_at': '2026-12-01T10:15:30Z',
        'is_read': false,
        'type': 'refund',
        'reference_type': 'return_request',
        'reference_id': 'ret_101',
      });

      expect(n.id, 'notif_1');
      expect(n.title, 'Refund Completed');
      expect(n.titleHi, 'रिफंड पूरा हुआ');
      expect(n.body, '₹218 refunded to original UPI.');
      expect(n.bodyHi, '₹218 आपके मूल UPI खाते में वापस भेजे गए।');
      expect(n.timestamp.isUtc, isFalse);
      expect(n.timestamp.toUtc().year, 2026);
      expect(n.timestamp.toUtc().hour, 10);
      expect(n.isRead, isFalse);
      expect(n.type, 'refund');
      expect(n.referenceType, 'return_request');
      expect(n.referenceId, 'ret_101');
    });

    test('prefers timestamp over created_at when both provided', () {
      final n = GBNotification.fromJson({
        'id': 'notif_2',
        'title': 'Order Update',
        'body': 'Packed',
        'timestamp': '2026-12-02T12:00:00Z',
        'created_at': '2026-12-01T00:00:00Z',
        'is_read': true,
      });

      expect(n.timestamp.toUtc().day, 2);
      expect(n.isRead, isTrue);
    });
  });

  group('GBUser.fromJson', () {
    test('parses 3-strike fraud protection and COD restriction flags', () {
      final u = GBUser.fromJson({
        'id': 'usr_cust_1',
        'phone': '9876543210',
        'role': 'customer',
        'consecutive_abusive_cancels': 2,
        'warnings_count': 2,
        'cod_disabled': true,
        'cod_disabled_reason': '2 abusive cancellations',
        'ordering_restricted': false,
        'ordering_restriction_type': 'COD_DISABLED',
        'ordering_restriction_reason': 'Use UPI or card',
      });

      expect(u.consecutiveAbusiveCancels, 2);
      expect(u.warningsCount, 2);
      expect(u.codDisabled, isTrue);
      expect(u.codDisabledReason, '2 abusive cancellations');
      expect(u.orderingRestricted, isFalse);
      expect(u.orderingRestrictionType, 'COD_DISABLED');
    });
  });

  group('GBReturnRequest & GBOrder.fromJson', () {
    test('parses complaint subtype, responsibility, runner comp and refund tracking fields', () {
      final rr = GBReturnRequest.fromJson({
        'id': 'rr_1',
        'order_id': 'ord_1',
        'customer_id': 'usr_1',
        'store_id': 'str_1',
        'quantity': 1,
        'request_type': 'REFUND',
        'complaint_subtype': 'MISSING_ITEM',
        'reason': 'Item missing',
        'no_pickup_required': true,
        'status': 'COMPLETED',
        'responsibility': 'VENDOR',
        'responsibility_notes': 'Missed in bag',
        'runner_compensation_amount': 15.0,
        'refund_amount': 218.0,
        'held_vendor_amount': 0.0,
        'refund_status': 'COMPLETED',
        'gateway_refund_id': 'rfnd_test_99',
        'refund_method': 'Original UPI Source',
        'refund_timeline': 'Instant - 3 business days',
        'refund_processed': true,
      });

      expect(rr.complaintSubtype, 'MISSING_ITEM');
      expect(rr.noPickupRequired, isTrue);
      expect(rr.responsibility, 'VENDOR');
      expect(rr.responsibilityNotes, 'Missed in bag');
      expect(rr.runnerCompensationAmount, 15.0);
      expect(rr.refundAmount, 218.0);
      expect(rr.heldVendorAmount, 0.0);
      expect(rr.refundStatus, 'COMPLETED');
      expect(rr.gatewayRefundId, 'rfnd_test_99');
      expect(rr.refundMethod, 'Original UPI Source');
      expect(rr.refundTimeline, 'Instant - 3 business days');
      expect(rr.refundProcessed, isTrue);

      final ord = GBOrder.fromJson({
        'id': 'ord_1',
        'customer_id': 'usr_1',
        'store_id': 'str_1',
        'store_name': 'Gaon Store',
        'delivery_address': 'Minapur',
        'status': 'CANCELLED',
        'subtotal': 100.0,
        'delivery_fee': 15.0,
        'platform_fee': 3.0,
        'total_amount': 118.0,
        'payment_method': 'ONLINE',
        'payment_status': 'REFUNDED',
        'delivery_otp': '4321',
        'placed_at': '2026-12-01T10:00:00Z',
        'cancel_until': '2026-12-01T10:02:00Z',
        'can_cancel': false,
        'cancel_seconds_remaining': 0,
        'items': const [],
        'timeline': const [],
        'cancel_reason_code': 'CUSTOMER_REFUSAL',
        'is_abusive_cancel': true,
        'responsibility': 'CUSTOMER',
        'runner_cancel_compensation': 15.0,
        'handover_code': '7412',
        'refund_method': 'Original UPI Source',
        'refund_timeline': '3-5 business days',
      });

      expect(ord.cancelReasonCode, 'CUSTOMER_REFUSAL');
      expect(ord.isAbusiveCancel, isTrue);
      expect(ord.responsibility, 'CUSTOMER');
      expect(ord.runnerCancelCompensation, 15.0);
      expect(ord.handoverCode, '7412');
      expect(ord.refundMethod, 'Original UPI Source');
      expect(ord.refundTimeline, '3-5 business days');
    });
  });
}
