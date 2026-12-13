import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  Camera,
  CheckCircle2,
  Clock,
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
  fileToBase64,
  formatInr,
  resolveMediaUrl,
  type OrderMessage,
  type OrderRecord,
  type OrderTrackingInfo,
  type PortalLang,
  type ReturnRequestRecord,
} from '../shared/apiClient';
import GoogleOrderMap from '../shared/GoogleOrderMap';
import type { MapMarkerPoint } from '../shared/LeafletMap';
import { StatusBadge } from '../shared/components';

interface RefundRecord {
  id: string;
  order_id: string;
  amount: number;
  status: string;
  refund_type: string;
  refund_method?: string | null;
  timeline_note?: string | null;
  gateway_refund_id?: string | null;
  failure_reason?: string | null;
  created_at?: string | null;
}

interface Props {
  order: OrderRecord | null;
  lang: PortalLang;
  onClose: () => void;
  onOrderUpdated: () => void;
  onOpenSupport?: (order: OrderRecord) => void;
}

export const CustomerOrderDetailModal: React.FC<Props> = ({
  order,
  lang,
  onClose,
  onOrderUpdated,
  onOpenSupport,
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
  const [issueReason, setIssueReason] = useState('DAMAGED_ITEM');
  const [issueQty, setIssueQty] = useState<number>(1);
  const [issueNotes, setIssueNotes] = useState('');
  const [issueAction, setIssueAction] = useState<'REFUND' | 'REPLACEMENT' | 'EXCHANGE'>('REFUND');
  const [issueItemId, setIssueItemId] = useState<string>('');
  const [reqSize, setReqSize] = useState('');
  const [reqColour, setReqColour] = useState('');
  const [statutoryEx, setStatutoryEx] = useState(false);
  const [evidenceUrls, setEvidenceUrls] = useState<string[]>([]);
  const [uploadingEvidence, setUploadingEvidence] = useState(false);
  const [orderReturns, setOrderReturns] = useState<ReturnRequestRecord[]>([]);
  const [orderRefunds, setOrderRefunds] = useState<RefundRecord[]>([]);
  const [issueSuccess, setIssueSuccess] = useState<string | null>(null);
  const [showReceipt, setShowReceipt] = useState(false);

  const orderId = order?.id;

  const refreshLive = useCallback(async () => {
    if (!orderId) return;
    try {
      const [trk, msgs, rets, refs] = await Promise.all([
        apiFetch<OrderTrackingInfo>('customer', `/orders/${orderId}/tracking`).catch(() => null),
        apiFetch<OrderMessage[]>('customer', `/orders/${orderId}/messages`).catch(() => []),
        apiFetch<ReturnRequestRecord[]>('customer', `/orders/${orderId}/returns`).catch(() => []),
        apiFetch<RefundRecord[]>('customer', `/payments/refunds/${orderId}`).catch(() => []),
      ]);
      if (trk) setTracking(trk);
      setMessages(Array.isArray(msgs) ? msgs : []);
      setOrderReturns(Array.isArray(rets) ? rets : []);
      setOrderRefunds(Array.isArray(refs) ? refs : []);
    } catch {
      // Non-fatal background refresh
    }
  }, [orderId]);

  useEffect(() => {
    if (!orderId) return;
    setActionError(null);
    setIssueSuccess(null);
    setShowIssueForm(false);
    setShowReceipt(false);
    setEvidenceUrls([]);
    setIssueQty(1);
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
  const maxItemWindowHours = Math.max(
    ...(order.items || []).map((it) => Number(it.return_window_hours || 24)),
    2
  );
  const withinIssueWindow =
    order.status === 'DELIVERED' &&
    deliveredAtMs > 0 &&
    nowMs - deliveredAtMs <= maxItemWindowHours * 60 * 60 * 1000;

  const isClosed = ['DELIVERED', 'CANCELLED', 'REJECTED', 'RETURNED'].includes((order.status || '').toUpperCase());

  const handleCancelOrder = async () => {
    setActionError(null);
    setBusyAction(true);
    try {
      await apiFetch('customer', `/orders/${order.id}/cancel`, {
        method: 'POST',
        body: JSON.stringify({ reason: 'Cancelled by customer within 2-minute free cancellation window' }),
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

  const handleUploadEvidence = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    setUploadingEvidence(true);
    setActionError(null);
    try {
      const b64 = await fileToBase64(file);
      const mime = file.type || 'image/jpeg';
      const up = await apiFetch<{ attachment_url: string }>('customer', '/support/upload-evidence', {
        method: 'POST',
        body: JSON.stringify({ data_url: `data:${mime};base64,${b64}`, filename: file.name }),
      });
      if (up?.attachment_url) {
        setEvidenceUrls((prev) => [...prev, up.attachment_url]);
      }
    } catch (err) {
      setActionError(err instanceof Error ? err.message : 'Failed to upload evidence photo');
    } finally {
      setUploadingEvidence(false);
      e.target.value = '';
    }
  };

  const handleSubmitIssue = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!order) return;
    setBusyAction(true);
    setActionError(null);
    setIssueSuccess(null);
    try {
      const targetItem = (order.items || []).find((i) => i.id === issueItemId) || order.items?.[0];
      const qty = Math.max(1, Math.min(issueQty, targetItem?.quantity || 99));
      await apiFetch('customer', `/orders/${order.id}/returns`, {
        method: 'POST',
        body: JSON.stringify({
          order_item_id: targetItem?.id,
          product_id: targetItem?.product_id,
          quantity: qty,
          request_type: issueAction,
          complaint_subtype: issueReason,
          reason: issueReason,
          notes: issueNotes.trim() || undefined,
          evidence_urls: evidenceUrls,
          requested_size: reqSize.trim() || undefined,
          requested_colour: reqColour.trim() || undefined,
          statutory_exception: statutoryEx,
        }),
      });
      setIssueSuccess(
        isHi
          ? 'आपका शिकायत / वापसी अनुरोध दर्ज हो गया है। एडमिन समीक्षा के बाद रिफंड सीधे मूल पेमेंट माध्यम में जाएगा।'
          : 'Return / Complaint submitted for review. Approved online refunds go directly back to your original payment source.'
      );
      setIssueNotes('');
      setReqSize('');
      setReqColour('');
      setEvidenceUrls([]);
      setIssueQty(1);
      setShowIssueForm(false);
      await refreshLive();
    } catch (err) {
      setActionError(err instanceof Error ? err.message : 'Failed to submit return/exchange request');
    } finally {
      setBusyAction(false);
    }
  };

  const mapPoints: MapMarkerPoint[] = [];
  const sLat = tracking?.store_latitude ?? order.store_latitude;
  const sLng = tracking?.store_longitude ?? order.store_longitude;
  const dLat = tracking?.destination_latitude ?? tracking?.delivery_latitude ?? order.delivery_latitude;
  const dLng = tracking?.destination_longitude ?? tracking?.delivery_longitude ?? order.delivery_longitude;
  const rLat = tracking?.runner_latitude;
  const rLng = tracking?.runner_longitude;

  if (sLat != null && sLng != null) {
    mapPoints.push({ lat: sLat, lng: sLng, label: order.store_name, kind: 'store' });
  }
  if (rLat != null && rLng != null && rLat >= -90 && rLat <= 90 && rLng >= -180 && rLng <= 180) {
    mapPoints.push({ lat: rLat, lng: rLng, label: tracking?.runner_name || 'Delivery Partner (Bike)', kind: 'runner' });
  }
  if (dLat != null && dLng != null) {
    mapPoints.push({ lat: dLat, lng: dLng, label: isHi ? 'आपका घर' : 'You', kind: 'customer' });
  }
  const rawRemainingKm = tracking?.remaining_distance_km;
  const validRemainingKm =
    rawRemainingKm != null && Number.isFinite(rawRemainingKm) && rawRemainingKm >= 0 && rawRemainingKm <= 50
      ? rawRemainingKm
      : null;
  const gpsAgeSec = tracking?.gps_age_seconds ?? null;
  const isGpsStale =
    tracking?.gps_status === 'STALE' || (gpsAgeSec != null && gpsAgeSec > 300);
  const runnerPhone = tracking?.runner_phone || order.runner_phone;
  const formatTimelineTitle = (rawTitle: string) =>
    isHi ? rawTitle : rawTitle.replace(/\s*\([^)]*[\u0900-\u097F]+[^)]*\)/g, '').trim();
  const formatOrderDateTime = (iso?: string | null) => {
    if (!iso) return null;
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return null;
    return d.toLocaleString(isHi ? 'hi-IN' : 'en-IN', {
      day: 'numeric',
      month: 'short',
      year: 'numeric',
      hour: '2-digit',
      minute: '2-digit',
    });
  };
  const orderPlacedLabel = formatOrderDateTime(order.placed_at);
  const lastUpdatedIso = tracking?.last_location_updated_at || tracking?.location_timestamp;
  const lastUpdatedLabel = formatOrderDateTime(lastUpdatedIso);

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
              {order.food_prep_status && (
                <span className="px-2 py-0.5 rounded-full bg-orange-50 text-orange-800 border border-orange-200 text-[10px] font-extrabold">
                  Kitchen: {order.food_prep_status}
                  {order.estimated_prep_minutes ? ` (~${order.estimated_prep_minutes}m)` : ''}
                </span>
              )}
            </div>
            <p className="text-xs text-slate-500 mt-0.5">
              {order.store_name}
              {orderPlacedLabel ? ` • ${isHi ? 'ऑर्डर समय:' : 'Placed:'} ${orderPlacedLabel}` : ''}
            </p>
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
                    ? 'ऑनलाइन पेमेंट हो चुका ✓'
                    : 'Paid Online ✓'}
                </p>
              </div>
            </div>
            <div className="px-3.5 py-1.5 rounded-xl bg-white border border-emerald-300 text-lg font-black tracking-[0.2em] text-emerald-800">
              {order.delivery_otp}
            </div>
          </div>
        )}

        {/* Map + Horizontal ETA & Distance */}
        {mapPoints.length > 0 && (
          <div className="space-y-2">
            <div className="flex items-center justify-between gap-2 text-xs font-bold text-slate-700">
              <span>
                {tracking?.gps_status === 'LIVE' && tracking?.runner_latitude != null
                  ? isHi
                    ? 'लाइव डिलीवरी ट्रैकिंग'
                    : 'Live Delivery Tracking'
                  : isHi
                  ? 'ऑर्डर रूट मानचित्र'
                  : 'Order Route Map'}
              </span>
              {lastUpdatedLabel && !isClosed && (
                <span className="text-[10px] font-semibold text-slate-500">
                  {isHi ? `अपडेट ${lastUpdatedLabel}` : `Updated ${lastUpdatedLabel}`}
                </span>
              )}
            </div>
            {!isClosed && (
              <div className="grid grid-cols-2 gap-2">
                <div className="px-3 py-2 rounded-xl bg-emerald-50 border border-emerald-200 flex items-center justify-between gap-1.5">
                  <span className="text-[11px] font-semibold text-emerald-900">
                    {isHi ? 'अनुमानित समय' : 'Estimated Arrival'}
                  </span>
                  <span className="text-xs font-extrabold text-emerald-800">
                    {!isGpsStale && tracking?.estimated_arrival_minutes != null
                      ? `~${tracking.estimated_arrival_minutes} min`
                      : isHi
                      ? 'अपडेट हो रहा है'
                      : 'Updating'}
                  </span>
                </div>
                <div className="px-3 py-2 rounded-xl bg-blue-50 border border-blue-200 flex items-center justify-between gap-1.5">
                  <span className="text-[11px] font-semibold text-blue-900">
                    {isHi ? 'शेष दूरी' : 'Distance'}
                  </span>
                  <span className="text-xs font-extrabold text-blue-800">
                    {validRemainingKm != null
                      ? `${validRemainingKm.toFixed(1)} km`
                      : isHi
                      ? 'प्रतीक्षा'
                      : 'Awaiting GPS'}
                  </span>
                </div>
              </div>
            )}
            {(tracking?.runner_name || order.runner_name || runnerPhone) && !isClosed && (
              <div className="flex items-center justify-between gap-2 px-3 py-2 rounded-xl bg-slate-50 border border-slate-200 text-xs">
                <span className="font-bold text-slate-800 truncate">
                  {isHi ? 'डिलीवरी पार्टनर:' : 'Delivery Partner:'} {tracking?.runner_name || order.runner_name || 'Assigned'}
                </span>
                {runnerPhone && (
                  <a
                    href={`tel:${runnerPhone}`}
                    className="px-2.5 py-1 rounded-lg bg-[#0C8346] text-white font-bold text-[11px] shrink-0"
                  >
                    {isHi ? 'कॉल करें' : 'Call Rider'}
                  </a>
                )}
              </div>
            )}
            <GoogleOrderMap
              center={[mapPoints[0].lat, mapPoints[0].lng]}
              points={mapPoints}
              routePoints={tracking?.route_points}
              connectRoute={Boolean(tracking?.route_points && tracking.route_points.length >= 2)}
              className="h-52 w-full rounded-2xl overflow-hidden border border-slate-200"
            />
          </div>
        )}

        {/* Items & Totals */}
        <div className="p-3.5 rounded-2xl border border-slate-200 bg-slate-50 space-y-2 text-xs">
          <p className="font-extrabold text-slate-800">{isHi ? 'ऑर्डर आइटम' : 'Items Ordered'}</p>
          {(order.items || []).map((it) => (
            <div key={it.id} className="flex justify-between gap-2 text-slate-700 border-b border-slate-100 pb-1.5 last:border-b-0 last:pb-0">
              <div className="min-w-0">
                <div className="font-semibold text-slate-800">
                  {isHi ? it.name_hi : it.name_en} × {it.quantity} ({it.unit})
                </div>
                {it.selected_variant_label && (
                  <div className="text-[11px] text-emerald-700 font-semibold">Option: {it.selected_variant_label}</div>
                )}
                {it.selected_addons && it.selected_addons.length > 0 && (
                  <div className="text-[11px] text-slate-500">
                    + {it.selected_addons.map((a) => a.name).join(', ')}
                  </div>
                )}
                {(it.device_serial_or_imei || it.device_serial_masked) && (
                  <div className="text-[11px] text-slate-500 font-mono">
                    Serial/IMEI: {it.device_serial_or_imei || it.device_serial_masked}
                  </div>
                )}
              </div>
              <span className="font-bold text-slate-900 shrink-0">{formatInr(it.total_price)}</span>
            </div>
          ))}
          <div className="border-t border-slate-200 pt-2 flex justify-between font-extrabold text-slate-900 text-sm">
            <span>
              {isHi ? 'कुल बिल' : 'Total'} ({order.payment_submethod || order.payment_method} • {order.payment_status})
            </span>
            <span>{formatInr(order.total_amount)}</span>
          </div>
          {isClosed && (
            <div className="pt-2">
              <button
                type="button"
                onClick={() => setShowReceipt((v) => !v)}
                className="w-full py-2 px-3 rounded-xl border border-[#0C8346] text-[#0C8346] bg-white hover:bg-[#0C8346]/5 text-xs font-extrabold"
              >
                {showReceipt
                  ? isHi
                    ? 'रसीद छिपाएँ'
                    : 'Hide Receipt'
                  : isHi
                  ? 'रसीद देखें'
                  : 'View Receipt'}
              </button>
              {showReceipt && (
                <div className="mt-2 p-3 rounded-xl bg-white border border-slate-200 space-y-1 text-[11px] text-slate-700">
                  <div className="font-extrabold text-slate-900 flex justify-between">
                    <span>{isHi ? 'ऑर्डर रसीद' : 'Order Receipt'}</span>
                    <span>#{order.order_id || order.id.slice(0, 8)}</span>
                  </div>
                  <div className="flex justify-between">
                    <span>{isHi ? 'सामान का कुल' : 'Item Total'}</span>
                    <span>{formatInr(order.subtotal)}</span>
                  </div>
                  <div className="flex justify-between">
                    <span>{isHi ? 'डिलीवरी शुल्क' : 'Delivery Partner Fee'}</span>
                    <span>{formatInr(order.delivery_fee)}</span>
                  </div>
                  <div className="flex justify-between">
                    <span>{isHi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee'}</span>
                    <span>{formatInr(order.platform_fee)}</span>
                  </div>
                  {(order.cod_fee || 0) > 0 && (
                    <div className="flex justify-between">
                      <span>{isHi ? 'कैश हैंडलिंग शुल्क' : 'COD Fee'}</span>
                      <span>{formatInr(order.cod_fee)}</span>
                    </div>
                  )}
                  <div className="border-t border-slate-200 pt-1 flex justify-between font-extrabold text-slate-900">
                    <span>{isHi ? 'भुगतान राशि' : 'Total Paid'}</span>
                    <span>{formatInr(order.total_amount)}</span>
                  </div>
                  {order.delivery_address && (
                    <div className="text-[10px] text-slate-500 pt-1">
                      {isHi ? 'पता:' : 'Delivered to:'} {order.delivery_address}
                    </div>
                  )}
                </div>
              )}
            </div>
          )}
        </div>

        {(orderRefunds.length > 0 || (order.refund_amount || 0) > 0 || order.refund_status) && (
          <div className="p-3.5 rounded-2xl border border-emerald-200 bg-emerald-50/80 space-y-2 text-xs">
            <div className="flex items-center justify-between gap-2">
              <p className="font-extrabold text-emerald-950 flex items-center gap-1.5">
                <CheckCircle2 className="w-4 h-4 text-emerald-700" />
                {isHi ? 'रिफंड विवरण (मूल माध्यम में)' : 'Refund Details (Original Payment Source)'}
              </p>
              {order.refund_status && <StatusBadge status={order.refund_status} lang={lang} />}
            </div>
            {orderRefunds.length > 0 ? (
              orderRefunds.map((rf) => (
                <div key={rf.id} className="p-2.5 rounded-xl bg-white border border-emerald-200 space-y-1">
                  <div className="flex items-center justify-between font-bold text-slate-900">
                    <span>{formatInr(rf.amount)} • {rf.refund_type}</span>
                    <StatusBadge status={rf.status} lang={lang} />
                  </div>
                  <div className="text-[11px] text-slate-600">
                    {isHi ? 'माध्यम:' : 'Destination:'}{' '}
                    <strong>{rf.refund_method || order.refund_method || (order.payment_method === 'ONLINE' ? 'Original Razorpay UPI/Card/Bank' : 'Manual COD Admin Settlement')}</strong>
                  </div>
                  {rf.gateway_refund_id && (
                    <div className="text-[11px] font-mono text-slate-600">
                      {isHi ? 'रिफंड रेफरेंस ID:' : 'Refund Ref ID:'} {rf.gateway_refund_id}
                    </div>
                  )}
                  {(rf.timeline_note || order.refund_timeline) && (
                    <div className="text-[11px] text-emerald-700 font-semibold">
                      {isHi ? 'संभावित समय:' : 'Timeline:'} {rf.timeline_note || order.refund_timeline}
                    </div>
                  )}
                  {rf.failure_reason && (
                    <div className="text-[11px] text-red-700 font-semibold">
                      {isHi ? 'समस्या:' : 'Issue:'} {rf.failure_reason}
                    </div>
                  )}
                </div>
              ))
            ) : (
              <div className="p-2.5 rounded-xl bg-white border border-emerald-200 space-y-1">
                <div className="font-bold text-slate-900">
                  {formatInr(order.refund_amount || order.total_amount)} • {order.refund_method || order.payment_method}
                </div>
                {order.razorpay_refund_id && (
                  <div className="text-[11px] font-mono text-slate-600">Ref: {order.razorpay_refund_id}</div>
                )}
                {order.refund_timeline && (
                  <div className="text-[11px] text-emerald-700">{order.refund_timeline}</div>
                )}
              </div>
            )}
          </div>
        )}

        {orderReturns.length > 0 && (
          <div className="p-3.5 rounded-2xl border border-amber-200 bg-amber-50/70 space-y-2 text-xs">
            <p className="font-extrabold text-amber-950">
              {isHi ? 'रिटर्न व शिकायत अनुरोध' : 'Return / Complaint Requests'}
            </p>
            {orderReturns.map((rr) => (
              <div key={rr.id} className="p-2.5 rounded-xl bg-white border border-amber-200 space-y-1.5">
                <div className="flex justify-between items-center gap-2 font-bold">
                  <span>{rr.request_type} • {(rr.complaint_subtype || rr.reason).replace(/_/g, ' ')} (×{rr.quantity})</span>
                  <StatusBadge status={rr.status} lang={lang} />
                </div>
                {(rr.refund_amount || 0) > 0 && (
                  <div className="text-[11px] font-bold text-emerald-800">
                    {isHi ? 'रिफंड राशि:' : 'Refund Amount:'} {formatInr(rr.refund_amount)}
                    {rr.gateway_refund_id ? ` • Ref: ${rr.gateway_refund_id}` : ''}
                  </div>
                )}
                {rr.responsibility && (
                  <div className="text-[11px] text-slate-600">
                    {isHi ? 'जिम्मेदारी:' : 'Resolution Responsibility:'} <strong>{rr.responsibility}</strong>
                  </div>
                )}
                {(rr.requested_size || rr.requested_colour) && (
                  <div className="text-[11px] text-slate-600">
                    Requested: {[rr.requested_size, rr.requested_colour].filter(Boolean).join(' / ')}
                  </div>
                )}
                {rr.pickup_otp && (
                  <div className="text-[11px] font-bold text-emerald-700">Pickup PIN: {rr.pickup_otp}</div>
                )}
                {rr.exchange_delivery_otp && (
                  <div className="text-[11px] font-bold text-teal-700">Exchange Delivery PIN: {rr.exchange_delivery_otp}</div>
                )}
                {rr.evidence_urls && rr.evidence_urls.length > 0 && (
                  <div className="flex flex-wrap gap-1.5 pt-1">
                    {rr.evidence_urls.map((u, idx) => (
                      <img key={idx} src={resolveMediaUrl(u)} alt="Evidence" className="w-12 h-12 rounded-lg object-cover border border-slate-200" />
                    ))}
                  </div>
                )}
              </div>
            ))}
          </div>
        )}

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

        <div className="flex flex-wrap gap-2 items-center">
          {canCancel && (
            <button
              id="cancel-order-btn"
              type="button"
              disabled={busyAction}
              onClick={handleCancelOrder}
              className="min-h-[48px] px-4 py-2 rounded-xl bg-red-600 hover:bg-red-700 text-white text-xs font-extrabold disabled:opacity-50"
            >
              {isHi ? `ऑर्डर रद्द करें (${cancelRemainingSec}s शेष)` : `Cancel Order (${cancelRemainingSec}s left)`}
            </button>
          )}
          {!canCancel && !isClosed && (
            <div className="w-full p-2.5 rounded-xl bg-slate-100 border border-slate-200 flex items-center justify-between gap-2 text-[11px] text-slate-700">
              <span>
                {isHi
                  ? '2 मिनट की मुफ्त कैंसिलेशन अवधि समाप्त हो गई है।'
                  : '2-minute free self-cancellation window has ended.'}
              </span>
              {onOpenSupport && (
                <button
                  type="button"
                  onClick={() => onOpenSupport(order)}
                  className="px-2.5 py-1 rounded-lg bg-slate-900 text-white font-bold shrink-0"
                >
                  {isHi ? 'सहायता (Support)' : 'Contact Support'}
                </button>
              )}
            </div>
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
          {(withinIssueWindow ||
            order.status === 'DELIVERED' ||
            ['RUNNER_ASSIGNED', 'PICKED_UP', 'OUT_FOR_DELIVERY'].includes((order.status || '').toUpperCase())) && (
            <button
              type="button"
              onClick={() => setShowIssueForm((v) => !v)}
              className="px-4 py-2 rounded-xl border border-amber-400 bg-amber-50 hover:bg-amber-100 text-amber-900 text-xs font-extrabold"
            >
              {isHi ? 'रिटर्न / शिकायत / रिफंड अनुरोध' : 'Report Issue / Request Return & Refund'}
            </button>
          )}
        </div>

        {showIssueForm && (
          <form onSubmit={handleSubmitIssue} className="p-3.5 rounded-2xl border border-amber-200 bg-amber-50 space-y-2.5">
            {(order.items || []).length > 0 && (
              <div className="grid grid-cols-1 sm:grid-cols-3 gap-2">
                <select
                  value={issueItemId || order.items?.[0]?.id || ''}
                  onChange={(e) => {
                    setIssueItemId(e.target.value);
                    setIssueQty(1);
                  }}
                  className="sm:col-span-2 w-full px-3 py-2 rounded-xl border border-amber-300 bg-white text-xs font-semibold"
                >
                  {(order.items || []).map((it) => (
                    <option key={it.id} value={it.id}>
                      {isHi ? it.name_hi : it.name_en} ×{it.quantity} ({it.return_window_hours || 24}h)
                    </option>
                  ))}
                </select>
                <div className="flex items-center justify-between px-3 py-1.5 rounded-xl border border-amber-300 bg-white text-xs font-bold">
                  <span>{isHi ? 'मात्रा:' : 'Qty:'}</span>
                  <div className="flex items-center gap-2">
                    <button
                      type="button"
                      onClick={() => setIssueQty((q) => Math.max(1, q - 1))}
                      className="w-6 h-6 rounded bg-slate-100 font-black"
                    >
                      -
                    </button>
                    <span>{issueQty}</span>
                    <button
                      type="button"
                      onClick={() => {
                        const t = (order.items || []).find((i) => i.id === issueItemId) || order.items?.[0];
                        setIssueQty((q) => Math.min(t?.quantity || 99, q + 1));
                      }}
                      className="w-6 h-6 rounded bg-slate-100 font-black"
                    >
                      +
                    </button>
                  </div>
                </div>
              </div>
            )}
            <div className="flex gap-2">
              <button
                type="button"
                onClick={() => setIssueAction('REFUND')}
                className={`flex-1 py-1.5 rounded-lg text-xs font-bold border ${issueAction === 'REFUND' ? 'bg-amber-600 text-white border-amber-600' : 'bg-white text-slate-700 border-slate-200'}`}
              >
                {isHi ? 'रिटर्न व रिफंड' : 'Refund'}
              </button>
              <button
                type="button"
                onClick={() => setIssueAction('REPLACEMENT')}
                className={`flex-1 py-1.5 rounded-lg text-xs font-bold border ${issueAction === 'REPLACEMENT' ? 'bg-amber-600 text-white border-amber-600' : 'bg-white text-slate-700 border-slate-200'}`}
              >
                {isHi ? 'नया बदलें' : 'Replacement'}
              </button>
              <button
                type="button"
                onClick={() => setIssueAction('EXCHANGE')}
                className={`flex-1 py-1.5 rounded-lg text-xs font-bold border ${issueAction === 'EXCHANGE' ? 'bg-amber-600 text-white border-amber-600' : 'bg-white text-slate-700 border-slate-200'}`}
              >
                {isHi ? 'साइज/विकल्प' : 'Exchange'}
              </button>
            </div>
            <select
              value={issueReason}
              onChange={(e) => setIssueReason(e.target.value)}
              className="w-full px-3 py-2 rounded-xl border border-amber-300 bg-white text-xs font-semibold"
            >
              <option value="MISSING_ITEM">{isHi ? 'सामान पैकेट से गायब है' : 'Missing Item from Order'}</option>
              <option value="QUANTITY_MISMATCH">{isHi ? 'कम मात्रा / वजन कम मिला' : 'Wrong / Less Quantity'}</option>
              <option value="WRONG_ITEM">{isHi ? 'गलत सामान आ गया' : 'Wrong Item Delivered'}</option>
              <option value="DAMAGED_ITEM">{isHi ? 'टूटा / खराब पैकेट' : 'Damaged / Spilled Item'}</option>
              <option value="EXPIRED_ITEM">{isHi ? 'बासी / एक्सपायर सामान' : 'Expired / Spoiled Item'}</option>
              <option value="DELIVERY_ISSUE">{isHi ? 'डिलीवरी से जुड़ी समस्या' : 'Delivery Issue'}</option>
              <option value="SIZE_MISMATCH">{isHi ? 'साइज / फिट सही नहीं है' : 'Size / Fit Issue'}</option>
              <option value="QUALITY_ISSUE">{isHi ? 'गुणवत्ता में कमी' : 'Quality / Defective Issue'}</option>
            </select>
            {issueAction === 'EXCHANGE' && (
              <div className="grid grid-cols-2 gap-2">
                <input
                  type="text"
                  value={reqSize}
                  onChange={(e) => setReqSize(e.target.value)}
                  placeholder={isHi ? 'नया साइज (जैसे L / 9)' : 'Requested size (e.g. L / 9)'}
                  className="px-3 py-1.5 rounded-xl border border-amber-300 bg-white text-xs"
                />
                <input
                  type="text"
                  value={reqColour}
                  onChange={(e) => setReqColour(e.target.value)}
                  placeholder={isHi ? 'नया रंग (ज़रूरी नहीं)' : 'Colour (optional)'}
                  className="px-3 py-1.5 rounded-xl border border-amber-300 bg-white text-xs"
                />
              </div>
            )}
            <textarea
              rows={2}
              value={issueNotes}
              onChange={(e) => setIssueNotes(e.target.value)}
              placeholder={isHi ? 'समस्या विस्तार से लिखें (गायब सामान, कम वजन, टूटा या एक्सपायर)...' : 'Describe issue (missing item, wrong qty, damaged, expired)...'}
              className="w-full px-3 py-2 rounded-xl border border-amber-300 bg-white text-xs outline-none"
            />
            <div className="space-y-1.5">
              <label className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl border border-amber-300 bg-white text-xs font-bold text-slate-800 cursor-pointer hover:bg-amber-100">
                {uploadingEvidence ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <Camera className="w-3.5 h-3.5 text-amber-700" />}
                <span>{isHi ? 'फोटो सबूत अपलोड करें (पैकेट/बिल/सामान)' : 'Upload Photo Evidence'}</span>
                <input type="file" accept="image/*" onChange={handleUploadEvidence} className="hidden" disabled={uploadingEvidence} />
              </label>
              {evidenceUrls.length > 0 && (
                <div className="flex flex-wrap gap-1.5">
                  {evidenceUrls.map((u, idx) => (
                    <img key={idx} src={resolveMediaUrl(u)} alt="Uploaded evidence" className="w-12 h-12 rounded-lg object-cover border border-amber-300" />
                  ))}
                </div>
              )}
            </div>
            <label className="flex items-center gap-2 text-[11px] text-slate-700 cursor-pointer">
              <input
                type="checkbox"
                checked={statutoryEx}
                onChange={(e) => setStatutoryEx(e.target.checked)}
              />
              {isHi ? 'खराब / एक्सपायर / गलत सामान पर खास नियम से वापसी का दावा' : 'Statutory defect / wrong / expired item exception'}
            </label>
            <button
              type="submit"
              disabled={busyAction || uploadingEvidence}
              className="px-4 py-2 rounded-xl bg-slate-900 text-white text-xs font-extrabold flex items-center gap-1.5 disabled:opacity-50"
            >
              {busyAction && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
              {isHi ? 'अनुरोध सबमिट करें' : 'Submit Complaint / Return Request'}
            </button>
          </form>
        )}

        {(order.timeline || []).length > 0 && (
          <div className="border-t border-slate-200 pt-3 space-y-2">
            <p className="text-xs font-extrabold text-slate-800 flex items-center gap-1.5">
              <Clock className="w-4 h-4 text-emerald-700" />
              {isHi ? 'ऑर्डर टाइमलाइन' : 'Order Timeline'}
            </p>
            <div className="space-y-1.5">
              {(order.timeline || []).map((ev, i) => (
                <div key={i} className="flex items-start justify-between gap-2 text-[11px] text-slate-700 bg-slate-50 px-2.5 py-1.5 rounded-lg border border-slate-200">
                  <div>
                    <div className="font-bold text-slate-900">{formatTimelineTitle(ev.title)}</div>
                    {ev.description && <div className="text-slate-500">{ev.description}</div>}
                  </div>
                  {ev.timestamp && (
                    <span className="text-[10px] text-slate-400 shrink-0">
                      {new Date(ev.timestamp).toLocaleString(isHi ? 'hi-IN' : 'en-IN', {
                        day: 'numeric',
                        month: 'short',
                        hour: '2-digit',
                        minute: '2-digit',
                      })}
                    </span>
                  )}
                </div>
              ))}
            </div>
          </div>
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
                  {isHi ? 'अभी कोई मैसेज नहीं है। रास्ता या पास की पहचान लिखकर भेजें।' : 'No messages yet. Share delivery landmark directions here.'}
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
            <form onSubmit={handleSendMessage} className="flex gap-2 items-center">
              <button
                type="button"
                title={isHi ? 'चैट में अपना स्थान साझा करें' : 'Share location in chat'}
                onClick={() => {
                  const area = order.delivery_village || order.delivery_address || 'Delivery Location';
                  const confirmShare = window.confirm(
                    isHi
                      ? `क्या आप चैट में "${area}" साझा करना चाहते हैं?`
                      : `Share your readable area "${area}" with your delivery partner in chat?`
                  );
                  if (!confirmShare) return;
                  setMsgText((prev) => prev || (isHi ? `मेरा स्थान: ${area}` : `My landmark / area: ${area}`));
                }}
                className="p-2 rounded-xl border border-[#0C8346]/30 bg-[#0C8346]/10 text-[#0C8346] hover:bg-[#0C8346]/20 shrink-0 text-xs font-bold"
              >
                📍
              </button>
              <input
                type="text"
                value={msgText}
                onChange={(e) => setMsgText(e.target.value)}
                placeholder={isHi ? 'मैसेज लिखें...' : 'Write a message...'}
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
