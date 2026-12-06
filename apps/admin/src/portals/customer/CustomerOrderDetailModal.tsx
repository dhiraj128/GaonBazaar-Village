import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  KeyRound,
  Loader2,
  MessageSquare,
  RefreshCw,
  Send,
  ShieldCheck,
  X,
} from 'lucide-react';
import {
  apiFetch,
  formatInr,
  type OrderMessage,
  type OrderRecord,
  type OrderTrackingInfo,
  type PortalLang,
} from '../shared/apiClient';
import LeafletMap, { type MapMarkerPoint } from '../shared/LeafletMap';
import { StatusBadge } from '../shared/components';

interface Props {
  order: OrderRecord | null;
  lang: PortalLang;
  onClose: () => void;
  onOrderUpdated: () => void;
}

export const CustomerOrderDetailModal: React.FC<Props> = ({
  order,
  lang,
  onClose,
  onOrderUpdated,
}) => {
  const isHi = lang === 'hi';
  const [tracking, setTracking] = useState<OrderTrackingInfo | null>(null);
  const [messages, setMessages] = useState<OrderMessage[]>([]);
  const [msgText, setMsgText] = useState('');
  const [sendingMsg, setSendingMsg] = useState(false);
  const [busyAction, setBusyAction] = useState(false);
  const [actionError, setActionError] = useState<string | null>(null);
  const [nowMs, setNowMs] = useState(() => Date.now());
  const [showIssueForm, setShowIssueForm] = useState(false);
  const [issueReason, setIssueReason] = useState('');
  const [issueAction, setIssueAction] = useState<'REPLACE' | 'REFUND'>('REPLACE');
  const [issueSuccess, setIssueSuccess] = useState<string | null>(null);

  const orderId = order?.id;

  const refreshLive = useCallback(async () => {
    if (!orderId) return;
    try {
      const [trk, msgs] = await Promise.all([
        apiFetch<OrderTrackingInfo>('customer', `/orders/${orderId}/tracking`).catch(() => null),
        apiFetch<OrderMessage[]>('customer', `/orders/${orderId}/messages`).catch(() => []),
      ]);
      if (trk) setTracking(trk);
      setMessages(Array.isArray(msgs) ? msgs : []);
    } catch {
      // Non-fatal background refresh
    }
  }, [orderId]);

  useEffect(() => {
    if (!orderId) return;
    setActionError(null);
    setIssueSuccess(null);
    setShowIssueForm(false);
    void refreshLive();
    const poll = window.setInterval(() => void refreshLive(), 8000);
    const tick = window.setInterval(() => setNowMs(Date.now()), 1000);
    return () => {
      window.clearInterval(poll);
      window.clearInterval(tick);
    };
  }, [orderId, refreshLive]);

  if (!order) return null;

  const cancelDeadlineMs = order.cancel_until ? new Date(order.cancel_until).getTime() : 0;
  const cancelRemainingSec = cancelDeadlineMs
    ? Math.max(0, Math.floor((cancelDeadlineMs - nowMs) / 1000))
    : order.cancel_seconds_remaining || 0;
  const canCancel = ['PLACED', 'CONFIRMED'].includes((order.status || '').toUpperCase()) && cancelRemainingSec > 0;

  const deliveredAtMs = order.delivered_at ? new Date(order.delivered_at).getTime() : 0;
  const withinIssueWindow =
    order.status === 'DELIVERED' && deliveredAtMs > 0 && nowMs - deliveredAtMs <= 2 * 60 * 60 * 1000;

  const isClosed = ['DELIVERED', 'CANCELLED', 'REJECTED', 'RETURNED'].includes((order.status || '').toUpperCase());

  const handleCancelOrder = async () => {
    setActionError(null);
    setBusyAction(true);
    try {
      await apiFetch('customer', `/orders/${order.id}/cancel`, {
        method: 'POST',
        body: JSON.stringify({ reason: 'Cancelled by customer within 3-minute free cancellation window' }),
      });
      onOrderUpdated();
      onClose();
    } catch (e) {
      setActionError(e instanceof Error ? e.message : 'Unable to cancel order');
    } finally {
      setBusyAction(false);
    }
  };

  const handleSwitchToCod = async () => {
    setActionError(null);
    setBusyAction(true);
    try {
      await apiFetch('customer', `/orders/${order.id}/switch-to-cod`, { method: 'POST' });
      onOrderUpdated();
    } catch (e) {
      setActionError(e instanceof Error ? e.message : 'Unable to switch to COD');
    } finally {
      setBusyAction(false);
    }
  };

  const handleSendMessage = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!msgText.trim()) return;
    setSendingMsg(true);
    try {
      const sent = await apiFetch<OrderMessage>('customer', `/orders/${order.id}/messages`, {
        method: 'POST',
        body: JSON.stringify({ message: msgText.trim() }),
      });
      setMessages((prev) => [...prev, sent]);
      setMsgText('');
    } catch (e) {
      setActionError(e instanceof Error ? e.message : 'Could not send message');
    } finally {
      setSendingMsg(false);
    }
  };

  const handleSubmitIssue = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!issueReason.trim()) return;
    setBusyAction(true);
    setActionError(null);
    try {
      const firstItem = order.items?.[0];
      await apiFetch('customer', `/orders/${order.id}/replacement`, {
        method: 'POST',
        body: JSON.stringify({
          product_id: firstItem?.product_id || order.id,
          reason: issueReason.trim(),
          preferred_resolution: issueAction,
        }),
      });
      setIssueSuccess(
        isHi
          ? 'आपका शिकायत/रिप्लेसमेंट अनुरोध सफलतापूर्वक दर्ज हो गया है।'
          : 'Your replacement/refund issue has been logged cleanly.'
      );
      setShowIssueForm(false);
    } catch (err) {
      setActionError(err instanceof Error ? err.message : 'Failed to submit issue');
    } finally {
      setBusyAction(false);
    }
  };

  const mapPoints: MapMarkerPoint[] = [];
  const sLat = tracking?.store_latitude ?? order.store_latitude;
  const sLng = tracking?.store_longitude ?? order.store_longitude;
  const dLat = tracking?.delivery_latitude ?? order.delivery_latitude;
  const dLng = tracking?.delivery_longitude ?? order.delivery_longitude;
  const rLat = tracking?.runner_latitude;
  const rLng = tracking?.runner_longitude;

  if (sLat != null && sLng != null) {
    mapPoints.push({ lat: sLat, lng: sLng, label: order.store_name, kind: 'store' });
  }
  if (rLat != null && rLng != null) {
    mapPoints.push({ lat: rLat, lng: rLng, label: tracking?.runner_name || 'Runner', kind: 'runner' });
  }
  if (dLat != null && dLng != null) {
    mapPoints.push({ lat: dLat, lng: dLng, label: isHi ? 'आपका घर' : 'You', kind: 'customer' });
  }

  return (
    <div className="fixed inset-0 z-50 bg-slate-900/60 backdrop-blur-xs flex items-center justify-center p-3 sm:p-4 overflow-y-auto">
      <div className="bg-white rounded-3xl max-w-2xl w-full p-5 sm:p-6 shadow-2xl border border-slate-200 max-h-[92vh] overflow-y-auto space-y-4">
        <div className="flex items-start justify-between border-b border-slate-100 pb-3">
          <div>
            <div className="flex items-center gap-2 flex-wrap">
              <h2 className="text-base sm:text-lg font-extrabold text-slate-900">
                Order #{order.order_id || order.id.slice(0, 8)}
              </h2>
              <StatusBadge status={order.status} />
            </div>
            <p className="text-xs text-slate-500 mt-0.5">{order.store_name}</p>
          </div>
          <div className="flex items-center gap-1">
            <button
              type="button"
              onClick={() => {
                void refreshLive();
                onOrderUpdated();
              }}
              className="p-1.5 rounded-lg text-slate-500 hover:bg-slate-100"
              title="Refresh"
            >
              <RefreshCw className="w-4 h-4" />
            </button>
            <button type="button" onClick={onClose} className="p-1.5 rounded-lg text-slate-400 hover:bg-slate-100">
              <X className="w-5 h-5" />
            </button>
          </div>
        </div>

        {/* Delivery PIN / OTP Banner */}
        {order.delivery_otp && !isClosed && (
          <div className="p-3.5 rounded-2xl bg-emerald-50 border border-emerald-200 flex items-center justify-between gap-3">
            <div className="flex items-center gap-2.5">
              <KeyRound className="w-5 h-5 text-emerald-700 shrink-0" />
              <div>
                <p className="text-xs font-extrabold text-emerald-900">
                  {isHi ? 'डिलीवरी ओटीपी / पिन (रनर को दिखाएँ)' : 'Delivery OTP / PIN (Share only upon receiving items)'}
                </p>
                <p className="text-[11px] text-emerald-700">
                  {order.payment_method === 'COD'
                    ? isHi
                      ? `डिलीवरी पर ${formatInr(order.total_amount)} नकद दें`
                      : `Pay ${formatInr(order.total_amount)} Cash on Delivery`
                    : isHi
                    ? 'ऑनलाइन भुगतान पूर्ण ✓'
                    : 'Paid Online ✓'}
                </p>
              </div>
            </div>
            <div className="px-3.5 py-1.5 rounded-xl bg-white border border-emerald-300 text-lg font-black tracking-[0.2em] text-emerald-800">
              {order.delivery_otp}
            </div>
          </div>
        )}

        {/* Map + ETA */}
        {mapPoints.length > 0 && (
          <div className="space-y-2">
            <div className="flex items-center justify-between text-xs font-bold text-slate-700">
              <span>
                {tracking?.gps_status === 'LIVE' || tracking?.runner_latitude != null
                  ? isHi
                    ? 'लाइव डिलीवरी ट्रैकिंग'
                    : 'Live Delivery Tracking'
                  : isHi
                  ? 'ऑर्डर रूट मानचित्र'
                  : 'Order Route Map'}
              </span>
              {tracking?.estimated_arrival_minutes != null && !isClosed && (
                <span className="px-2.5 py-0.5 rounded-full bg-blue-50 text-blue-700 border border-blue-200">
                  ETA ~{tracking.estimated_arrival_minutes} min
                  {tracking.remaining_distance_km != null ? ` (${tracking.remaining_distance_km.toFixed(1)} km)` : ''}
                </span>
              )}
            </div>
            <LeafletMap
              center={[mapPoints[0].lat, mapPoints[0].lng]}
              points={mapPoints}
              connectRoute={mapPoints.length >= 2}
              className="h-52 w-full rounded-2xl overflow-hidden border border-slate-200"
            />
          </div>
        )}

        {/* Items & Totals */}
        <div className="p-3.5 rounded-2xl border border-slate-200 bg-slate-50 space-y-2 text-xs">
          <p className="font-extrabold text-slate-800">{isHi ? 'ऑर्डर आइटम' : 'Items Ordered'}</p>
          {(order.items || []).map((it) => (
            <div key={it.id} className="flex justify-between text-slate-700">
              <span>
                {isHi ? it.name_hi : it.name_en} × {it.quantity} ({it.unit})
              </span>
              <span className="font-bold text-slate-900">{formatInr(it.total_price)}</span>
            </div>
          ))}
          <div className="border-t border-slate-200 pt-2 flex justify-between font-extrabold text-slate-900 text-sm">
            <span>
              {isHi ? 'कुल राशि' : 'Total'} ({order.payment_method} • {order.payment_status})
            </span>
            <span>{formatInr(order.total_amount)}</span>
          </div>
        </div>

        {/* Actions: Cancel / Switch to COD / Post-delivery Issue */}
        {actionError && (
          <div className="flex items-start gap-2 p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-red-700">
            <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{actionError}</span>
          </div>
        )}
        {issueSuccess && (
          <div className="flex items-center gap-2 p-3 rounded-xl bg-emerald-50 border border-emerald-200 text-xs font-bold text-emerald-800">
            <ShieldCheck className="w-4 h-4" />
            <span>{issueSuccess}</span>
          </div>
        )}

        <div className="flex flex-wrap gap-2">
          {canCancel && (
            <button
              type="button"
              disabled={busyAction}
              onClick={handleCancelOrder}
              className="px-4 py-2 rounded-xl bg-red-600 hover:bg-red-700 text-white text-xs font-extrabold disabled:opacity-50"
            >
              {isHi ? `ऑर्डर रद्द करें (${cancelRemainingSec}s शेष)` : `Cancel Order (${cancelRemainingSec}s left)`}
            </button>
          )}
          {order.payment_method === 'ONLINE' && order.payment_status !== 'PAID' && !isClosed && (
            <button
              type="button"
              disabled={busyAction}
              onClick={handleSwitchToCod}
              className="px-4 py-2 rounded-xl bg-amber-600 hover:bg-amber-700 text-white text-xs font-extrabold disabled:opacity-50"
            >
              {isHi ? 'कैश ऑन डिलीवरी (COD) में बदलें' : 'Switch to Cash on Delivery (COD)'}
            </button>
          )}
          {withinIssueWindow && (
            <button
              type="button"
              onClick={() => setShowIssueForm((v) => !v)}
              className="px-4 py-2 rounded-xl border border-slate-300 bg-white hover:bg-slate-50 text-slate-800 text-xs font-extrabold"
            >
              {isHi ? 'खराब/कम सामान रिपोर्ट करें (2 घंटे विंडो)' : 'Report Issue / Replacement (2h window)'}
            </button>
          )}
        </div>

        {showIssueForm && (
          <form onSubmit={handleSubmitIssue} className="p-3.5 rounded-2xl border border-amber-200 bg-amber-50 space-y-2.5">
            <div className="flex gap-2">
              <button
                type="button"
                onClick={() => setIssueAction('REPLACE')}
                className={`flex-1 py-1.5 rounded-lg text-xs font-bold border ${issueAction === 'REPLACE' ? 'bg-amber-600 text-white border-amber-600' : 'bg-white text-slate-700 border-slate-200'}`}
              >
                {isHi ? 'सामान बदलें (Replacement)' : 'Replacement'}
              </button>
              <button
                type="button"
                onClick={() => setIssueAction('REFUND')}
                className={`flex-1 py-1.5 rounded-lg text-xs font-bold border ${issueAction === 'REFUND' ? 'bg-amber-600 text-white border-amber-600' : 'bg-white text-slate-700 border-slate-200'}`}
              >
                {isHi ? 'रिफंड अनुरोध (Refund)' : 'Refund'}
              </button>
            </div>
            <textarea
              rows={2}
              required
              value={issueReason}
              onChange={(e) => setIssueReason(e.target.value)}
              placeholder={isHi ? 'कृपया समस्या का विवरण लिखें...' : 'Describe missing, damaged or spoiled item...'}
              className="w-full px-3 py-2 rounded-xl border border-amber-300 bg-white text-xs outline-none"
            />
            <button
              type="submit"
              disabled={busyAction}
              className="px-4 py-2 rounded-xl bg-slate-900 text-white text-xs font-extrabold flex items-center gap-1.5"
            >
              {busyAction && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
              {isHi ? 'अनुरोध सबमिट करें' : 'Submit Issue Request'}
            </button>
          </form>
        )}

        {/* Order Chat with Delivery Runner / Store */}
        {!isClosed && (
          <div className="border-t border-slate-200 pt-3 space-y-2.5">
            <p className="text-xs font-extrabold text-slate-800 flex items-center gap-1.5">
              <MessageSquare className="w-4 h-4 text-emerald-600" />
              {isHi ? 'ऑर्डर चैट (दुकान / डिलीवरी साथी)' : 'Live Order Chat (Store / Delivery Partner)'}
            </p>
            <div className="max-h-36 overflow-y-auto space-y-1.5 p-2.5 rounded-xl bg-slate-50 border border-slate-200">
              {messages.length === 0 ? (
                <p className="text-[11px] text-slate-400 text-center py-2">
                  {isHi ? 'अभी कोई संदेश नहीं है। लैंडमार्क या निर्देश भेजें।' : 'No messages yet. Share delivery landmark directions here.'}
                </p>
              ) : (
                messages.map((m) => (
                  <div
                    key={m.id}
                    className={`text-xs px-3 py-1.5 rounded-xl max-w-[85%] ${
                      m.sender_role === 'customer'
                        ? 'ml-auto bg-emerald-600 text-white'
                        : 'bg-white border border-slate-200 text-slate-800'
                    }`}
                  >
                    <div className="text-[10px] opacity-75 font-bold uppercase">{m.sender_role}</div>
                    <div>{m.message}</div>
                  </div>
                ))
              )}
            </div>
            <form onSubmit={handleSendMessage} className="flex gap-2">
              <input
                type="text"
                value={msgText}
                onChange={(e) => setMsgText(e.target.value)}
                placeholder={isHi ? 'संदेश लिखें...' : 'Write a message...'}
                className="flex-1 px-3 py-2 rounded-xl border border-slate-300 text-xs outline-none focus:ring-2 focus:ring-emerald-500"
              />
              <button
                type="submit"
                disabled={sendingMsg || !msgText.trim()}
                className="px-3.5 py-2 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-bold disabled:opacity-50"
              >
                <Send className="w-4 h-4" />
              </button>
            </form>
          </div>
        )}
      </div>
    </div>
  );
};

export default CustomerOrderDetailModal;
