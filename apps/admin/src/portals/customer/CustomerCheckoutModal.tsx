import React, { useEffect, useState } from 'react';
import {
  AlertCircle,
  Banknote,
  CheckCircle2,
  CreditCard,
  Loader2,
  MapPin,
  ShieldCheck,
  X,
} from 'lucide-react';
import {
  apiFetch,
  COD_HANDLING_FEE_INR,
  formatInr,
  PLATFORM_FEE_INR,
  type AddressItem,
  type CartPriceBreakdown,
  type OrderRecord,
  type PaymentGatewayStatus,
  type PortalLang,
  type PortalUser,
} from '../shared/apiClient';

export interface CartEntry {
  productId: string;
  storeId: string;
  storeName: string;
  nameEn: string;
  nameHi: string;
  unit: string;
  price: number;
  imageUrl?: string | null;
  quantity: number;
  maxStock: number;
}

interface RazorpaySuccessPayload {
  razorpay_order_id: string;
  razorpay_payment_id: string;
  razorpay_signature: string;
}

function loadRazorpayCheckoutScript(): Promise<boolean> {
  if (typeof window === 'undefined') return Promise.resolve(false);
  if ((window as unknown as { Razorpay?: unknown }).Razorpay) return Promise.resolve(true);
  return new Promise((resolve) => {
    const script = document.createElement('script');
    script.src = 'https://checkout.razorpay.com/v1/checkout.js';
    script.async = true;
    script.onload = () => resolve(true);
    script.onerror = () => resolve(false);
    document.body.appendChild(script);
  });
}

interface Props {
  open: boolean;
  lang: PortalLang;
  user: PortalUser | null;
  cart: CartEntry[];
  addresses: AddressItem[];
  selectedAddressId?: string;
  gatewayStatus: PaymentGatewayStatus | null;
  onClose: () => void;
  onOpenLocationPicker: () => void;
  onOrderSuccess: (order: OrderRecord) => void;
  onRequireLogin: () => void;
}

export const CustomerCheckoutModal: React.FC<Props> = ({
  open,
  lang,
  user,
  cart,
  addresses,
  selectedAddressId,
  gatewayStatus,
  onClose,
  onOpenLocationPicker,
  onOrderSuccess,
  onRequireLogin,
}) => {
  const isHi = lang === 'hi';
  const [addressId, setAddressId] = useState<string>(selectedAddressId || addresses[0]?.id || '');
  const [paymentMethod, setPaymentMethod] = useState<'COD' | 'ONLINE'>('COD');
  const [notes, setNotes] = useState('');
  const [breakdown, setBreakdown] = useState<CartPriceBreakdown | null>(null);
  const [syncing, setSyncing] = useState(false);
  const [placing, setPlacing] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (selectedAddressId) setAddressId(selectedAddressId);
    else if (addresses.length > 0 && !addresses.some((a) => a.id === addressId)) {
      const def = addresses.find((a) => a.is_default) || addresses[0];
      setAddressId(def.id);
    }
  }, [selectedAddressId, addresses, addressId]);

  const activeAddr = addresses.find((a) => a.id === addressId) || addresses[0] || null;
  const storeId = cart[0]?.storeId;

  useEffect(() => {
    if (!open || !storeId || cart.length === 0) return;
    let active = true;
    setSyncing(true);
    setError(null);
    apiFetch<CartPriceBreakdown>('customer', '/cart/sync', {
      method: 'POST',
      auth: Boolean(user),
      body: JSON.stringify({
        store_id: storeId,
        delivery_latitude: activeAddr?.latitude,
        delivery_longitude: activeAddr?.longitude,
        payment_method: paymentMethod,
        items: cart.map((c) => ({ product_id: c.productId, quantity: c.quantity })),
      }),
    })
      .then((res) => {
        if (active) setBreakdown(res);
      })
      .catch((err) => {
        if (active) setError(err instanceof Error ? err.message : 'Unable to verify delivery fee');
      })
      .finally(() => {
        if (active) setSyncing(false);
      });
    return () => {
      active = false;
    };
  }, [open, storeId, cart, activeAddr?.latitude, activeAddr?.longitude, paymentMethod, user]);

  if (!open) return null;

  const subtotal = breakdown?.subtotal ?? cart.reduce((s, it) => s + it.price * it.quantity, 0);
  const deliveryFee = breakdown?.delivery_fee ?? 15;
  const platformFee = breakdown?.platform_fee ?? PLATFORM_FEE_INR;
  const codFee = paymentMethod === 'COD' ? breakdown?.cod_fee ?? COD_HANDLING_FEE_INR : 0;
  const totalAmount = breakdown?.total_amount ?? subtotal + deliveryFee + platformFee + codFee;
  const onlineAvailable = gatewayStatus?.online_enabled !== false;

  const handlePlaceOrder = async () => {
    setError(null);
    if (!user) {
      onRequireLogin();
      return;
    }
    if (!activeAddr) {
      setError(isHi ? 'कृपया पहले एक डिलीवरी पता जोड़ें।' : 'Please select or add a delivery address first.');
      return;
    }
    if (breakdown && !breakdown.is_serviceable) {
      setError(breakdown.warning || (isHi ? 'यह पता दुकान के 8 किमी डिलीवरी क्षेत्र से बाहर है।' : 'Selected address is beyond the 8 km delivery radius.'));
      return;
    }

    setPlacing(true);
    try {
      const idempotencyKey = `web_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
      const created = await apiFetch<OrderRecord>('customer', '/orders', {
        method: 'POST',
        body: JSON.stringify({
          store_id: storeId,
          delivery_address_id: activeAddr.id,
          payment_method: paymentMethod,
          items: cart.map((c) => ({ product_id: c.productId, quantity: c.quantity })),
          customer_notes: notes.trim() || undefined,
          idempotency_key: idempotencyKey,
        }),
      });

      if (paymentMethod === 'COD') {
        onOrderSuccess(created);
        return;
      }

      // Online payment flow via Razorpay Checkout JS (loaded dynamically)
      const rzpOrder = await apiFetch<{
        razorpay_order_id: string;
        key_id: string;
        amount: number;
        currency: string;
      }>('customer', '/payments/razorpay/order', {
        method: 'POST',
        body: JSON.stringify({ order_id: created.id }),
      });

      const loaded = await loadRazorpayCheckoutScript();
      const RzpCtor = (window as unknown as {
        Razorpay?: new (opts: Record<string, unknown>) => { open: () => void };
      }).Razorpay;
      if (!loaded || !RzpCtor) {
        await apiFetch('customer', `/orders/${created.id}/switch-to-cod`, { method: 'POST' }).catch(() => null);
        onOrderSuccess({ ...created, payment_method: 'COD' });
        return;
      }

      const rzp = new RzpCtor({
        key: rzpOrder.key_id,
        amount: rzpOrder.amount,
        currency: rzpOrder.currency || 'INR',
        order_id: rzpOrder.razorpay_order_id,
        name: 'Apna GaonBazaar',
        description: `Order #${created.order_id || created.id.slice(0, 8)}`,
        prefill: {
          name: user.name || activeAddr.recipient_name,
          contact: user.phone,
        },
        theme: { color: '#0C8346' },
        handler: async (resp: RazorpaySuccessPayload) => {
          try {
            await apiFetch('customer', '/payments/razorpay/verify', {
              method: 'POST',
              body: JSON.stringify({
                order_id: created.id,
                razorpay_order_id: resp.razorpay_order_id,
                razorpay_payment_id: resp.razorpay_payment_id,
                razorpay_signature: resp.razorpay_signature,
              }),
            });
            onOrderSuccess({ ...created, payment_status: 'PAID' });
          } catch (vErr) {
            setError(vErr instanceof Error ? vErr.message : 'Payment verification failed');
            setPlacing(false);
          }
        },
        modal: {
          ondismiss: async () => {
            setError(
              isHi
                ? 'भुगतान पूरा नहीं हुआ। आप चाहें तो ऑर्डर टैब से "Cash on Delivery" में बदल सकते हैं।'
                : 'Payment cancelled. Your order is saved in Orders tab where you can retry or switch to COD.'
            );
            setPlacing(false);
          },
        },
      });
      rzp.open();
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Failed to place order');
      setPlacing(false);
    }
  };

  return (
    <div className="fixed inset-0 z-50 bg-slate-900/60 backdrop-blur-xs flex items-center justify-center p-3 sm:p-4 overflow-y-auto">
      <div className="bg-white rounded-3xl max-w-lg w-full p-5 sm:p-6 shadow-2xl border border-slate-200 max-h-[92vh] overflow-y-auto space-y-4">
        <div className="flex items-center justify-between border-b border-slate-100 pb-3">
          <div>
            <h2 className="text-base sm:text-lg font-extrabold text-slate-900">
              {isHi ? 'चेकआउट और भुगतान' : 'Checkout & Payment'}
            </h2>
            <p className="text-xs text-slate-500">{cart[0]?.storeName}</p>
          </div>
          <button type="button" onClick={onClose} className="p-1.5 rounded-lg text-slate-400 hover:bg-slate-100">
            <X className="w-5 h-5" />
          </button>
        </div>

        {/* 1. Delivery Address */}
        <div className="p-3.5 rounded-2xl border border-slate-200 bg-slate-50 space-y-2">
          <div className="flex items-center justify-between">
            <span className="text-xs font-extrabold text-slate-800 flex items-center gap-1.5">
              <MapPin className="w-4 h-4 text-emerald-600" />
              {isHi ? 'डिलीवरी का पता' : 'Delivery Address'}
            </span>
            <button
              type="button"
              onClick={onOpenLocationPicker}
              className="text-xs font-extrabold text-emerald-700 hover:underline"
            >
              {activeAddr ? (isHi ? 'बदलें' : 'Change') : isHi ? '+ नया पता जोड़ें' : '+ Add Address'}
            </button>
          </div>
          {activeAddr ? (
            <select
              value={activeAddr.id}
              onChange={(e) => setAddressId(e.target.value)}
              className="w-full px-3 py-2 rounded-xl border border-slate-300 bg-white text-xs font-bold text-slate-800"
            >
              {addresses.map((a) => (
                <option key={a.id} value={a.id}>
                  {a.title} — {a.village}, {a.block} ({a.phone})
                </option>
              ))}
            </select>
          ) : (
            <p className="text-xs text-amber-700 font-semibold">
              {isHi ? 'ऑर्डर करने के लिए कृपया पहले एक पता जोड़ें।' : 'Add a saved address to calculate exact distance & place your order.'}
            </p>
          )}
        </div>

        {/* 2. Payment Mode Selector (Aligned 1:1 with Flutter Checkout) */}
        <div className="space-y-2">
          <p className="text-xs font-extrabold uppercase tracking-wider text-slate-500">
            {isHi ? 'भुगतान का तरीका चुनें' : 'Select Payment Method'}
          </p>

          <button
            type="button"
            onClick={() => onlineAvailable && setPaymentMethod('ONLINE')}
            disabled={!onlineAvailable}
            className={`w-full p-3.5 rounded-2xl border-2 text-left flex items-center justify-between transition disabled:opacity-50 ${
              paymentMethod === 'ONLINE'
                ? 'border-[#0C8346] bg-[#0C8346]/5'
                : 'border-[#E5E7EB] bg-white hover:bg-slate-50'
            }`}
          >
            <div className="flex items-center gap-3">
              <div className="w-10 h-10 rounded-xl bg-[#0C8346]/10 text-[#0C8346] flex items-center justify-center">
                <CreditCard className="w-5 h-5" />
              </div>
              <div>
                <div className="text-xs sm:text-sm font-extrabold text-[#111827]">
                  {isHi ? 'ऑनलाइन UPI भुगतान (Razorpay)' : 'Pay Online (UPI via Razorpay)'}
                </div>
                <div className="text-[11px] font-semibold text-[#0C8346]">
                  {isHi ? 'GPay, PhonePe, Paytm व अन्य UPI • ₹0 हैंडलिंग शुल्क' : 'GPay, PhonePe, Paytm & UPI QR • ₹0 COD fee — Save ₹10!'}
                </div>
              </div>
            </div>
            {paymentMethod === 'ONLINE' && <CheckCircle2 className="w-5 h-5 text-[#0C8346] shrink-0" />}
          </button>

          <button
            type="button"
            onClick={() => setPaymentMethod('COD')}
            className={`w-full p-3.5 rounded-2xl border-2 text-left flex items-center justify-between transition ${
              paymentMethod === 'COD'
                ? 'border-[#0C8346] bg-[#0C8346]/5'
                : 'border-[#E5E7EB] bg-white hover:bg-slate-50'
            }`}
          >
            <div className="flex items-center gap-3">
              <div className="w-10 h-10 rounded-xl bg-amber-100 text-amber-700 flex items-center justify-center">
                <Banknote className="w-5 h-5" />
              </div>
              <div>
                <div className="text-xs sm:text-sm font-extrabold text-[#111827]">
                  {isHi ? 'कैश ऑन डिलीवरी (COD)' : 'Cash on Delivery (COD)'}
                </div>
                <div className="text-[11px] text-[#4B5563]">
                  {isHi ? `सामान मिलने पर नकद दें (+₹${COD_HANDLING_FEE_INR} हैंडलिंग शुल्क)` : `Pay cash on delivery (+₹${COD_HANDLING_FEE_INR} COD handling fee)`}
                </div>
              </div>
            </div>
            {paymentMethod === 'COD' && <CheckCircle2 className="w-5 h-5 text-[#0C8346] shrink-0" />}
          </button>
        </div>

        {/* Notes */}
        <div>
          <input
            type="text"
            value={notes}
            onChange={(e) => setNotes(e.target.value)}
            placeholder={isHi ? 'डिलीवरी नोट (जैसे मंदिर के पास कॉल करें)...' : 'Delivery note (optional)...'}
            className="w-full px-3 py-2 rounded-xl border border-slate-200 text-xs outline-none focus:ring-2 focus:ring-emerald-500"
          />
        </div>

        {/* Bill Summary */}
        <div className="p-4 rounded-2xl border border-slate-200 bg-slate-50 space-y-2 text-xs">
          <div className="flex justify-between text-slate-600">
            <span>{isHi ? 'सामान का कुल मूल्य' : 'Items Subtotal'}</span>
            <span className="font-bold text-slate-900">{formatInr(subtotal)}</span>
          </div>
          <div className="flex justify-between text-slate-600">
            <span>
              {isHi ? 'डिलीवरी शुल्क' : 'Delivery Fee'}
              {breakdown?.distance_km != null ? ` (${breakdown.distance_km.toFixed(1)} km)` : ''}
            </span>
            <span className="font-bold text-slate-900">{formatInr(deliveryFee)}</span>
          </div>
          <div className="flex justify-between text-slate-600">
            <span>{isHi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee'}</span>
            <span className="font-bold text-slate-900">{formatInr(platformFee)}</span>
          </div>
          {codFee > 0 && (
            <div className="flex justify-between text-amber-800">
              <span>{isHi ? 'COD हैंडलिंग शुल्क' : 'COD Handling Fee'}</span>
              <span className="font-bold">{formatInr(codFee)}</span>
            </div>
          )}
          <div className="border-t border-slate-200 pt-2 flex justify-between text-sm font-extrabold text-slate-900">
            <span>{isHi ? 'कुल देय राशि' : 'Total Payable'}</span>
            <span>{formatInr(totalAmount)}</span>
          </div>
          {syncing && (
            <p className="text-[11px] text-slate-500 flex items-center gap-1">
              <Loader2 className="w-3 h-3 animate-spin" />
              {isHi ? 'सटीक दूरी की गणना हो रही है...' : 'Verifying exact delivery distance...'}
            </p>
          )}
        </div>

        {error && (
          <div className="flex items-start gap-2 p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-red-700">
            <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{error}</span>
          </div>
        )}

        <button
          type="button"
          disabled={placing || syncing || cart.length === 0 || (breakdown != null && !breakdown.is_serviceable)}
          onClick={handlePlaceOrder}
          className="w-full py-3.5 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] disabled:opacity-50 text-white text-sm font-extrabold flex items-center justify-center gap-2 shadow-md transition"
        >
          {placing ? <Loader2 className="w-4 h-4 animate-spin" /> : <ShieldCheck className="w-4 h-4" />}
          {paymentMethod === 'ONLINE'
            ? isHi
              ? `ऑनलाइन भुगतान करें • ${formatInr(totalAmount)}`
              : `Pay Online • ${formatInr(totalAmount)}`
            : isHi
            ? `ऑर्डर कन्फर्म करें • ${formatInr(totalAmount)}`
            : `Place Order (COD) • ${formatInr(totalAmount)}`}
        </button>
      </div>
    </div>
  );
};

export default CustomerCheckoutModal;
