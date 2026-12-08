import React, { useCallback, useEffect, useState } from 'react';
import { Loader2, ShieldCheck, Trash2 } from 'lucide-react';
import { apiFetch, type PaymentCapabilities, type PortalLang, type PortalUser } from '../shared/apiClient';
import { CardNetworkLogo, CardNetworkStrip } from './PaymentLogos';

export interface SavedUpiRecord {
  id?: string;
  masked_vpa: string;
  label?: string | null;
  verified?: boolean;
  is_default?: boolean;
}

export interface SavedCardRecord {
  id: string;
  token_id: string;
  network: string;
  card_type?: string;
  issuer?: string | null;
  last4: string;
  expiry_month?: string | null;
  expiry_year?: string | null;
}

interface Props {
  lang: PortalLang;
  user: PortalUser;
  caps: PaymentCapabilities | null;
}

function loadRazorpayJs(): Promise<boolean> {
  if (typeof window === 'undefined') return Promise.resolve(false);
  if ((window as unknown as { Razorpay?: unknown }).Razorpay) return Promise.resolve(true);
  return new Promise((resolve) => {
    const s = document.createElement('script');
    s.src = 'https://checkout.razorpay.com/v1/checkout.js';
    s.async = true;
    s.onload = () => resolve(true);
    s.onerror = () => resolve(false);
    document.body.appendChild(s);
  });
}

export const CustomerPaymentSettings: React.FC<Props> = ({ lang, user, caps }) => {
  const isHi = lang === 'hi';
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [errMsg, setErrMsg] = useState<string | null>(null);
  const [savedCards, setSavedCards] = useState<SavedCardRecord[]>([]);
  const [loadingCards, setLoadingCards] = useState(false);

  const savedCardsActive = Boolean(caps?.saved_cards_enabled && caps?.online_enabled);

  const loadCards = useCallback(async () => {
    if (!caps?.saved_cards_enabled || !caps?.online_enabled) {
      setSavedCards([]);
      return;
    }
    setLoadingCards(true);
    try {
      const res = await apiFetch<{ saved_cards_enabled?: boolean; cards?: SavedCardRecord[] }>(
        'customer',
        '/payments/saved-cards'
      );
      if (Array.isArray(res?.cards)) setSavedCards(res.cards);
    } catch {
      setSavedCards([]);
    } finally {
      setLoadingCards(false);
    }
  }, [caps?.saved_cards_enabled, caps?.online_enabled]);

  useEffect(() => {
    void loadCards();
  }, [loadCards]);

  const handleEnrollCardViaRazorpay = async () => {
    if (!savedCardsActive) return;
    setBusy(true);
    setNotice(null);
    setErrMsg(null);
    try {
      const enroll = await apiFetch<{
        key_id: string;
        customer_id: string;
        amount: number;
        currency: string;
        description?: string;
      }>('customer', '/payments/card-enrollment/create', {
        method: 'POST',
        body: JSON.stringify({ consent_given: true }),
      });

      const ok = await loadRazorpayJs();
      const Rzp = (window as unknown as {
        Razorpay?: new (opts: Record<string, unknown>) => { open: () => void };
      }).Razorpay;
      if (!ok || !Rzp) {
        setErrMsg(isHi ? 'Razorpay चेकआउट लोड नहीं हो सका' : 'Unable to load Razorpay Checkout JS');
        setBusy(false);
        return;
      }

      const rzp = new Rzp({
        key: enroll.key_id,
        amount: enroll.amount || 100,
        currency: enroll.currency || 'INR',
        customer_id: enroll.customer_id,
        save: 1,
        name: 'Apna GaonBazaar',
        description: enroll.description || 'Save Card Securely (RBI COFT)',
        prefill: {
          name: user.name || 'Customer',
          contact: user.phone,
          method: 'card',
        },
        config: {
          display: {
            blocks: {
              card_only: {
                name: isHi ? 'डेबिट / क्रेडिट कार्ड सेव करें' : 'Save Debit / Credit Card',
                instruments: [{ method: 'card' }],
              },
            },
            sequence: ['block.card_only'],
            preferences: { show_default_blocks: false },
          },
        },
        theme: { color: '#0C8346' },
        handler: async (resp: {
          razorpay_order_id?: string;
          razorpay_payment_id: string;
          razorpay_signature?: string;
        }) => {
          try {
            await apiFetch('customer', '/payments/card-enrollment/verify', {
              method: 'POST',
              body: JSON.stringify({
                razorpay_order_id: resp.razorpay_order_id || '',
                razorpay_payment_id: resp.razorpay_payment_id,
                razorpay_signature: resp.razorpay_signature || '',
                consent_given: true,
              }),
            });
            await loadCards();
            setNotice(isHi ? 'कार्ड सुरक्षित रूप से सेव हो गया ✓' : 'Card tokenized & saved securely ✓');
          } catch (vErr) {
            setErrMsg(vErr instanceof Error ? vErr.message : 'Card enrollment verification failed');
          } finally {
            setBusy(false);
          }
        },
        modal: {
          ondismiss: () => setBusy(false),
        },
      });
      rzp.open();
    } catch (e) {
      setErrMsg(e instanceof Error ? e.message : 'Unable to start Razorpay card tokenization');
      setBusy(false);
    }
  };

  const handleRemoveSavedCard = async (tokenId: string) => {
    setBusy(true);
    setNotice(null);
    setErrMsg(null);
    try {
      await apiFetch('customer', `/payments/saved-cards/${encodeURIComponent(tokenId)}`, {
        method: 'DELETE',
      });
      setSavedCards((prev) => prev.filter((c) => c.token_id !== tokenId));
      setNotice(isHi ? 'सेव किया कार्ड हटाया गया ✓' : 'Saved card removed ✓');
    } catch (e) {
      setErrMsg(e instanceof Error ? e.message : 'Could not remove saved card');
    } finally {
      setBusy(false);
    }
  };

  if (!savedCardsActive) {
    return (
      <div className="p-4 rounded-[14px] bg-amber-50 border border-amber-200 space-y-1.5">
        <div className="text-xs font-extrabold text-amber-900 flex items-center gap-1.5">
          <ShieldCheck className="w-4 h-4" />
          {isHi ? 'सेव किए गए कार्ड अभी उपलब्ध नहीं हैं' : 'Saved Cards Not Available Yet'}
        </div>
        <p className="text-[11.5px] text-amber-900">
          {isHi
            ? 'कार्ड टोकनाइज़ेशन सुविधा Razorpay सक्रियण के बाद उपलब्ध होगी। आप चेकआउट पर क्रेडिट/डेबिट कार्ड से सुरक्षित भुगतान कर सकते हैं।'
            : 'Razorpay COFT card tokenization awaits merchant activation. Regular Credit & Debit Card payments remain active at Checkout.'}
        </p>
      </div>
    );
  }

  return (
    <div className="space-y-4">
      {notice && (
        <div className="p-3 rounded-xl bg-[#0C8346]/10 text-[#0C8346] text-xs font-bold">{notice}</div>
      )}
      {errMsg && (
        <div className="p-3 rounded-xl bg-rose-50 border border-rose-200 text-rose-700 text-xs font-bold">{errMsg}</div>
      )}

      <div className="bg-white rounded-[14px] border border-[#E5E7EB] p-4 space-y-2.5">
        <div className="flex items-center justify-between gap-2 flex-wrap">
          <span className="text-xs font-extrabold text-[#111827]">
            {isHi ? 'स्वीकृत कार्ड नेटवर्क' : 'Supported Card Networks'}
          </span>
          <span className="inline-flex items-center gap-1">
            <CardNetworkStrip height={20} />
            <CardNetworkLogo network="AMEX" height={20} />
          </span>
        </div>
        <p className="text-[11.5px] text-[#4B5563]">
          {isHi
            ? 'कच्चे कार्ड नंबर या CVV कभी यहां एकत्र या सहेजे नहीं जाते — केवल आपकी सहमति से Razorpay RBI-स्वीकृत टोकन सुरक्षित रहता है।'
            : 'Raw card numbers and CVVs are never collected or stored locally. Only Razorpay RBI COFT tokens are managed securely with your consent.'}
        </p>
      </div>

      {loadingCards ? (
        <div className="p-6 flex items-center justify-center">
          <Loader2 className="w-5 h-5 animate-spin text-[#0C8346]" />
        </div>
      ) : (
        <div className="space-y-3">
          {savedCards.length === 0 ? (
            <div className="bg-white rounded-[14px] border border-[#E5E7EB] p-5 text-center space-y-2">
              <div className="flex justify-center">
                <CardNetworkStrip height={24} />
              </div>
              <div className="text-sm font-extrabold text-[#111827]">
                {isHi ? 'अभी कोई कार्ड सेव नहीं है' : 'No saved cards yet'}
              </div>
              <p className="text-xs text-[#4B5563]">
                {isHi
                  ? 'Razorpay टोकनाइज़ेशन के ज़रिए अपना कार्ड सुरक्षित रूप से जोड़ें।'
                  : 'Add your Visa, Mastercard, or RuPay card securely using Razorpay COFT tokenization.'}
              </p>
            </div>
          ) : (
            <div className="space-y-2">
              {savedCards.map((c) => (
                <div
                  key={c.token_id}
                  className="bg-white rounded-[14px] border border-[#E5E7EB] p-3.5 flex items-center justify-between gap-3"
                >
                  <div className="flex items-center gap-3 min-w-0">
                    <CardNetworkLogo network={c.network} height={26} />
                    <div className="min-w-0">
                      <div className="text-sm font-extrabold text-[#111827]">
                        {c.network} •••• {c.last4}
                      </div>
                      <div className="text-[11px] text-[#4B5563]">
                        {[c.issuer, c.card_type?.toUpperCase(), c.expiry_month && c.expiry_year ? `Exp ${c.expiry_month}/${c.expiry_year}` : null]
                          .filter(Boolean)
                          .join(' • ')}
                      </div>
                    </div>
                  </div>
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => handleRemoveSavedCard(c.token_id)}
                    className="p-2 rounded-lg text-rose-600 hover:bg-rose-50"
                    title={isHi ? 'हटाएं' : 'Remove Card'}
                  >
                    <Trash2 className="w-4 h-4" />
                  </button>
                </div>
              ))}
            </div>
          )}

          <button
            type="button"
            disabled={busy}
            onClick={handleEnrollCardViaRazorpay}
            className="w-full py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs sm:text-sm font-extrabold flex items-center justify-center gap-2"
          >
            {busy && <Loader2 className="w-4 h-4 animate-spin" />}
            {isHi ? 'Razorpay से सुरक्षित कार्ड जोड़ें' : 'Add Card via Razorpay Tokenization'}
          </button>
        </div>
      )}
    </div>
  );
};
