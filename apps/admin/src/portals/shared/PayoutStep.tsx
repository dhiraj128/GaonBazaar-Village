import React, { useEffect, useState } from 'react';
import { Building2, CheckCircle2, Loader2, Wallet } from 'lucide-react';
import { apiFetch, lookupIfscDetails, type PortalLang } from './apiClient';

export interface PayoutDraft {
  payout_method: 'upi' | 'bank';
  upi_id: string;
  confirm_upi_id: string;
  account_holder_name: string;
  account_number: string;
  confirm_account_number: string;
  ifsc_code: string;
  bank_info?: string;
}

interface PayoutStepProps {
  role: 'vendor' | 'runner';
  lang: PortalLang;
  draft: PayoutDraft;
  onChange: (next: PayoutDraft) => void;
  defaultHolderName?: string;
  shopName?: string;
  standaloneSave?: boolean;
  onSaved?: (msg: string) => void;
}

export const PayoutStep: React.FC<PayoutStepProps> = ({
  role,
  lang,
  draft,
  onChange,
  defaultHolderName = '',
  shopName,
  standaloneSave = false,
  onSaved,
}) => {
  const isHi = lang === 'hi';
  const [ifscMeta, setIfscMeta] = useState<{ bank?: string; branch?: string } | null>(null);
  const [ifscErr, setIfscErr] = useState<string | null>(null);
  const [lookingUp, setLookingUp] = useState(false);
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState<string | null>(null);
  const [saveSuccess, setSaveSuccess] = useState<string | null>(null);

  useEffect(() => {
    const clean = draft.ifsc_code.trim().toUpperCase();
    if (draft.payout_method !== 'bank' || !/^[A-Z]{4}0[A-Z0-9]{6}$/.test(clean)) {
      setIfscMeta(null);
      setIfscErr(null);
      return;
    }
    let active = true;
    setLookingUp(true);
    setIfscErr(null);
    lookupIfscDetails(role, clean)
      .then((res) => {
        if (!active) return;
        setIfscMeta({ bank: res.BANK, branch: res.BRANCH });
      })
      .catch((err) => {
        if (!active) return;
        setIfscMeta(null);
        setIfscErr(err instanceof Error ? err.message : 'Invalid IFSC');
      })
      .finally(() => {
        if (active) setLookingUp(false);
      });
    return () => {
      active = false;
    };
  }, [draft.ifsc_code, draft.payout_method, role]);

  const handleSaveStandalone = async () => {
    setSaveError(null);
    setSaveSuccess(null);

    if (draft.payout_method === 'upi') {
      const u1 = draft.upi_id.trim().toLowerCase();
      const u2 = draft.confirm_upi_id.trim().toLowerCase();
      if (!/^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64}$/.test(u1)) {
        setSaveError(isHi ? 'कृपया मान्य UPI ID दर्ज करें' : 'Please enter a valid UPI ID (e.g. name@oksbi).');
        return;
      }
      if (u1 !== u2) {
        setSaveError(isHi ? 'दोनों UPI ID मेल नहीं खातीं' : 'UPI ID and Confirm UPI ID do not match.');
        return;
      }
    } else {
      const a1 = draft.account_number.replace(/\D/g, '');
      const a2 = draft.confirm_account_number.replace(/\D/g, '');
      if (a1.length < 9 || a1.length > 18) {
        setSaveError(isHi ? 'बैंक खाता संख्या 9 से 18 अंकों की होनी चाहिए।' : 'Bank account number must be 9-18 digits.');
        return;
      }
      if (a1 !== a2) {
        setSaveError(isHi ? 'दोनों खाता संख्याएँ मेल नहीं खातीं' : 'Account numbers do not match.');
        return;
      }
      if (!/^[A-Z]{4}0[A-Z0-9]{6}$/.test(draft.ifsc_code.trim().toUpperCase())) {
        setSaveError(isHi ? 'कृपया मान्य 11-अक्षरी IFSC कोड दर्ज करें।' : 'Please enter a valid 11-character IFSC code.');
        return;
      }
    }

    setSaving(true);
    try {
      const res = await apiFetch<{ message?: string }>(role, '/payments/payout-setup', {
        method: 'POST',
        body: JSON.stringify({
          role,
          payout_method: draft.payout_method,
          account_holder_name: (draft.account_holder_name || defaultHolderName || 'Partner').trim(),
          shop_name: shopName,
          upi_id: draft.payout_method === 'upi' ? draft.upi_id.trim().toLowerCase() : undefined,
          account_number: draft.payout_method === 'bank' ? draft.account_number.replace(/\D/g, '') : undefined,
          confirm_account_number: draft.payout_method === 'bank' ? draft.confirm_account_number.replace(/\D/g, '') : undefined,
          ifsc_code: draft.payout_method === 'bank' ? draft.ifsc_code.trim().toUpperCase() : undefined,
        }),
      });
      const okMsg = res.message || (isHi ? 'पेआउट विवरण सहेजा गया।' : 'Payout account saved cleanly.');
      setSaveSuccess(okMsg);
      onSaved?.(okMsg);
    } catch (e) {
      setSaveError(e instanceof Error ? e.message : 'Failed to save payout account');
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="space-y-4">
      <div className="grid grid-cols-2 gap-2.5">
        <button
          type="button"
          onClick={() => onChange({ ...draft, payout_method: 'upi' })}
          className={`p-3 rounded-xl border-2 text-left transition flex items-center gap-2 ${
            draft.payout_method === 'upi'
              ? 'border-emerald-600 bg-emerald-50 text-emerald-950'
              : 'border-slate-200 bg-white text-slate-600 hover:bg-slate-50'
          }`}
        >
          <Wallet className="w-4 h-4 shrink-0 text-emerald-600" />
          <div>
            <div className="text-xs font-extrabold">{isHi ? 'UPI आईडी' : 'UPI ID'}</div>
            <div className="text-[10px] text-slate-500">PhonePe / GPay / Paytm</div>
          </div>
        </button>

        <button
          type="button"
          onClick={() => onChange({ ...draft, payout_method: 'bank' })}
          className={`p-3 rounded-xl border-2 text-left transition flex items-center gap-2 ${
            draft.payout_method === 'bank'
              ? 'border-emerald-600 bg-emerald-50 text-emerald-950'
              : 'border-slate-200 bg-white text-slate-600 hover:bg-slate-50'
          }`}
        >
          <Building2 className="w-4 h-4 shrink-0 text-emerald-600" />
          <div>
            <div className="text-xs font-extrabold">{isHi ? 'बैंक खाता + IFSC' : 'Bank Account'}</div>
            <div className="text-[10px] text-slate-500">NEFT / IMPS Direct</div>
          </div>
        </button>
      </div>

      {draft.payout_method === 'upi' ? (
        <div className="space-y-3">
          <div>
            <label className="block text-xs font-bold text-slate-700 mb-1">
              {isHi ? 'अपना सक्रिय UPI ID दर्ज करें *' : 'Enter Active UPI ID *'}
            </label>
            <input
              type="text"
              value={draft.upi_id}
              onChange={(e) => onChange({ ...draft, upi_id: e.target.value.trim() })}
              placeholder="mobile@ybl / name@oksbi"
              className="w-full px-3 py-2.5 rounded-xl border border-slate-300 text-xs font-bold outline-none focus:ring-2 focus:ring-emerald-500"
            />
          </div>
          <div>
            <label className="block text-xs font-bold text-slate-700 mb-1">
              {isHi ? 'UPI ID की पुनः पुष्टि करें *' : 'Confirm UPI ID *'}
            </label>
            <input
              type="text"
              value={draft.confirm_upi_id}
              onChange={(e) => onChange({ ...draft, confirm_upi_id: e.target.value.trim() })}
              placeholder="Re-enter UPI ID"
              className="w-full px-3 py-2.5 rounded-xl border border-slate-300 text-xs font-bold outline-none focus:ring-2 focus:ring-emerald-500"
            />
          </div>
        </div>
      ) : (
        <div className="space-y-3">
          <div>
            <label className="block text-xs font-bold text-slate-700 mb-1">
              {isHi ? 'खाताधारक का नाम *' : 'Account Holder Name *'}
            </label>
            <input
              type="text"
              value={draft.account_holder_name}
              onChange={(e) => onChange({ ...draft, account_holder_name: e.target.value })}
              placeholder={defaultHolderName || 'Full name in passbook'}
              className="w-full px-3 py-2.5 rounded-xl border border-slate-300 text-xs font-bold outline-none focus:ring-2 focus:ring-emerald-500"
            />
          </div>
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <div>
              <label className="block text-xs font-bold text-slate-700 mb-1">
                {isHi ? 'बैंक खाता संख्या *' : 'Bank Account Number *'}
              </label>
              <input
                type="text"
                inputMode="numeric"
                value={draft.account_number}
                onChange={(e) => onChange({ ...draft, account_number: e.target.value.replace(/\D/g, '') })}
                placeholder="9 to 18 digits"
                className="w-full px-3 py-2.5 rounded-xl border border-slate-300 text-xs font-bold outline-none"
              />
            </div>
            <div>
              <label className="block text-xs font-bold text-slate-700 mb-1">
                {isHi ? 'खाता संख्या पुनः दर्ज करें *' : 'Confirm Account Number *'}
              </label>
              <input
                type="text"
                inputMode="numeric"
                value={draft.confirm_account_number}
                onChange={(e) => onChange({ ...draft, confirm_account_number: e.target.value.replace(/\D/g, '') })}
                placeholder="Re-enter account number"
                className="w-full px-3 py-2.5 rounded-xl border border-slate-300 text-xs font-bold outline-none"
              />
            </div>
          </div>

          <div>
            <label className="block text-xs font-bold text-slate-700 mb-1">
              {isHi ? 'IFSC कोड (11 अक्षर) *' : 'IFSC Code (11 Characters) *'}
            </label>
            <input
              type="text"
              maxLength={11}
              value={draft.ifsc_code}
              onChange={(e) => onChange({ ...draft, ifsc_code: e.target.value.toUpperCase() })}
              placeholder="e.g. SBIN0001234"
              className="w-full px-3 py-2.5 rounded-xl border border-slate-300 text-xs font-bold uppercase tracking-wider outline-none"
            />
            {lookingUp && (
              <p className="text-[11px] text-slate-500 mt-1 flex items-center gap-1">
                <Loader2 className="w-3 h-3 animate-spin" />
                Checking IFSC...
              </p>
            )}
            {ifscMeta?.bank && (
              <p className="text-[11px] font-bold text-emerald-700 mt-1 flex items-center gap-1">
                <CheckCircle2 className="w-3.5 h-3.5" />
                {ifscMeta.bank} {ifscMeta.branch ? `• ${ifscMeta.branch}` : ''}
              </p>
            )}
            {ifscErr && <p className="text-[11px] font-semibold text-red-600 mt-1">{ifscErr}</p>}
          </div>
        </div>
      )}

      {standaloneSave && (
        <div className="space-y-2 pt-1">
          {saveError && <p className="text-xs font-semibold text-red-600">{saveError}</p>}
          {saveSuccess && <p className="text-xs font-semibold text-emerald-700">{saveSuccess}</p>}
          <button
            type="button"
            disabled={saving}
            onClick={handleSaveStandalone}
            className="w-full py-2.5 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-extrabold flex items-center justify-center gap-2 disabled:opacity-50"
          >
            {saving && <Loader2 className="w-4 h-4 animate-spin" />}
            {isHi ? 'पेआउट विवरण सहेजें' : 'Save Payout Details'}
          </button>
        </div>
      )}
    </div>
  );
};

export default PayoutStep;
