import React, { useEffect, useRef, useState } from 'react';
import {
  AlertCircle,
  Banknote,
  CalendarClock,
  CheckCircle2,
  ChevronRight,
  CreditCard,
  Landmark,
  Loader2,
  MapPin,
  Search,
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
  type PaymentCapabilities,
  type PaymentGatewayStatus,
  type PortalLang,
  type PortalUser,
} from '../shared/apiClient';
import {
  BankLogo,
  CardNetworkLogo,
  CardNetworkStrip,
  getBankDisplayName,
  mergeSupportedBanks,
  UpiAppLogo,
} from './PaymentLogos';

export interface CartEntry {
  cartKey?: string;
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
  variantId?: string;
  variantLabel?: string;
  selectedSize?: string;
  selectedColour?: string;
  selectedAddons?: Array<{ name: string; price: number }>;
}

type CheckoutPayMethod =
  | 'COD'
  | 'ONLINE'
  | 'UPI_GPAY'
  | 'UPI_PHONEPE'
  | 'UPI_PAYTM'
  | 'UPI_OTHER'
  | 'UPI_STANDARD'
  | 'CARD'
  | 'NETBANKING'
  | 'EMI'
  | 'CARDLESS_EMI';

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
  const [paymentMethod, setPaymentMethod] = useState<CheckoutPayMethod>('COD');
  const [selectedBank, setSelectedBank] = useState<string>('');
  const [bankSearch, setBankSearch] = useState<string>('');
  const [cardNumber, setCardNumber] = useState<string>('');
  const [cardExpiry, setCardExpiry] = useState<string>('');
  const [cardCvv, setCardCvv] = useState<string>('');
  const [cardHolder, setCardHolder] = useState<string>('');
  const [savedCards, setSavedCards] = useState<
    Array<{ token_id: string; network: string; last4: string; issuer?: string | null }>
  >([]);
  const [selectedCardTokenId, setSelectedCardTokenId] = useState<string>('');
  const [caps, setCaps] = useState<PaymentCapabilities | null>(null);
  const [notes, setNotes] = useState('');
  const [breakdown, setBreakdown] = useState<CartPriceBreakdown | null>(null);
  const [syncing, setSyncing] = useState(false);
  const [placing, setPlacing] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [reviewerSimOrder, setReviewerSimOrder] = useState<OrderRecord | null>(null);
  const [simulatingOutcome, setSimulatingOutcome] = useState(false);
  const idempotencyKeyRef = useRef<string>('');
  const cartFingerprint = cart.map((c) => `${c.productId}:${c.variantId || ''}:${c.quantity}`).join('|');

  useEffect(() => {
    idempotencyKeyRef.current = `web_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
    setReviewerSimOrder(null);
    setError(null);
  }, [open, addressId, paymentMethod, cartFingerprint]);

  useEffect(() => {
    if (!open) return;
    let active = true;
    apiFetch<PaymentCapabilities>('customer', '/payments/capabilities', { auth: false })
      .then((res) => {
        if (!active) return;
        setCaps(res);
        if (res.saved_cards_enabled && user) {
          apiFetch<{ cards?: Array<{ token_id: string; network: string; last4: string; issuer?: string | null }> }>(
            'customer',
            '/payments/saved-cards'
          )
            .then((cardsRes) => {
              if (!active || !Array.isArray(cardsRes?.cards)) return;
              setSavedCards(cardsRes.cards);
              if (cardsRes.cards.length > 0) setSelectedCardTokenId(cardsRes.cards[0].token_id);
            })
            .catch(() => null);
        }
      })
      .catch(() => null);
    if (user?.cod_disabled) {
      setPaymentMethod((prev) => (prev === 'COD' ? 'UPI_GPAY' : prev));
    }
    return () => {
      active = false;
    };
  }, [open, user]);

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
        payment_method: paymentMethod === 'COD' ? 'COD' : 'ONLINE',
        items: cart.map((c) => ({
          product_id: c.productId,
          quantity: c.quantity,
          variant_id: c.variantId,
          selected_size: c.selectedSize,
          selected_colour: c.selectedColour,
          selected_addons: c.selectedAddons || [],
        })),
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
  const deliveryFee = breakdown?.delivery_fee ?? null;
  const platformFee = breakdown?.platform_fee ?? PLATFORM_FEE_INR;
  const codDisabled = Boolean(user?.cod_disabled);
  const orderingRestricted = Boolean(user?.ordering_restricted);
  const codFee = paymentMethod === 'COD' ? breakdown?.cod_fee ?? COD_HANDLING_FEE_INR : 0;
  const totalAmount = breakdown?.total_amount ?? subtotal + (deliveryFee ?? 0) + platformFee + codFee;
  const isReviewer = Boolean(user?.is_reviewer);
  const onlineAvailable = (caps?.online_enabled ?? gatewayStatus?.online_enabled) === true;
  const canUseOnline = onlineAvailable || isReviewer;
  const showCards = canUseOnline && Boolean(caps?.cards_enabled ?? gatewayStatus?.cards_enabled ?? isReviewer);
  const showNetbanking = canUseOnline && Boolean(caps?.netbanking_enabled ?? gatewayStatus?.netbanking_enabled ?? isReviewer);
  const emiMinAmt = caps?.emi_min_amount_inr ?? 3000;
  const showEmi =
    canUseOnline &&
    ((Boolean(caps?.emi_enabled ?? gatewayStatus?.emi_enabled) &&
      (isReviewer || totalAmount >= emiMinAmt)) ||
      (Boolean(caps?.cardless_emi_enabled ?? gatewayStatus?.cardless_emi_enabled) &&
        (caps?.cardless_emi_providers?.length ?? 0) > 0));
  const mergedBanks = mergeSupportedBanks(caps?.netbanking_banks ?? gatewayStatus?.netbanking_banks);
  const popularBankCodes = ['SBIN', 'HDFC', 'ICIC', 'UTIB', 'PUNB_R', 'BARB_R', 'CNRB'];
  const popularBanks = mergedBanks
    .filter((b) => popularBankCodes.includes(b.code) || ['SBI', 'HDFC', 'ICICI', 'AXIS', 'PNB', 'BARODA', 'CANARA'].some((k) => b.name.toUpperCase().includes(k)))
    .slice(0, 8);
  const nbQ = bankSearch.trim().toLowerCase();
  const filteredBanks = nbQ
    ? mergedBanks.filter(
        (b) =>
          b.name.toLowerCase().includes(nbQ) ||
          b.code.toLowerCase().includes(nbQ) ||
          (b.aliases || '').toLowerCase().includes(nbQ)
      )
    : mergedBanks;

  const handlePlaceOrder = async () => {
    setError(null);
    if (!user) {
      onRequireLogin();
      return;
    }
    if (orderingRestricted) {
      setError(
        user?.ordering_restriction_reason ||
          (isHi
            ? 'समीक्षा जारी होने तक नए ऑर्डर पर अस्थायी रोक है। आपके पुराने ऑर्डर, रिफंड और सपोर्ट जारी हैं।'
            : 'New order placement is temporarily restricted pending review. Existing orders, refunds, and support remain active.')
      );
      return;
    }
    if (paymentMethod !== 'COD' && !canUseOnline) {
      setError(
        isHi
          ? 'ऑनलाइन पेमेंट गेटवे अभी उपलब्ध नहीं है। कृपया कैश ऑन डिलीवरी (COD) चुनें।'
          : 'Online payment requires active Razorpay gateway credentials. Please select Cash on Delivery (COD).'
      );
      return;
    }
    if (paymentMethod === 'COD' && codDisabled) {
      setError(
        isHi
          ? 'आपके खाते पर कैश ऑन डिलीवरी (COD) बंद है। कृपया UPI, कार्ड या नेट बैंकिंग चुनें।'
          : 'Cash on Delivery (COD) is disabled on your account. Please select UPI, Card, or NetBanking.'
      );
      return;
    }
    if (paymentMethod === 'NETBANKING' && !selectedBank.trim()) {
      setError(
        isHi
          ? 'कृपया नेट बैंकिंग के लिए सूची से अपना बैंक चुनें।'
          : 'Please select your Net Banking bank from the list before continuing.'
      );
      return;
    }
    if (paymentMethod === 'CARD' && !(caps?.saved_cards_enabled && selectedCardTokenId)) {
      const digits = cardNumber.replace(/\D/g, '');
      const cvvDigits = cardCvv.replace(/\D/g, '');
      if (digits.length < 13 || digits.length > 19 || !/^\d{2}\/\d{2,4}$/.test(cardExpiry.trim()) || cvvDigits.length < 3 || cardHolder.trim().length < 2) {
        setError(
          isHi
            ? 'कृपया सही कार्ड नंबर, समाप्ति तिथि (MM/YY), CVV और कार्डधारक का नाम दर्ज करें।'
            : 'Please enter valid Card Number, Expiry (MM/YY), CVV, and Cardholder Name.'
        );
        return;
      }
    }
    // Clear ephemeral card inputs immediately so raw PAN/CVV never persists in memory longer than validation
    setCardNumber('');
    setCardExpiry('');
    setCardCvv('');
    setCardHolder('');
    if (!activeAddr) {
      setError(isHi ? 'कृपया पहले एक डिलीवरी पता जोड़ें।' : 'Please select or add a delivery address first.');
      return;
    }
    if (!breakdown || deliveryFee === null || !breakdown.is_serviceable) {
      setError(
        breakdown?.warning ||
          (isHi ? 'इस पते पर डिलीवरी शुल्क और सेवा उपलब्धता जाँची जा रही है या यह 8 किमी से बाहर है।' : 'Delivery distance must be calculated within 8 km before checkout.')
      );
      return;
    }

    setPlacing(true);
    try {
      const idempotencyKey =
        idempotencyKeyRef.current ||
        (idempotencyKeyRef.current = `web_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`);
      const backendPayMethod = paymentMethod === 'COD' ? 'COD' : 'ONLINE';
      const created = reviewerSimOrder
        ? reviewerSimOrder
        : await apiFetch<OrderRecord>('customer', '/orders', {
            method: 'POST',
            body: JSON.stringify({
              store_id: storeId,
              delivery_address_id: activeAddr.id,
              payment_method: backendPayMethod,
              payment_submethod: paymentMethod,
              ...(paymentMethod === 'NETBANKING' && selectedBank ? { preferred_netbanking_bank: selectedBank } : {}),
              items: cart.map((c) => ({
                product_id: c.productId,
                quantity: c.quantity,
                variant_id: c.variantId,
                selected_size: c.selectedSize,
                selected_colour: c.selectedColour,
                selected_addons: c.selectedAddons || [],
              })),
              customer_notes: notes.trim() || undefined,
              idempotency_key: idempotencyKey,
            }),
          });

      if (paymentMethod === 'COD') {
        idempotencyKeyRef.current = '';
        onOrderSuccess(created);
        return;
      }

      if (isReviewer && created.id.startsWith('rev_ord_')) {
        setReviewerSimOrder(created);
        setPlacing(false);
        return;
      }

      // Online payment flow via Razorpay Checkout JS (UPI / Card / NetBanking / EMI)
      const rzpOrder = await apiFetch<{
        razorpay_order_id: string;
        key_id: string;
        amount: number;
        currency: string;
        customer_id?: string | null;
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

      const rzpMethod =
        paymentMethod === 'CARD'
          ? 'card'
          : paymentMethod === 'NETBANKING'
          ? 'netbanking'
          : paymentMethod === 'EMI'
          ? 'emi'
          : paymentMethod === 'CARDLESS_EMI'
          ? 'cardless_emi'
          : 'upi';

      const rzp = new RzpCtor({
        key: rzpOrder.key_id,
        amount: rzpOrder.amount,
        currency: rzpOrder.currency || 'INR',
        order_id: rzpOrder.razorpay_order_id,
        ...(rzpOrder.customer_id
          ? {
              customer_id: rzpOrder.customer_id,
              remember_customer: true,
              ...(rzpMethod === 'card' ? { save: 1 } : {}),
            }
          : {}),
        name: 'Apna GaonBazaar',
        description: `Order #${created.order_id || created.id.slice(0, 8)}`,
        prefill: {
          name: user.name || activeAddr.recipient_name,
          contact: user.phone,
          method: rzpMethod,
          ...(rzpMethod === 'netbanking' && selectedBank ? { bank: selectedBank } : {}),
        },
        config: {
          display: {
            blocks: {
              chosen_block: {
                name:
                  rzpMethod === 'card'
                    ? 'Credit / Debit Card'
                    : rzpMethod === 'netbanking'
                    ? 'Net Banking'
                    : 'UPI',
                instruments: [{ method: rzpMethod === 'emi' || rzpMethod === 'cardless_emi' ? 'card' : rzpMethod }],
              },
              ...(rzpMethod !== 'upi'
                ? { upi_block: { name: 'UPI', instruments: [{ method: 'upi' }] } }
                : {}),
              ...(rzpMethod !== 'card'
                ? { card_block: { name: 'Credit / Debit Card', instruments: [{ method: 'card' }] } }
                : {}),
              ...(rzpMethod !== 'netbanking'
                ? { nb_block: { name: 'Net Banking', instruments: [{ method: 'netbanking' }] } }
                : {}),
            },
            sequence: [
              'block.chosen_block',
              ...(rzpMethod !== 'upi' ? ['block.upi_block'] : []),
              ...(rzpMethod !== 'card' ? ['block.card_block'] : []),
              ...(rzpMethod !== 'netbanking' ? ['block.nb_block'] : []),
            ],
            preferences: { show_default_blocks: false },
          },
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
            await apiFetch('customer', '/payments/razorpay/mark-failed', {
              method: 'POST',
              body: JSON.stringify({
                order_id: created.id,
                reason: 'User dismissed Razorpay checkout',
                abandon: true,
              }),
            }).catch(() => null);
            setError(
              isHi
                ? 'भुगतान पूरा नहीं हुआ। आप चाहें तो ऑर्डर सेक्शन से "Cash on Delivery" में बदल सकते हैं।'
                : 'Payment cancelled. Your order is saved where you can retry or switch to COD.'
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
            <div className="space-y-1.5">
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
              <p id="checkout-active-addr-title" className="text-[11px] font-semibold text-slate-600 break-words">
                {activeAddr.title} — {activeAddr.village}, {activeAddr.block}
              </p>
            </div>
          ) : (
            <p className="text-xs text-amber-700 font-semibold">
              {isHi ? 'ऑर्डर करने के लिए कृपया पहले एक पता जोड़ें।' : 'Add a saved address to calculate exact distance & place your order.'}
            </p>
          )}
        </div>

        {/* 2. Payment Mode Selector (Ordered 1. UPI -> 2. Card -> 3. Net Banking -> 4. EMI -> 5. COD) */}
        <div className="space-y-2.5">
          <div className="flex items-center justify-between">
            <p className="text-xs font-extrabold uppercase tracking-wider text-slate-500">
              {isHi ? 'भुगतान का तरीका चुनें' : 'Select Payment Method'}
            </p>
            <span className="text-[10px] font-bold px-2 py-0.5 rounded bg-[#0C8346]/10 text-[#0C8346]">
              {isHi ? '100% सुरक्षित' : '100% Secure'}
            </span>
          </div>

          {!canUseOnline && (
            <div className="p-2.5 rounded-xl bg-amber-50 border border-amber-200 text-[11px] font-semibold text-amber-900">
              {isHi
                ? 'ऑनलाइन भुगतान गेटवे अभी सक्रिय नहीं है। ऑर्डर के लिए कृपया कैश ऑन डिलीवरी (COD) चुनें।'
                : 'Online payment gateway is currently inactive. Cash on Delivery (COD) is available.'}
            </div>
          )}
          {isReviewer && (
            <div className="p-2.5 rounded-xl bg-emerald-50 border border-emerald-200 text-[11px] font-semibold text-emerald-900">
              {isHi
                ? 'Play Reviewer सैंडबॉक्स: ऑनलाइन भुगतान चुनने पर आप सुरक्षित डेमो भुगतान (Success/Failed/Cancelled/Pending) की जाँच कर सकते हैं।'
                : 'Play Reviewer Sandbox: Online payments run through an isolated demo simulator (zero real charges).'}
            </div>
          )}

          {/* 1. UPI */}
          <div
            data-testid="checkout-method-upi"
            className={`p-3.5 rounded-2xl border-2 transition ${
              paymentMethod === 'ONLINE' || paymentMethod.startsWith('UPI_')
                ? 'border-[#0C8346] bg-[#0C8346]/5'
                : 'border-[#E5E7EB] bg-white hover:bg-slate-50'
            }`}
          >
            <button
              type="button"
              onClick={() => setPaymentMethod(paymentMethod.startsWith('UPI_') ? paymentMethod : 'UPI_GPAY')}
              className="w-full text-left flex items-center justify-between gap-2"
            >
              <div className="flex items-center gap-3">
                <UpiAppLogo optionKey="UPI_STANDARD" size={38} />
                <div>
                  <div className="text-xs sm:text-sm font-extrabold text-[#111827]">
                    {isHi ? '1. UPI (Google Pay, PhonePe, Paytm)' : '1. UPI'}
                  </div>
                  <div className="text-[11px] font-semibold text-[#0C8346]">
                    {isHi ? 'GPay, PhonePe, Paytm व अन्य UPI ऐप्स • ₹0 COD शुल्क' : 'Google Pay, PhonePe, Paytm & other UPI apps'}
                  </div>
                </div>
              </div>
              {paymentMethod === 'ONLINE' || paymentMethod.startsWith('UPI_') ? (
                <CheckCircle2 className="w-5 h-5 text-[#0C8346] shrink-0" />
              ) : (
                <ChevronRight className="w-4 h-4 text-slate-400 shrink-0" />
              )}
            </button>
            {(paymentMethod === 'ONLINE' || paymentMethod.startsWith('UPI_')) && (
              <div className="mt-3 pt-2.5 border-t border-slate-200 space-y-1.5">
                {[
                  { id: 'UPI_GPAY' as const, label: 'Google Pay', desktopOnly: false },
                  { id: 'UPI_PHONEPE' as const, label: 'PhonePe', desktopOnly: false },
                  { id: 'UPI_PAYTM' as const, label: 'Paytm', desktopOnly: false },
                  { id: 'UPI_OTHER' as const, label: isHi ? 'अन्य UPI ऐप्स (BHIM, CRED आदि)' : 'Other Supported UPI Apps (BHIM, etc.)', desktopOnly: false },
                  { id: 'UPI_STANDARD' as const, label: isHi ? 'डेस्कटॉप UPI QR (Razorpay)' : 'Desktop UPI QR / Razorpay UPI', desktopOnly: true },
                ].map((opt) => {
                  const selected = paymentMethod === opt.id || (paymentMethod === 'ONLINE' && opt.id === 'UPI_STANDARD');
                  return (
                    <button
                      key={opt.id}
                      type="button"
                      onClick={() => setPaymentMethod(opt.id)}
                      className={`${opt.desktopOnly ? 'hidden md:flex' : 'flex'} w-full px-3 py-2 rounded-xl border items-center justify-between gap-2 text-left transition ${
                        selected
                          ? 'bg-[#0C8346]/10 border-[#0C8346] text-[#111827]'
                          : 'bg-white border-slate-200 text-slate-700 hover:bg-slate-50'
                      }`}
                    >
                      <span className="flex items-center gap-2.5 text-xs font-bold">
                        <UpiAppLogo optionKey={opt.id} size={26} />
                        <span>{opt.label}</span>
                      </span>
                      {selected ? (
                        <CheckCircle2 className="w-4 h-4 text-[#0C8346] shrink-0" />
                      ) : (
                        <span className="w-4 h-4 rounded-full border border-slate-300 shrink-0" />
                      )}
                    </button>
                  );
                })}
              </div>
            )}
          </div>

          {/* 2. Credit / Debit Card */}
          {showCards && (
            <div
              data-testid="checkout-method-card"
              className={`p-3.5 rounded-2xl border-2 transition ${
                paymentMethod === 'CARD' ? 'border-[#0C8346] bg-[#0C8346]/5' : 'border-[#E5E7EB] bg-white hover:bg-slate-50'
              }`}
            >
              <button
                type="button"
                onClick={() => setPaymentMethod('CARD')}
                className="w-full text-left flex items-center justify-between gap-2"
              >
                <div className="flex items-center gap-3">
                  <div className="w-[38px] h-[38px] rounded-xl bg-indigo-50 text-indigo-700 flex items-center justify-center shrink-0">
                    <CreditCard className="w-5 h-5" />
                  </div>
                  <div>
                    <div className="text-xs sm:text-sm font-extrabold text-[#111827]">
                      {isHi ? '2. क्रेडिट / डेबिट कार्ड' : '2. Credit / Debit Card'}
                    </div>
                    <div className="text-[11px] text-[#4B5563]">
                      {isHi ? 'Visa, Mastercard, RuPay व अन्य कार्ड' : 'Visa, Mastercard, RuPay & supported cards'}
                    </div>
                  </div>
                </div>
                {paymentMethod === 'CARD' ? (
                  <CheckCircle2 className="w-5 h-5 text-[#0C8346] shrink-0" />
                ) : (
                  <ChevronRight className="w-4 h-4 text-slate-400 shrink-0" />
                )}
              </button>
              {paymentMethod === 'CARD' && (
                <div className="mt-2.5 pt-2.5 border-t border-slate-200 space-y-2">
                  <div className="flex items-center gap-1.5 flex-wrap">
                    <CardNetworkStrip height={20} />
                    <CardNetworkLogo network="AMEX" height={20} />
                    <CardNetworkLogo network="MAESTRO" height={20} />
                  </div>
                  {caps?.saved_cards_enabled && savedCards.length > 0 && (
                    <div className="space-y-1.5">
                      {savedCards.map((c) => (
                        <button
                          key={c.token_id}
                          type="button"
                          onClick={() => setSelectedCardTokenId(c.token_id)}
                          className={`w-full px-3 py-2 rounded-xl border flex items-center justify-between text-xs font-bold ${
                            selectedCardTokenId === c.token_id
                              ? 'border-[#0C8346] bg-white text-[#111827]'
                              : 'border-slate-200 bg-white text-slate-700'
                          }`}
                        >
                          <span className="flex items-center gap-2">
                            <CardNetworkLogo network={c.network} height={20} />
                            <span>
                              {c.network} •••• {c.last4}
                              {c.issuer ? ` (${c.issuer})` : ''}
                            </span>
                          </span>
                          {selectedCardTokenId === c.token_id && <CheckCircle2 className="w-4 h-4 text-[#0C8346]" />}
                        </button>
                      ))}
                    </div>
                  )}
                  <div className="space-y-2 pt-1">
                    <input
                      type="text"
                      inputMode="numeric"
                      autoComplete="off"
                      maxLength={23}
                      value={cardNumber}
                      onChange={(e) => {
                        const raw = e.target.value.replace(/\D/g, '').slice(0, 19);
                        setCardNumber(raw.replace(/(.{4})/g, '$1 ').trim());
                      }}
                      placeholder={isHi ? 'कार्ड नंबर (16 अंक)' : 'Card Number'}
                      className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white text-xs font-semibold outline-none focus:border-[#0C8346]"
                    />
                    <div className="grid grid-cols-2 gap-2">
                      <input
                        type="text"
                        inputMode="numeric"
                        autoComplete="off"
                        maxLength={5}
                        value={cardExpiry}
                        onChange={(e) => {
                          const digits = e.target.value.replace(/\D/g, '').slice(0, 4);
                          setCardExpiry(digits.length > 2 ? `${digits.slice(0, 2)}/${digits.slice(2)}` : digits);
                        }}
                        placeholder={isHi ? 'समाप्ति (MM/YY)' : 'Expiry Date (MM/YY)'}
                        className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white text-xs font-semibold outline-none focus:border-[#0C8346]"
                      />
                      <input
                        type="password"
                        inputMode="numeric"
                        autoComplete="off"
                        maxLength={4}
                        value={cardCvv}
                        onChange={(e) => setCardCvv(e.target.value.replace(/\D/g, '').slice(0, 4))}
                        placeholder="CVV"
                        className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white text-xs font-semibold outline-none focus:border-[#0C8346]"
                      />
                    </div>
                    <input
                      type="text"
                      autoComplete="off"
                      value={cardHolder}
                      onChange={(e) => setCardHolder(e.target.value)}
                      placeholder={isHi ? 'कार्डधारक का नाम' : 'Cardholder Name'}
                      className="w-full px-3 py-2 rounded-xl border border-slate-200 bg-white text-xs font-semibold outline-none focus:border-[#0C8346]"
                    />
                    <button
                      type="button"
                      disabled={placing || orderingRestricted || !breakdown?.is_serviceable}
                      onClick={() => void handlePlaceOrder()}
                      className="w-full py-2.5 rounded-xl bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-extrabold transition disabled:opacity-50"
                    >
                      {isHi ? 'सुरक्षित भुगतान करें' : 'Pay Securely'}
                    </button>
                  </div>
                  <p className="text-[11px] text-[#4B5563]">
                    {isHi
                      ? 'Razorpay द्वारा सुरक्षित एन्क्रिप्टेड भुगतान — कच्चा कार्ड नंबर या CVV कभी सहेजा नहीं जाता।'
                      : 'Secured via Razorpay encrypted checkout (raw card number & CVV are never stored).'}
                  </p>
                </div>
              )}
            </div>
          )}

          {/* 3. Net Banking (Searchable Banks + Official Logos) */}
          {showNetbanking && (
            <div
              data-testid="checkout-method-netbanking"
              className={`p-3.5 rounded-2xl border-2 transition ${
                paymentMethod === 'NETBANKING'
                  ? 'border-[#0C8346] bg-[#0C8346]/5'
                  : 'border-[#E5E7EB] bg-white hover:bg-slate-50'
              }`}
            >
              <button
                type="button"
                onClick={() => setPaymentMethod('NETBANKING')}
                className="w-full text-left flex items-center justify-between gap-2"
              >
                <div className="flex items-center gap-3">
                  {selectedBank ? (
                    <BankLogo code={selectedBank} name={getBankDisplayName(selectedBank, mergedBanks)} size={38} />
                  ) : (
                    <span className="w-[38px] h-[38px] rounded-xl bg-teal-50 text-teal-700 flex items-center justify-center shrink-0">
                      <Landmark className="w-5 h-5" />
                    </span>
                  )}
                  <div>
                    <div className="text-xs sm:text-sm font-extrabold text-[#111827]">
                      {isHi ? '3. नेट बैंकिंग (Net Banking)' : '3. Net Banking'}
                    </div>
                    <div className="text-[11px] text-[#4B5563]">
                      {selectedBank
                        ? getBankDisplayName(selectedBank, mergedBanks)
                        : isHi
                        ? 'SBI, HDFC, ICICI, Axis व सभी प्रमुख बैंक'
                        : 'Select from all supported Indian banks'}
                    </div>
                  </div>
                </div>
                {paymentMethod === 'NETBANKING' ? (
                  <CheckCircle2 className="w-5 h-5 text-[#0C8346] shrink-0" />
                ) : (
                  <ChevronRight className="w-4 h-4 text-slate-400 shrink-0" />
                )}
              </button>
              {paymentMethod === 'NETBANKING' && (
                <div className="mt-3 pt-2.5 border-t border-slate-200 space-y-2.5">
                  <div className="relative">
                    <Search className="w-3.5 h-3.5 text-slate-400 absolute left-3 top-1/2 -translate-y-1/2" />
                    <input
                      type="text"
                      data-testid="checkout-search-bank"
                      value={bankSearch}
                      onChange={(e) => setBankSearch(e.target.value)}
                      placeholder={
                        isHi
                          ? 'बैंक खोजें (जैसे SBI, HDFC, ICICI, Axis, PNB)...'
                          : 'Search Bank (e.g. SBI, HDFC, ICICI, Axis, PNB)...'
                      }
                      className="w-full pl-8 pr-3 py-2 rounded-xl border border-slate-200 bg-white text-xs font-semibold outline-none focus:border-[#0C8346]"
                    />
                  </div>

                  <div>
                    <div className="text-[11px] font-extrabold text-slate-700 mb-1.5">
                      {isHi ? 'लोकप्रिय बैंक' : 'Popular Banks'}
                    </div>
                    <div className="grid grid-cols-3 sm:grid-cols-4 gap-1.5">
                      {popularBanks.map((b) => (
                        <button
                          key={b.code}
                          type="button"
                          onClick={() => setSelectedBank(b.code)}
                          className={`p-2 rounded-xl border text-[11px] font-bold flex flex-col items-center gap-1 text-center transition ${
                            selectedBank.toUpperCase() === b.code.toUpperCase()
                              ? 'bg-[#0C8346]/10 text-[#0C8346] border-[#0C8346]'
                              : 'bg-white text-slate-700 border-slate-200 hover:bg-slate-50'
                          }`}
                        >
                          <BankLogo code={b.code} name={b.name} size={22} />
                          <span className="truncate w-full">
                            {b.code === 'SBIN'
                              ? 'SBI'
                              : b.code === 'HDFC'
                              ? 'HDFC'
                              : b.code === 'ICIC'
                              ? 'ICICI'
                              : b.code === 'UTIB'
                              ? 'Axis'
                              : b.code === 'KKBK'
                              ? 'Kotak'
                              : b.code === 'BARB_R' || b.code === 'BARB'
                              ? 'Bank of Baroda'
                              : b.code === 'PUNB_R' || b.code === 'PUNB'
                              ? 'PNB'
                              : b.code === 'CNRB'
                              ? 'Canara Bank'
                              : b.name}
                          </span>
                        </button>
                      ))}
                    </div>
                  </div>

                  <div>
                    <div className="text-[11px] font-extrabold text-slate-700 mb-1">
                      {isHi ? `सभी बैंक (${filteredBanks.length})` : `All Banks (${filteredBanks.length})`}
                    </div>
                    <div className="max-h-44 overflow-y-auto rounded-xl border border-slate-200 bg-white divide-y divide-slate-100">
                      {filteredBanks.length === 0 ? (
                        <div className="p-3 text-center text-[11px] text-slate-500">
                          {isHi ? 'कोई बैंक नहीं मिला' : 'No matching bank found'}
                        </div>
                      ) : (
                        filteredBanks.map((b) => {
                          const isSel = selectedBank.toUpperCase() === b.code.toUpperCase();
                          return (
                            <button
                              key={b.code}
                              type="button"
                              onClick={() => setSelectedBank(b.code)}
                              className={`w-full px-3 py-2 flex items-center justify-between gap-2 text-left text-xs transition ${
                                isSel ? 'bg-[#0C8346]/8 font-extrabold text-[#0C8346]' : 'hover:bg-slate-50 text-slate-800 font-semibold'
                              }`}
                            >
                              <span className="flex items-center gap-2.5 min-w-0">
                                <BankLogo code={b.code} name={b.name} size={24} />
                                <span className="truncate">{b.name}</span>
                              </span>
                              {isSel && <CheckCircle2 className="w-4 h-4 text-[#0C8346] shrink-0" />}
                            </button>
                          );
                        })
                      )}
                    </div>
                  </div>

                  <button
                    type="button"
                    disabled={placing || orderingRestricted || !breakdown?.is_serviceable || !selectedBank.trim()}
                    onClick={() => void handlePlaceOrder()}
                    className="w-full py-2.5 rounded-xl bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-extrabold transition disabled:opacity-50"
                  >
                    {isHi ? 'जारी रखें (Continue)' : 'Continue'}
                  </button>
                </div>
              )}
            </div>
          )}

          {/* 4. EMI */}
          {showEmi && (
            <div
              data-testid="checkout-method-emi"
              className={`p-3.5 rounded-2xl border-2 transition ${
                paymentMethod === 'EMI' || paymentMethod === 'CARDLESS_EMI'
                  ? 'border-[#0C8346] bg-[#0C8346]/5'
                  : 'border-[#E5E7EB] bg-white hover:bg-slate-50'
              }`}
            >
              <button
                type="button"
                onClick={() =>
                  setPaymentMethod(
                    caps?.emi_enabled === false && caps?.cardless_emi_enabled ? 'CARDLESS_EMI' : 'EMI'
                  )
                }
                className="w-full text-left flex items-center justify-between gap-2"
              >
                <div className="flex items-center gap-3">
                  <span className="w-[38px] h-[38px] rounded-xl bg-amber-50 text-amber-700 flex items-center justify-center shrink-0">
                    <CalendarClock className="w-5 h-5" />
                  </span>
                  <div>
                    <div className="text-xs sm:text-sm font-extrabold text-[#111827]">
                      {isHi ? '4. ईएमआई (EMI)' : '4. EMI'}
                    </div>
                    <div className="text-[11px] text-[#4B5563]">
                      {isHi ? 'पात्र ऑर्डर पर बैंक / कार्डलेस मासिक किस्त' : 'Credit/Debit Card & approved EMI plans'}
                    </div>
                  </div>
                </div>
                {paymentMethod === 'EMI' || paymentMethod === 'CARDLESS_EMI' ? (
                  <CheckCircle2 className="w-5 h-5 text-[#0C8346] shrink-0" />
                ) : (
                  <ChevronRight className="w-4 h-4 text-slate-400 shrink-0" />
                )}
              </button>
              {(paymentMethod === 'EMI' || paymentMethod === 'CARDLESS_EMI') && (
                <div className="mt-2.5 pt-2.5 border-t border-slate-200 space-y-2">
                  <div className="flex items-center gap-1.5 flex-wrap">
                    <BankLogo code="HDFC" size={20} />
                    <BankLogo code="ICIC" size={20} />
                    <BankLogo code="SBIN" size={20} />
                    <BankLogo code="UTIB" size={20} />
                    <BankLogo code="KKBK" size={20} />
                  </div>
                  <div className="flex flex-wrap gap-1.5">
                    {(caps?.credit_card_emi_enabled ?? caps?.emi_enabled) && (
                      <span className="px-2 py-0.5 rounded-full bg-teal-50 text-teal-800 border border-teal-200 text-[10px] font-bold">
                        {isHi ? 'क्रेडिट कार्ड EMI' : 'Credit Card EMI'}
                      </span>
                    )}
                    {caps?.debit_card_emi_enabled && (
                      <span className="px-2 py-0.5 rounded-full bg-teal-50 text-teal-800 border border-teal-200 text-[10px] font-bold">
                        {isHi ? 'डेबिट कार्ड EMI' : 'Debit Card EMI'}
                      </span>
                    )}
                    {caps?.cardless_emi_enabled && (caps?.cardless_emi_providers?.length || 0) > 0 && (
                      <span className="px-2 py-0.5 rounded-full bg-teal-50 text-teal-800 border border-teal-200 text-[10px] font-bold">
                        {isHi ? 'कार्डलेस EMI' : 'Cardless EMI'}
                      </span>
                    )}
                    {caps?.no_cost_emi_enabled && (
                      <span className="px-2 py-0.5 rounded-full bg-emerald-50 text-emerald-800 border border-emerald-200 text-[10px] font-bold">
                        No Cost EMI
                      </span>
                    )}
                  </div>
                  {Array.isArray(caps?.emi_plans) && caps!.emi_plans!.length > 0 && (
                    <div className="space-y-1.5 rounded-xl border border-slate-200 bg-white p-2.5">
                      <div className="text-[11px] font-extrabold text-slate-800">
                        {isHi ? 'Razorpay उपलब्ध बैंक EMI प्लान' : 'Available Razorpay Bank EMI Plans'}
                      </div>
                      {caps!.emi_plans!.slice(0, 6).map((plan) => (
                        <div key={plan.issuer} className="text-[11px] border-t border-slate-100 pt-1.5 first:border-t-0 first:pt-0">
                          <div className="font-bold text-slate-800">{plan.issuer}</div>
                          {Array.isArray(plan.tenures) && plan.tenures.length > 0 && (
                            <div className="flex flex-wrap gap-1 mt-1">
                              {plan.tenures.map((t) => {
                                const rate = Number(t.interest_rate_pct ?? 0);
                                const monthly = rate > 0
                                  ? Math.round((totalAmount * (rate / 1200) * Math.pow(1 + rate / 1200, t.months)) / (Math.pow(1 + rate / 1200, t.months) - 1))
                                  : Math.round(totalAmount / Math.max(1, t.months));
                                return (
                                  <span key={t.months} className="px-2 py-0.5 rounded bg-slate-100 text-slate-700 font-semibold">
                                    {t.months}m • {formatInr(monthly)}/mo{rate > 0 ? ` (${rate}% p.a.)` : ''}
                                  </span>
                                );
                              })}
                            </div>
                          )}
                        </div>
                      ))}
                    </div>
                  )}
                  <div className="text-[11px] font-bold text-[#111827]">
                    {isHi ? `कुल देय राशि: ${formatInr(totalAmount)}` : `Total Payable: ${formatInr(totalAmount)}`}
                  </div>
                  <p className="text-[11px] text-[#4B5563]">
                    {totalAmount < (caps?.emi_min_amount_inr || 3000)
                      ? isHi
                        ? `अधिकांश बैंकों में EMI ₹${caps?.emi_min_amount_inr || 3000}+ पर उपलब्ध होती है। योग्य प्लान Razorpay पर दिखेंगे।`
                        : `Bank EMI is enabled on eligible orders of ₹${caps?.emi_min_amount_inr || 3000}+ inside Razorpay Checkout.`
                      : isHi
                      ? 'बैंक के अनुसार मासिक किस्त और ब्याज दर Razorpay सुरक्षित चेकआउट में पुष्ट होंगे।'
                      : 'Exact bank tenures, monthly installments & interest charges confirm inside Razorpay Checkout.'}
                  </p>
                </div>
              )}
            </div>
          )}

          {orderingRestricted && (
            <div className="p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-bold text-red-800">
              {isHi
                ? `नए ऑर्डर पर रोक: ${user?.ordering_restriction_reason || 'खाता समीक्षा जारी है। सक्रिय ऑर्डर व रिफंड खुले हैं।'}`
                : `New Orders Restricted: ${user?.ordering_restriction_reason || 'Account under review. Active orders and refunds remain available.'}`}
            </div>
          )}
          {codDisabled && !orderingRestricted && (
            <div className="p-3 rounded-xl bg-amber-50 border border-amber-300 text-xs font-semibold text-amber-900">
              {isHi
                ? 'लगातार गलत कारण से ऑर्डर रद्द करने के कारण COD अस्थायी रूप से बंद है। कृपया UPI, कार्ड या नेटबैंकिंग से पेमेंट करें।'
                : 'Cash on Delivery (COD) is disabled due to repeated unjustified cancellations. You can continue paying online via UPI, Card, or NetBanking.'}
            </div>
          )}

          {/* 5. Cash on Delivery */}
          <button
            type="button"
            data-testid="checkout-method-cod"
            disabled={codDisabled || orderingRestricted}
            onClick={() => !codDisabled && !orderingRestricted && setPaymentMethod('COD')}
            className={`w-full p-3.5 rounded-2xl border-2 text-left flex items-center justify-between transition ${
              codDisabled || orderingRestricted
                ? 'border-slate-200 bg-slate-100 opacity-60 cursor-not-allowed'
                : paymentMethod === 'COD'
                ? 'border-[#0C8346] bg-[#0C8346]/5'
                : 'border-[#E5E7EB] bg-white hover:bg-slate-50'
            }`}
          >
            <div className="flex items-center gap-3">
              <div className="w-[38px] h-[38px] rounded-xl bg-amber-100 text-amber-700 flex items-center justify-center shrink-0">
                <Banknote className="w-5 h-5" />
              </div>
              <div>
                <div className="text-xs sm:text-sm font-extrabold text-[#111827]">
                  {isHi ? '5. कैश ऑन डिलीवरी (COD)' : '5. Cash on Delivery (COD)'}
                  {codDisabled && (
                    <span className="ml-2 text-[10px] font-bold px-2 py-0.5 rounded bg-red-100 text-red-700">
                      {isHi ? 'बंद' : 'Disabled'}
                    </span>
                  )}
                </div>
                <div className="text-[11px] text-[#4B5563]">
                  {codDisabled
                    ? isHi
                      ? 'ऑनलाइन UPI / कार्ड का उपयोग करें'
                      : 'Unavailable — Use Online UPI / Card'
                    : isHi
                    ? `सामान मिलने पर नकद दें (+₹${COD_HANDLING_FEE_INR} हैंडलिंग शुल्क)`
                    : `Pay cash on delivery (+₹${COD_HANDLING_FEE_INR} COD handling fee)`}
                </div>
              </div>
            </div>
            {paymentMethod === 'COD' && !codDisabled ? (
              <CheckCircle2 className="w-5 h-5 text-[#0C8346] shrink-0" />
            ) : (
              <ChevronRight className="w-4 h-4 text-slate-400 shrink-0" />
            )}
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
            <span className="font-bold text-slate-900">
              {deliveryFee !== null ? (
                deliveryFee === 0 && (breakdown?.original_delivery_fee ?? 0) > 0 ? (
                  <span className="inline-flex items-center gap-1.5">
                    <span className="line-through text-slate-400 font-medium">
                      {formatInr(breakdown!.original_delivery_fee!)}
                    </span>
                    <span className="text-[#0C8346] font-extrabold">FREE (Launch Offer)</span>
                  </span>
                ) : (
                  formatInr(deliveryFee)
                )
              ) : (
                isHi ? 'पता चुनें' : 'Select address'
              )}
            </span>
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

        {reviewerSimOrder && (
          <div className="p-4 rounded-2xl bg-emerald-50 border-2 border-[#0C8346]/40 space-y-3">
            <div className="text-xs font-extrabold text-[#0C8346]">
              {isHi ? 'Play Reviewer डेमो ऑनलाइन भुगतान (Sandbox)' : 'Play Reviewer Demo Online Payment (Sandbox)'}
            </div>
            <p className="text-[11px] text-slate-700">
              {isHi
                ? `ऑर्डर #${reviewerSimOrder.id.slice(0, 10)} • राशि ${formatInr(reviewerSimOrder.total_amount)} • कोई वास्तविक शुल्क नहीं`
                : `Order #${reviewerSimOrder.id.slice(0, 10)} • Amount ${formatInr(reviewerSimOrder.total_amount)} • Zero real charge`}
            </p>
            <div className="grid grid-cols-2 gap-2">
              {(['SUCCESS', 'PENDING', 'FAILED', 'CANCELLED'] as const).map((outcome) => (
                <button
                  key={outcome}
                  type="button"
                  disabled={simulatingOutcome}
                  onClick={async () => {
                    setSimulatingOutcome(true);
                    setError(null);
                    try {
                      const submethod = paymentMethod.startsWith('UPI') ? 'UPI' : paymentMethod;
                      const res = await apiFetch<{
                        status: string;
                        payment_status: string;
                        order_status: string;
                        payment_id?: string | null;
                        message?: string;
                      }>('customer', '/payments/reviewer-demo/simulate', {
                        method: 'POST',
                        body: JSON.stringify({
                          order_id: reviewerSimOrder.id,
                          outcome,
                          payment_submethod: submethod,
                        }),
                      });
                      if (res.payment_status === 'PAID') {
                        idempotencyKeyRef.current = '';
                        const finalOrd: OrderRecord = {
                          ...reviewerSimOrder,
                          payment_status: 'PAID',
                          status: res.order_status || 'CONFIRMED',
                        };
                        setReviewerSimOrder(null);
                        onOrderSuccess(finalOrd);
                        return;
                      }
                      if (outcome === 'CANCELLED') {
                        setReviewerSimOrder(null);
                        idempotencyKeyRef.current = '';
                      }
                      setError(res.message || `Simulated outcome: ${outcome}`);
                    } catch (simErr) {
                      setError(simErr instanceof Error ? simErr.message : 'Simulation failed');
                    } finally {
                      setSimulatingOutcome(false);
                    }
                  }}
                  className={`px-3 py-2 rounded-xl text-xs font-extrabold border transition ${
                    outcome === 'SUCCESS'
                      ? 'bg-[#0C8346] text-white border-[#0C8346] hover:bg-[#065F36]'
                      : outcome === 'FAILED' || outcome === 'CANCELLED'
                      ? 'bg-white text-red-700 border-red-200 hover:bg-red-50'
                      : 'bg-white text-amber-800 border-amber-200 hover:bg-amber-50'
                  }`}
                >
                  {outcome}
                </button>
              ))}
            </div>
            <button
              type="button"
              disabled={simulatingOutcome}
              onClick={async () => {
                setSimulatingOutcome(true);
                try {
                  await apiFetch('customer', `/orders/${reviewerSimOrder.id}/switch-to-cod`, { method: 'POST' });
                  idempotencyKeyRef.current = '';
                  const codOrder: OrderRecord = {
                    ...reviewerSimOrder,
                    payment_method: 'COD',
                    payment_status: 'PENDING',
                  };
                  setReviewerSimOrder(null);
                  onOrderSuccess(codOrder);
                } catch (swErr) {
                  setError(swErr instanceof Error ? swErr.message : 'Could not switch to COD');
                } finally {
                  setSimulatingOutcome(false);
                }
              }}
              className="w-full py-2 rounded-xl bg-amber-100 text-amber-900 text-xs font-bold hover:bg-amber-200 transition"
            >
              {isHi ? 'कैश ऑन डिलीवरी (COD) में बदलें' : 'Switch Order to Cash on Delivery (COD)'}
            </button>
          </div>
        )}

        <button
          type="button"
          disabled={
            placing ||
            syncing ||
            simulatingOutcome ||
            cart.length === 0 ||
            !activeAddr ||
            !breakdown ||
            deliveryFee === null ||
            !breakdown.is_serviceable
          }
          onClick={handlePlaceOrder}
          className="w-full py-3.5 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] disabled:opacity-50 text-white text-sm font-extrabold flex items-center justify-center gap-2 shadow-md transition"
        >
          {placing ? <Loader2 className="w-4 h-4 animate-spin" /> : <ShieldCheck className="w-4 h-4" />}
          {paymentMethod !== 'COD'
            ? isHi
              ? `ऑनलाइन भुगतान करें (${paymentMethod}) • ${formatInr(totalAmount)}`
              : `Pay Online (${paymentMethod === 'ONLINE' ? 'UPI' : paymentMethod}) • ${formatInr(totalAmount)}`
            : isHi
            ? `ऑर्डर कन्फर्म करें • ${formatInr(totalAmount)}`
            : `Place Order (COD) • ${formatInr(totalAmount)}`}
        </button>

        <div className="text-center text-[11px] text-slate-500 pt-1">
          <div className="flex flex-wrap items-center justify-center gap-3 text-[11px] font-medium text-[#4B5563]">
            <a href="https://www.apnagaonbazaar.in/terms#cancellation" target="_blank" rel="noreferrer" className="underline hover:text-[#0C8346]">
              {isHi ? '120s कैंसिल' : 'Cancellation (120s)'}
            </a>
            <span>•</span>
            <a href="https://www.apnagaonbazaar.in/terms#refunds" target="_blank" rel="noreferrer" className="underline hover:text-[#0C8346]">
              {isHi ? 'वापसी नियम' : 'Return Policy'}
            </a>
            <span>•</span>
            <a href="https://www.apnagaonbazaar.in/terms#payments" target="_blank" rel="noreferrer" className="underline hover:text-[#0C8346]">
              {isHi ? 'पेमेंट नियम' : 'Payment Terms'}
            </a>
          </div>
        </div>
      </div>
    </div>
  );
};

export default CustomerCheckoutModal;
