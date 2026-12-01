import React, { useState, useEffect } from 'react';
import { ShieldCheck, ArrowRight, Zap, CheckCircle2, RefreshCw } from 'lucide-react';

interface CustomerCheckoutProps {
  orderId: string;
  amount: number;
  customerName: string;
  customerPhone: string;
  onPaymentSuccess: (paymentId: string) => void;
  onPaymentFailure: (error: string) => void;
  onCancel?: () => void;
}

export const CustomerCheckout: React.FC<CustomerCheckoutProps> = ({
  orderId,
  amount,
  customerName,
  customerPhone,
  onPaymentSuccess,
  onPaymentFailure,
  onCancel,
}) => {
  const [selectedUpiApp, setSelectedUpiApp] = useState<'gpay' | 'phonepe' | 'paytm' | 'other_upi'>('gpay');
  const [isProcessing, setIsProcessing] = useState(false);
  const [statusMessage, setStatusMessage] = useState<string | null>(null);
  const formattedAmount = amount.toFixed(2);

  const upiApps = [
    { id: 'gpay', name: 'Google Pay', tagline: 'Pay via Razorpay UPI Intent', icon: 'GPay', color: 'border-blue-500 bg-blue-50/50 text-blue-700', badgeColor: 'bg-blue-100 text-blue-800' },
    { id: 'phonepe', name: 'PhonePe', tagline: 'Pay via Razorpay UPI Intent', icon: 'PhonePe', color: 'border-purple-500 bg-purple-50/50 text-purple-700', badgeColor: 'bg-purple-100 text-purple-800' },
    { id: 'paytm', name: 'Paytm UPI', tagline: 'Pay via Razorpay UPI Intent', icon: 'Paytm', color: 'border-sky-500 bg-sky-50/50 text-sky-700', badgeColor: 'bg-sky-100 text-sky-800' },
    { id: 'other_upi', name: 'Other UPI Apps', tagline: 'BHIM, Cred & All Bank UPI', icon: 'UPI', color: 'border-emerald-500 bg-emerald-50/50 text-emerald-700', badgeColor: 'bg-emerald-100 text-emerald-800' },
  ];

  useEffect(() => {
    const scriptId = 'razorpay-checkout-js';
    if (!document.getElementById(scriptId)) {
      const s = document.createElement('script');
      s.id = scriptId;
      s.src = 'https://checkout.razorpay.com/v1/checkout.js';
      s.async = true;
      document.body.appendChild(s);
    }
  }, []);

  const checkServerStatus = async () => {
    try {
      const res = await fetch(`/api/v1/payments/upi-status/${orderId}`);
      if (res.ok) {
        const data = await res.json();
        if (data.payment_status === 'PAID') {
          onPaymentSuccess(data.transaction_id || 'RAZORPAY_CONFIRMED');
          return;
        }
        setStatusMessage(`Current payment status: ${data.payment_status}`);
      }
    } catch {
      setStatusMessage('Unable to refresh status right now.');
    }
  };

  const triggerRazorpayPayment = async () => {
    setIsProcessing(true);
    setStatusMessage(null);
    const token = localStorage.getItem('token') || localStorage.getItem('access_token') || '';
    try {
      const rzpOrderRes = await fetch('/api/v1/payments/razorpay/order', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          ...(token ? { Authorization: `Bearer ${token}` } : {}),
        },
        body: JSON.stringify({ order_id: orderId }),
      });
      const rzpData = await rzpOrderRes.json();
      if (!rzpOrderRes.ok || !rzpData.key_id || !rzpData.razorpay_order_id) {
        throw new Error(rzpData.detail || 'Razorpay gateway unavailable');
      }

      const RazorpayCtor = (window as any).Razorpay;
      if (!RazorpayCtor) {
        throw new Error('Razorpay Checkout SDK is still loading. Please retry.');
      }

      const rzp = new RazorpayCtor({
        key: rzpData.key_id,
        amount: rzpData.amount,
        currency: rzpData.currency || 'INR',
        order_id: rzpData.razorpay_order_id,
        name: 'Apna GaonBazaar',
        description: rzpData.description || `Order #${orderId.slice(-6)}`,
        prefill: { name: customerName, contact: customerPhone, method: 'upi' },
        config: {
          display: {
            blocks: { upi_only: { name: 'Pay with UPI', instruments: [{ method: 'upi', flows: ['intent'] }] } },
            hide: [{ method: 'card' }, { method: 'netbanking' }, { method: 'wallet' }, { method: 'emi' }],
            sequence: ['block.upi_only'],
            preferences: { show_default_blocks: false },
          },
        },
        handler: async (resp: any) => {
          const verifyRes = await fetch('/api/v1/payments/razorpay/verify', {
            method: 'POST',
            headers: {
              'Content-Type': 'application/json',
              ...(token ? { Authorization: `Bearer ${token}` } : {}),
            },
            body: JSON.stringify({
              order_id: orderId,
              razorpay_order_id: resp.razorpay_order_id,
              razorpay_payment_id: resp.razorpay_payment_id,
              razorpay_signature: resp.razorpay_signature,
            }),
          });
          const verifyData = await verifyRes.json();
          if (verifyRes.ok && verifyData.status === 'SUCCESS') {
            onPaymentSuccess(verifyData.payment_id);
          } else {
            onPaymentFailure(verifyData.detail || 'Payment signature verification failed');
          }
        },
        modal: {
          ondismiss: () => setStatusMessage('Payment window closed. Order saved safely; retry or switch to COD.'),
        },
      });
      rzp.open();
    } catch (err: any) {
      onPaymentFailure(err.message || 'Razorpay payment failed');
    } finally {
      setIsProcessing(false);
    }
  };

  return (
    <div className="bg-white rounded-3xl p-5 shadow-xl border border-slate-100 max-w-md w-full mx-auto">
      <div className="flex items-center justify-between pb-4 border-b border-slate-100">
        <div>
          <span className="text-[11px] font-bold tracking-wider text-emerald-700 uppercase bg-emerald-50 px-2 py-0.5 rounded-full">
            Verified Razorpay UPI
          </span>
          <h2 className="text-base font-extrabold text-slate-900 mt-1">Pay via UPI</h2>
          <p className="text-xs text-slate-500">Confirmed via Razorpay signature &amp; webhook</p>
        </div>
        <div className="text-right">
          <p className="text-[11px] text-slate-400 font-medium">To Pay</p>
          <p className="text-xl font-black text-slate-900 font-mono">₹{formattedAmount}</p>
        </div>
      </div>

      <div className="space-y-2.5 my-4">
        {upiApps.map((app) => {
          const isSelected = selectedUpiApp === app.id;
          return (
            <div
              key={app.id}
              onClick={() => setSelectedUpiApp(app.id as any)}
              className={`p-3.5 rounded-2xl border-2 transition-all cursor-pointer flex items-center justify-between ${
                isSelected ? `${app.color} shadow-sm scale-[1.01]` : 'border-slate-200 bg-white hover:border-slate-300'
              }`}
            >
              <div className="flex items-center space-x-3">
                <div className="w-10 h-10 rounded-xl bg-white border border-slate-200 flex items-center justify-center font-black text-xs shadow-2xs">
                  {app.icon}
                </div>
                <div>
                  <span className="text-xs font-bold text-slate-900 block">{app.name}</span>
                  <span className="text-[10px] text-slate-500">{app.tagline}</span>
                </div>
              </div>
              {isSelected ? <CheckCircle2 className="w-5 h-5 text-emerald-600" /> : <div className="w-4 h-4 rounded-full border-2 border-slate-300" />}
            </div>
          );
        })}
      </div>

      {statusMessage && (
        <div className="mb-3 p-2.5 bg-amber-50 border border-amber-200 rounded-xl text-xs text-amber-900 flex items-center justify-between gap-2">
          <span>{statusMessage}</span>
          <button type="button" onClick={checkServerStatus} className="inline-flex items-center gap-1 font-bold underline">
            <RefreshCw className="w-3 h-3" /> Check
          </button>
        </div>
      )}

      <div className="flex items-center space-x-2 bg-emerald-50/70 p-2.5 rounded-xl border border-emerald-100 text-[11px] text-emerald-800 mb-4">
        <ShieldCheck className="w-4 h-4 text-emerald-600 shrink-0" />
        <span>Settled to verified Apna GaonBazaar Razorpay merchant account.</span>
      </div>

      <div className="space-y-2">
        <button
          onClick={triggerRazorpayPayment}
          disabled={isProcessing}
          className="w-full py-3.5 bg-emerald-600 hover:bg-emerald-700 text-white rounded-2xl font-bold text-sm shadow-lg shadow-emerald-600/25 flex items-center justify-center space-x-2 transition disabled:opacity-50"
        >
          <Zap className="w-4 h-4 fill-white" />
          <span>{isProcessing ? 'Opening Razorpay UPI...' : `Pay ₹${formattedAmount} via Razorpay UPI`}</span>
          <ArrowRight className="w-4 h-4 ml-1" />
        </button>

        {onCancel && (
          <button onClick={onCancel} disabled={isProcessing} className="w-full py-2.5 text-xs font-semibold text-slate-500 hover:text-slate-700 transition">
            Cancel &amp; Return
          </button>
        )}
      </div>
    </div>
  );
};
