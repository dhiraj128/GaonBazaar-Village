import React, { useState, useEffect } from 'react';
import {
  CircleDollarSign,
  Wallet,
  Download,
  CheckCircle,
  FileSpreadsheet,
  Building,
  CreditCard,
  ShieldAlert,
  ArrowDownToLine,
  Receipt,
  X,
  IndianRupee,
  Lock,
  PlusCircle,
  History,
  Store,
  Bike,
  AlertTriangle,
  BadgeAlert,
  CheckCircle2,
  Clock,
  Sparkles
} from 'lucide-react';
import type { AdminDataScope, SettlementLedger, CodReconciliationItem, PartnerPayoutItem } from '../types';
import type { Language } from '../i18n';
import { translations } from '../i18n';
import { adminApi } from '../api';

interface FinancialsLedgerViewProps {
  ledger: SettlementLedger | null;
  codItems: CodReconciliationItem[];
  onRecordCodDeposit: (runnerId: string, amount: number, receiptReference?: string, notes?: string) => Promise<void>;
  onDownloadVendorCsv: () => Promise<void>;
  onDownloadRunnerCsv: () => Promise<void>;
  onRefresh?: () => Promise<void>;
  lang?: Language;
  scope?: AdminDataScope;
}

export const FinancialsLedgerView: React.FC<FinancialsLedgerViewProps> = ({
  ledger,
  codItems,
  onRecordCodDeposit,
  onDownloadVendorCsv,
  onDownloadRunnerCsv,
  onRefresh,
  lang = 'en',
  scope = 'production',
}) => {
  const t = translations[lang];
  const [activeTab, setActiveTab] = useState<'vendors' | 'runners' | 'cod' | 'history'>('vendors');

  // Manual Payout Modal State
  const [showPayoutModal, setShowPayoutModal] = useState<boolean>(false);
  const [payoutPartnerType, setPayoutPartnerType] = useState<'vendor' | 'runner'>('vendor');
  const [payoutPartnerId, setPayoutPartnerId] = useState<string>('');
  const [payoutRecipientName, setPayoutRecipientName] = useState<string>('');
  const [payoutMaxAmount, setPayoutMaxAmount] = useState<number>(0);
  const [payoutAmount, setPayoutAmount] = useState<string>('');
  const [payoutMethod, setPayoutMethod] = useState<'UPI' | 'BANK_TRANSFER' | 'CASH'>('UPI');
  const [payoutReference, setPayoutReference] = useState<string>('');
  const [payoutDate, setPayoutDate] = useState<string>(new Date().toISOString().slice(0, 10));
  const [payoutNotes, setPayoutNotes] = useState<string>('');
  const [isSubmittingPayout, setIsSubmittingPayout] = useState<boolean>(false);
  const [payoutError, setPayoutError] = useState<string | null>(null);
  const [payoutSuccess, setPayoutSuccess] = useState<string | null>(null);

  // COD Deposit Modal State
  const [selectedCodRunner, setSelectedCodRunner] = useState<CodReconciliationItem | null>(null);
  const [depositAmountInput, setDepositAmountInput] = useState<number>(0);
  const [receiptRefInput, setReceiptRefInput] = useState<string>('');
  const [depositNotes, setDepositNotes] = useState<string>('Cash received and reconciled at Muzaffarpur Operations Hub');
  const [isDepositSubmitting, setIsDepositSubmitting] = useState<boolean>(false);

  // Partner Ledger Adjustment / Hold Release / Compensation Modal State
  const [adjModalOpen, setAdjModalOpen] = useState<boolean>(false);
  const [adjPartnerType, setAdjPartnerType] = useState<'vendor' | 'runner'>('vendor');
  const [adjPartnerId, setAdjPartnerId] = useState<string>('');
  const [adjPartnerName, setAdjPartnerName] = useState<string>('');
  const [adjType, setAdjType] = useState<string>('HOLD_RELEASE');
  const [adjAmount, setAdjAmount] = useState<string>('0');
  const [adjResponsibility, setAdjResponsibility] = useState<string>('PLATFORM');
  const [adjReason, setAdjReason] = useState<string>('');
  const [adjNotes, setAdjNotes] = useState<string>('');
  const [adjError, setAdjError] = useState<string | null>(null);
  const [adjSubmitting, setAdjSubmitting] = useState<boolean>(false);

  const openAdjustmentModal = (
    partnerType: 'vendor' | 'runner',
    partnerId: string,
    partnerName: string,
    defaultType: string,
    defaultAmount: number = 0
  ) => {
    setAdjPartnerType(partnerType);
    setAdjPartnerId(partnerId);
    setAdjPartnerName(partnerName);
    setAdjType(defaultType);
    setAdjAmount(defaultAmount > 0 ? defaultAmount.toFixed(2) : '0');
    setAdjResponsibility(partnerType === 'vendor' ? 'PLATFORM' : 'CUSTOMER');
    setAdjReason('');
    setAdjNotes('');
    setAdjError(null);
    setAdjModalOpen(true);
  };

  const handleSubmitAdjustment = async () => {
    const amt = parseFloat(adjAmount);
    if (isNaN(amt) || amt < 0) {
      setAdjError('Please enter a valid non-negative amount.');
      return;
    }
    if (amt === 0 && adjType !== 'VERIFIED_DAMAGE_RESPONSIBILITY' && adjType !== 'HOLD_RELEASE') {
      setAdjError('Amount must be greater than ₹0 for this adjustment type.');
      return;
    }
    if (!adjReason.trim()) {
      setAdjError('Reason is required for the audit ledger.');
      return;
    }
    setAdjSubmitting(true);
    setAdjError(null);
    try {
      await adminApi.createPartnerAdjustment({
        partner_type: adjPartnerType,
        partner_id: adjPartnerId,
        adjustment_type: adjType,
        amount: amt,
        responsibility: adjResponsibility,
        reason: adjReason.trim(),
        notes: adjNotes.trim() || undefined,
      });
      if (onRefresh) {
        await onRefresh();
      }
      setAdjModalOpen(false);
    } catch (e: any) {
      setAdjError(e?.message || 'Failed to record adjustment');
    } finally {
      setAdjSubmitting(false);
    }
  };

  // History Ledger State
  const [payoutHistory, setPayoutHistory] = useState<PartnerPayoutItem[]>([]);
  const [isLoadingHistory, setIsLoadingHistory] = useState<boolean>(false);

  const fetchHistory = async () => {
    setIsLoadingHistory(true);
    try {
      const data = await adminApi.getPayoutHistory(undefined, undefined, scope);
      setPayoutHistory(data);
    } catch (e) {
      console.error('Failed to load payout history', e);
    } finally {
      setIsLoadingHistory(false);
    }
  };

  useEffect(() => {
    if (activeTab === 'history') {
      fetchHistory();
    }
  }, [activeTab, scope]);

  const handleOpenPayoutModal = (
    type: 'vendor' | 'runner',
    id: string,
    name: string,
    unpaid: number
  ) => {
    setPayoutPartnerType(type);
    setPayoutPartnerId(id);
    setPayoutRecipientName(name);
    setPayoutMaxAmount(unpaid);
    setPayoutAmount(unpaid > 0 ? unpaid.toString() : '');
    setPayoutMethod('UPI');
    setPayoutReference('');
    setPayoutDate(new Date().toISOString().slice(0, 10));
    setPayoutNotes('');
    setPayoutError(null);
    setPayoutSuccess(null);
    setShowPayoutModal(true);
  };

  const handleOpenGenericPayoutModal = () => {
    const defaultVendor = ledger?.vendor_settlements?.[0];
    const initialType = 'vendor';
    const initialId = defaultVendor?.store_id || '';
    const initialName = defaultVendor?.store_name || '';
    const vHeld = defaultVendor?.held_amount ?? defaultVendor?.held_vendor_amount ?? 0;
    const vUnp = defaultVendor?.unpaid_balance ?? defaultVendor?.total_payout ?? 0;
    const initialAvail = defaultVendor?.available_for_payout ?? Math.max(0, vUnp - vHeld);

    handleOpenPayoutModal(initialType, initialId, initialName, initialAvail);
  };

  const handlePartnerSelectChange = (partnerId: string) => {
    setPayoutPartnerId(partnerId);
    if (payoutPartnerType === 'vendor') {
      const v = ledger?.vendor_settlements.find((item) => item.store_id === partnerId);
      if (v) {
        setPayoutRecipientName(v.store_name);
        const held = v.held_amount ?? v.held_vendor_amount ?? 0;
        const unp = v.unpaid_balance ?? v.total_payout;
        const avail = v.available_for_payout ?? Math.max(0, unp - held);
        setPayoutMaxAmount(avail);
        setPayoutAmount(avail > 0 ? avail.toString() : '');
      }
    } else {
      const r = ledger?.runner_settlements.find((item) => item.runner_id === partnerId);
      if (r) {
        setPayoutRecipientName(r.runner_name || r.runner_id);
        const held = r.held_amount ?? 0;
        const unp = r.unpaid_balance ?? r.total_payout;
        const avail = r.available_for_payout ?? Math.max(0, unp - held);
        setPayoutMaxAmount(avail);
        setPayoutAmount(avail > 0 ? avail.toString() : '');
      }
    }
    setPayoutError(null);
  };

  const handlePartnerTypeToggle = (type: 'vendor' | 'runner') => {
    setPayoutPartnerType(type);
    if (type === 'vendor') {
      const v = ledger?.vendor_settlements?.[0];
      setPayoutPartnerId(v?.store_id || '');
      setPayoutRecipientName(v?.store_name || '');
      const held = v ? (v.held_amount ?? v.held_vendor_amount ?? 0) : 0;
      const unp = v ? (v.unpaid_balance ?? v.total_payout) : 0;
      const avail = v ? (v.available_for_payout ?? Math.max(0, unp - held)) : 0;
      setPayoutMaxAmount(avail);
      setPayoutAmount(avail > 0 ? avail.toString() : '');
    } else {
      const r = ledger?.runner_settlements?.[0];
      setPayoutPartnerId(r?.runner_id || '');
      setPayoutRecipientName(r?.runner_name || r?.runner_id || '');
      const held = r ? (r.held_amount ?? 0) : 0;
      const unp = r ? (r.unpaid_balance ?? r.total_payout) : 0;
      const avail = r ? (r.available_for_payout ?? Math.max(0, unp - held)) : 0;
      setPayoutMaxAmount(avail);
      setPayoutAmount(avail > 0 ? avail.toString() : '');
    }
    setPayoutError(null);
  };

  const handleConfirmManualPayout = async () => {
    const amt = parseFloat(payoutAmount);
    if (isNaN(amt) || amt <= 0) {
      setPayoutError('Please enter a valid payout amount greater than zero.');
      return;
    }
    if (amt > payoutMaxAmount + 0.05) {
      setPayoutError(`Amount of ₹${amt.toFixed(2)} exceeds remaining unpaid balance of ₹${payoutMaxAmount.toFixed(2)}. Overpayment is prohibited.`);
      return;
    }
    if (!payoutReference.trim()) {
      setPayoutError('Payment Reference / UTR / Cash receipt number is required.');
      return;
    }

    setIsSubmittingPayout(true);
    setPayoutError(null);
    setPayoutSuccess(null);

    try {
      const res = await adminApi.recordManualPayout({
        partner_type: payoutPartnerType,
        partner_id: payoutPartnerId,
        amount: amt,
        payment_method: payoutMethod,
        transaction_reference: payoutReference.trim().toUpperCase(),
        payment_date: payoutDate ? `${payoutDate}T12:00:00Z` : undefined,
        notes: payoutNotes.trim() || undefined,
      });

      setPayoutSuccess(`Manual payout of ₹${amt.toFixed(2)} to ${payoutRecipientName} recorded successfully! Reference: ${res.transaction_reference}`);
      if (onRefresh) {
        await onRefresh();
      }
      if (activeTab === 'history') {
        await fetchHistory();
      }
      setTimeout(() => {
        setShowPayoutModal(false);
      }, 1500);
    } catch (e: any) {
      setPayoutError(e.message || 'Failed to record manual payout');
    } finally {
      setIsSubmittingPayout(false);
    }
  };

  const handleOpenDepositModal = (item: CodReconciliationItem) => {
    setSelectedCodRunner(item);
    setDepositAmountInput(item.cash_held_inr);
    setReceiptRefInput(`HUB-REC-${Date.now().toString().slice(-6)}`);
  };

  const handleConfirmDeposit = async () => {
    if (!selectedCodRunner) return;
    if (depositAmountInput <= 0) {
      alert(lang === 'hi' ? 'कृपया मान्य जमा राशि दर्ज करें।' : 'Please enter a valid deposit amount.');
      return;
    }
    setIsDepositSubmitting(true);
    try {
      await onRecordCodDeposit(
        selectedCodRunner.runner_id,
        depositAmountInput,
        receiptRefInput,
        depositNotes
      );
      if (onRefresh) {
        await onRefresh();
      }
      alert(lang === 'hi' ? `₹${depositAmountInput} नकद सफलतापूर्वक प्राप्त एवं जमा दर्ज किया गया!` : `Successfully marked ₹${depositAmountInput} cash as Received & Deposited!`);
      setSelectedCodRunner(null);
    } catch (e: any) {
      alert(`${lang === 'hi' ? 'सीओडी जमा त्रुटि' : 'Deposit reconciliation error'}: ${e.message}`);
    } finally {
      setIsDepositSubmitting(false);
    }
  };

  const totalCodHeld = codItems.reduce((acc, c) => acc + c.cash_held_inr, 0);

  return (
    <div className="space-y-6">
      {/* Module Navigation Header */}
      <div className="bg-gradient-to-r from-emerald-950 via-teal-950 to-slate-900 rounded-3xl p-6 text-white shadow-xl flex flex-col md:flex-row md:items-center justify-between gap-5 border border-emerald-800/40">
        <div>
          <div className="flex items-center space-x-2 text-emerald-400 text-xs font-bold uppercase tracking-wider mb-1.5">
            <ShieldAlert className="w-4 h-4 text-emerald-400" />
            <span>Authoritative Manual Settlement Clearinghouse</span>
          </div>
          <h2 className="text-xl font-black text-white">
            {lang === 'hi' ? 'गांवबाज़ार वित्तीय बहीखाता एवं निपटान' : 'Apna GaonBazaar Financial Ledger & Disbursements'}
          </h2>
          <p className="text-xs text-slate-300 mt-1 max-w-2xl leading-relaxed">
            Direct external UPI, NEFT, and Cash payouts recorded manually by Super Admin.
            Enforces 0% vendor commission, 0% deduction on COD orders, and transparent 2% + 18% GST processing deduction on Razorpay online orders only.
          </p>
        </div>

        {/* Global Action Controls */}
        <div className="flex flex-wrap items-center gap-2.5 shrink-0">
          <button
            onClick={handleOpenGenericPayoutModal}
            className="px-4 py-2.5 bg-emerald-500 hover:bg-emerald-600 active:scale-95 text-slate-950 font-black rounded-xl text-xs flex items-center space-x-2 shadow-lg shadow-emerald-500/30 transition"
          >
            <PlusCircle className="w-4 h-4" />
            <span>Record Manual Payout</span>
          </button>
          <button
            onClick={onDownloadVendorCsv}
            className="px-3.5 py-2.5 bg-white/10 hover:bg-white/20 text-white rounded-xl text-xs font-bold flex items-center space-x-1.5 transition border border-white/20 active:scale-95"
            title="Export Unpaid Vendors CSV"
          >
            <Download className="w-4 h-4" />
            <span>Vendor Unpaid CSV</span>
          </button>
          <button
            onClick={onDownloadRunnerCsv}
            className="px-3.5 py-2.5 bg-white/10 hover:bg-white/20 text-white rounded-xl text-xs font-bold flex items-center space-x-1.5 transition border border-white/20 active:scale-95"
            title="Export Unpaid Runners CSV"
          >
            <Download className="w-4 h-4" />
            <span>Runner Unpaid CSV</span>
          </button>
        </div>
      </div>

      {/* Top Financial Pulse Cards */}
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-5 gap-3.5">
        {/* Card 1: Customer Collected */}
        <div className="bg-white p-4.5 rounded-2xl border border-slate-200 shadow-xs">
          <div className="flex items-center justify-between mb-1.5">
            <span className="text-[10px] font-extrabold text-slate-500 uppercase tracking-wider">
              Customer Gross Collected
            </span>
            <div className="w-7 h-7 rounded-lg bg-slate-100 text-slate-700 flex items-center justify-center">
              <CircleDollarSign className="w-3.5 h-3.5" />
            </div>
          </div>
          <div className="text-xl font-black text-slate-900">
            ₹{(ledger?.total_customer_collected || 0).toLocaleString('en-IN', { minimumFractionDigits: 2 })}
          </div>
          <div className="text-[10px] text-slate-400 mt-1">
            Across {ledger?.total_delivered_orders || 0} delivered orders
          </div>
        </div>

        {/* Card 2: Vendor Net Payable */}
        <div className="bg-white p-4.5 rounded-2xl border border-slate-200 shadow-xs">
          <div className="flex items-center justify-between mb-1.5">
            <span className="text-[10px] font-extrabold text-emerald-700 uppercase tracking-wider">
              Vendor Net Payable
            </span>
            <div className="w-7 h-7 rounded-lg bg-emerald-50 text-emerald-700 flex items-center justify-center">
              <Store className="w-3.5 h-3.5" />
            </div>
          </div>
          <div className="text-xl font-black text-emerald-700">
            ₹{(ledger?.total_vendor_payable || 0).toLocaleString('en-IN', { minimumFractionDigits: 2 })}
          </div>
          <div className="text-[10px] text-slate-500 mt-1 flex justify-between font-medium">
            <span>Gross: ₹{(ledger?.vendor_gross_payable ?? ledger?.total_vendor_payable ?? 0).toLocaleString('en-IN')}</span>
            <span className="text-amber-700 font-bold">Due: ₹{(ledger?.total_vendor_unpaid || 0).toLocaleString('en-IN')}</span>
          </div>
        </div>

        {/* Card 3: Runner Payable (80% Delivery Split) */}
        <div className="bg-white p-4.5 rounded-2xl border border-slate-200 shadow-xs">
          <div className="flex items-center justify-between mb-1.5">
            <span className="text-[10px] font-extrabold text-blue-700 uppercase tracking-wider">
              Runner Payable (80%)
            </span>
            <div className="w-7 h-7 rounded-lg bg-blue-50 text-blue-700 flex items-center justify-center">
              <Bike className="w-3.5 h-3.5" />
            </div>
          </div>
          <div className="text-xl font-black text-blue-700">
            ₹{(ledger?.total_runner_payable || 0).toLocaleString('en-IN', { minimumFractionDigits: 2 })}
          </div>
          <div className="text-[10px] text-slate-500 mt-1 flex justify-between font-medium">
            <span>Paid: ₹{(ledger?.total_runner_paid || 0).toLocaleString('en-IN')}</span>
            <span className="text-amber-700 font-bold">Due: ₹{(ledger?.total_runner_unpaid || 0).toLocaleString('en-IN')}</span>
          </div>
        </div>

        {/* Card 4: Net Platform Profit */}
        <div className="bg-gradient-to-br from-purple-50 to-indigo-50/60 p-4.5 rounded-2xl border border-purple-200 shadow-xs">
          <div className="flex items-center justify-between mb-1.5">
            <span className="text-[10px] font-extrabold text-purple-900 uppercase tracking-wider">
              Net Platform Profit
            </span>
            <div className="w-7 h-7 rounded-lg bg-purple-600 text-white flex items-center justify-center">
              <IndianRupee className="w-3.5 h-3.5" />
            </div>
          </div>
          <div className="text-xl font-black text-purple-900">
            ₹{(ledger?.net_platform_profit || 0).toLocaleString('en-IN', { minimumFractionDigits: 2 })}
          </div>
          <div className="text-[10px] text-purple-700 font-medium mt-1">
            Markups + 20% Delivery + ₹3 Fees
          </div>
        </div>

        {/* Card 5: Undeposited COD Cash */}
        <div className="bg-white p-4.5 rounded-2xl border border-slate-200 shadow-xs">
          <div className="flex items-center justify-between mb-1.5">
            <span className="text-[10px] font-extrabold text-amber-700 uppercase tracking-wider">
              Undeposited COD Cash
            </span>
            <div className="w-7 h-7 rounded-lg bg-amber-50 text-amber-700 flex items-center justify-center">
              <Wallet className="w-3.5 h-3.5" />
            </div>
          </div>
          <div className="text-xl font-black text-amber-700">
            ₹{totalCodHeld.toLocaleString('en-IN', { minimumFractionDigits: 2 })}
          </div>
          <div className="text-[10px] text-amber-700 font-semibold mt-1">
            Liability across {codItems.filter((c) => c.cash_held_inr > 0).length} runner(s)
          </div>
        </div>
      </div>

      {/* Clear Revenue Audit Breakdown */}
      <div className="bg-white rounded-2xl border border-slate-200 p-4.5 shadow-xs space-y-3">
        <h4 className="text-[11px] font-black text-slate-800 uppercase tracking-wider flex items-center gap-1.5">
          <Sparkles className="w-3.5 h-3.5 text-purple-600" />
          <span>Platform Revenue & Razorpay Gateway Fee Accounting</span>
        </h4>
        <div className="grid grid-cols-1 md:grid-cols-5 gap-3">
          <div className="p-3 bg-slate-50 rounded-xl border border-slate-100">
            <span className="text-[10px] font-bold text-slate-500 block">1. Item Markup Margins</span>
            <span className="text-base font-black text-slate-900">
              ₹{(ledger?.item_margins_total || 0).toFixed(2)}
            </span>
            <p className="text-[10px] text-slate-500 mt-0.5">
              ₹0 (₹5/₹10 MRP & full MRP), up to ₹2 (below MRP), ₹5 (loose items). Kept separate from deductions.
            </p>
          </div>
          <div className="p-3 bg-slate-50 rounded-xl border border-slate-100">
            <span className="text-[10px] font-bold text-slate-500 block">2. Platform Delivery Share (20%)</span>
            <span className="text-base font-black text-slate-900">
              ₹{(ledger?.platform_delivery_share_total || 0).toFixed(2)}
            </span>
            <p className="text-[10px] text-slate-500 mt-0.5">
              Exact 20% platform cut; Runner 80% share has ₹0 gateway deduction.
            </p>
          </div>
          <div className="p-3 bg-slate-50 rounded-xl border border-slate-100">
            <span className="text-[10px] font-bold text-slate-500 block">3. Checkout Platform Fees</span>
            <span className="text-base font-black text-slate-900">
              ₹{(ledger?.platform_checkout_fee_total ?? ledger?.platform_fee_collected ?? 0).toFixed(2)}
            </span>
            <p className="text-[10px] text-slate-500 mt-0.5">
              Fixed ₹3.00 customer checkout fee per delivered order.
            </p>
          </div>
          <div className="p-3 bg-amber-50/70 rounded-xl border border-amber-200">
            <span className="text-[10px] font-bold text-amber-800 block">4. Vendor Online Deductions (2% + 18% GST)</span>
            <span className="text-base font-black text-amber-900">
              ₹{(ledger?.total_vendor_deductions || 0).toFixed(2)}
            </span>
            <p className="text-[10px] text-amber-800 mt-0.5">
              2%: ₹{(ledger?.vendor_processing_deduction_total || 0).toFixed(2)} + GST: ₹{(ledger?.vendor_processing_gst_total || 0).toFixed(2)} (Online only)
            </p>
          </div>
          <div className="p-3 bg-rose-50/70 rounded-xl border border-rose-200">
            <span className="text-[10px] font-bold text-rose-800 block">5. Actual Razorpay Fees (Total Order)</span>
            <span className="text-base font-black text-rose-900">
              ₹{(ledger?.razorpay_actual_gateway_fee_total || 0).toFixed(2)}
            </span>
            <p className="text-[10px] text-rose-800 mt-0.5">
              Incl. Razorpay GST ₹{(ledger?.razorpay_actual_gateway_tax_total || 0).toFixed(2)} • Platform absorbed gap: ₹{(ledger?.razorpay_fee_uncovered_platform_cost || 0).toFixed(2)} • Maturing (&lt;48h): ₹{((ledger?.total_vendor_maturing || 0) + (ledger?.total_runner_maturing || 0)).toFixed(2)}
            </p>
          </div>
        </div>
      </div>

      {/* Tabs Navigation Bar */}
      <div className="flex items-center space-x-1.5 bg-slate-100 p-1 rounded-2xl w-full sm:w-fit max-w-full overflow-x-auto whitespace-nowrap text-xs font-bold">
        <button
          onClick={() => setActiveTab('vendors')}
          className={`px-4 py-2 rounded-xl transition flex items-center space-x-1.5 ${
            activeTab === 'vendors'
              ? 'bg-white text-slate-900 shadow-xs'
              : 'text-slate-600 hover:text-slate-900'
          }`}
        >
          <Store className="w-3.5 h-3.5 text-emerald-600" />
          <span>Kirana Vendors ({ledger?.vendor_settlements?.length || 0})</span>
        </button>
        <button
          onClick={() => setActiveTab('runners')}
          className={`px-4 py-2 rounded-xl transition flex items-center space-x-1.5 ${
            activeTab === 'runners'
              ? 'bg-white text-slate-900 shadow-xs'
              : 'text-slate-600 hover:text-slate-900'
          }`}
        >
          <Bike className="w-3.5 h-3.5 text-blue-600" />
          <span>Delivery Runners ({ledger?.runner_settlements?.length || 0})</span>
        </button>
        <button
          onClick={() => setActiveTab('cod')}
          className={`px-4 py-2 rounded-xl transition flex items-center space-x-1.5 ${
            activeTab === 'cod'
              ? 'bg-white text-slate-900 shadow-xs'
              : 'text-slate-600 hover:text-slate-900'
          }`}
        >
          <Wallet className="w-3.5 h-3.5 text-amber-600" />
          <span>COD Cash In Hand ({codItems.length})</span>
        </button>
        <button
          onClick={() => setActiveTab('history')}
          className={`px-4 py-2 rounded-xl transition flex items-center space-x-1.5 ${
            activeTab === 'history'
              ? 'bg-white text-slate-900 shadow-xs'
              : 'text-slate-600 hover:text-slate-900'
          }`}
        >
          <History className="w-3.5 h-3.5 text-purple-600" />
          <span>Payout History Ledger</span>
        </button>
      </div>

      {/* TAB 1: Kirana Vendor Settlements */}
      {activeTab === 'vendors' && (
        <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
          <div className="p-5 border-b border-slate-100 flex flex-col md:flex-row md:items-center justify-between gap-3">
            <div>
              <h3 className="text-sm font-extrabold text-slate-900">
                Kirana Merchant Settlements (100% Product Price Pass-Through)
              </h3>
              <p className="text-xs text-slate-500 mt-0.5">
                GaonBazaar charges 0% commission to village shopkeepers. Manual external disbursements tracked here.
              </p>
            </div>
            <button
              onClick={onDownloadVendorCsv}
              className="px-3.5 py-2 bg-slate-900 hover:bg-slate-800 text-white rounded-xl font-bold text-xs shadow-xs flex items-center space-x-1.5 transition"
            >
              <Download className="w-3.5 h-3.5" />
              <span>Export Unpaid Vendors CSV</span>
            </button>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs">
              <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
                <tr>
                  <th className="px-5 py-3">Store Name</th>
                  <th className="px-5 py-3">Bank / UPI Account</th>
                  <th className="px-5 py-3">Delivered Orders</th>
                  <th className="px-5 py-3">Gross Price (₹)</th>
                  <th className="px-5 py-3">Gateway Fee</th>
                  <th className="px-5 py-3">18% GST</th>
                  <th className="px-5 py-3">Net Eligible (₹)</th>
                  <th className="px-5 py-3">Total Paid (₹)</th>
                  <th className="px-5 py-3">Held (₹)</th>
                  <th className="px-5 py-3">Available Payout (₹)</th>
                  <th className="px-5 py-3">Payout Status</th>
                  <th className="px-5 py-3 text-right">Action</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 font-medium text-slate-700">
                {(ledger?.vendor_settlements || []).length === 0 ? (
                  <tr>
                    <td colSpan={12} className="px-5 py-10 text-center text-slate-400">
                      No delivered vendor orders recorded yet.
                    </td>
                  </tr>
                ) : (
                  (ledger?.vendor_settlements || []).map((v) => {
                    const gross = v.gross_sales ?? v.total_eligible_earnings ?? v.total_payout;
                    const ded = v.online_processing_deduction ?? 0;
                    const gst = v.online_processing_gst ?? 0;
                    const eligible = v.total_eligible_earnings ?? v.total_payout;
                    const paid = v.total_paid ?? 0;
                    const unpaid = v.unpaid_balance ?? v.total_payout;
                    const held = v.held_amount ?? v.held_vendor_amount ?? 0;
                    const maturing = v.maturing_amount ?? 0;
                    const available = v.available_for_payout ?? Math.max(0, unpaid - held - maturing);
                    const status = v.payout_status || (unpaid === 0 && paid > 0 ? 'FULLY_PAID' : paid > 0 ? 'PARTIALLY_PAID' : 'UNPAID');

                    return (
                      <tr key={v.store_id} className="hover:bg-slate-50/80 transition">
                        <td className="px-5 py-4">
                          <div className="font-bold text-slate-900">{v.store_name}</div>
                          <div className="text-[10px] font-mono text-slate-400">ID: {v.store_id.slice(0, 8)}</div>
                        </td>
                        <td className="px-5 py-4 font-mono text-[11px] text-slate-600">
                          {v.bank_account && v.bank_account !== 'NOT_CONFIGURED' ? (
                            <div>
                              <span className="font-bold">{v.bank_account}</span>
                              <div className="text-[10px] text-slate-400">IFSC: {v.ifsc || 'N/A'}</div>
                            </div>
                          ) : v.upi_id && v.upi_id !== 'NOT_CONFIGURED' ? (
                            <span className="text-emerald-700 font-bold">{v.upi_id}</span>
                          ) : (
                            <span className="text-slate-400 italic">Not Configured</span>
                          )}
                        </td>
                        <td className="px-5 py-4">
                          <span className="font-bold text-slate-900">{v.order_count}</span>
                          <span className="text-[10px] text-slate-400 block">
                            (COD: {v.cod_orders_count ?? 0} | Online: {v.upi_orders_count ?? 0})
                          </span>
                        </td>
                        <td className="px-5 py-4 font-semibold text-slate-700">
                          ₹{gross.toFixed(2)}
                        </td>
                        <td className="px-5 py-4 font-semibold text-amber-800">
                          {ded > 0 ? `-₹${ded.toFixed(2)}` : '₹0.00'}
                        </td>
                        <td className="px-5 py-4 font-semibold text-amber-800">
                          {gst > 0 ? `-₹${gst.toFixed(2)}` : '₹0.00'}
                        </td>
                        <td className="px-5 py-4 font-bold text-slate-900">
                          ₹{eligible.toFixed(2)}
                        </td>
                        <td className="px-5 py-4 font-bold text-emerald-700">
                          ₹{paid.toFixed(2)}
                        </td>
                        <td className="px-5 py-4 font-bold text-rose-700">
                          {held > 0 ? `₹${held.toFixed(2)}` : '—'}
                          {(v.recovery_pending_amount ?? 0) > 0 && (
                            <div className="text-[10px] font-bold text-rose-600 mt-0.5">
                              Recovery: ₹{Number(v.recovery_pending_amount).toFixed(2)}
                            </div>
                          )}
                        </td>
                        <td className="px-5 py-4 font-black text-base text-amber-700">
                          ₹{available.toFixed(2)}
                          {(held > 0 || maturing > 0 || (v.adjustments_net ?? 0) !== 0) && (
                            <div className="text-[10px] font-medium text-slate-500">
                              Unpaid: ₹{unpaid.toFixed(0)}
                              {maturing > 0 ? ` • <48h: ₹${maturing.toFixed(0)}` : ''}
                              {(v.adjustments_net ?? 0) !== 0
                                ? ` • Adj: ${(v.adjustments_net ?? 0) >= 0 ? '+' : ''}₹${Number(v.adjustments_net).toFixed(0)}`
                                : ''}
                            </div>
                          )}
                        </td>
                        <td className="px-5 py-4">
                          {status === 'RECOVERY_PENDING' || (v.recovery_pending_amount ?? 0) > 0 ? (
                            <span className="inline-flex items-center gap-1 text-[10px] font-bold text-rose-900 bg-rose-100 px-2.5 py-1 rounded-full border border-rose-300">
                              <AlertTriangle className="w-3 h-3 text-rose-700" />
                              RECOVERY DUE
                            </span>
                          ) : status === 'FULLY_PAID' ? (
                            <span className="inline-flex items-center gap-1 text-[10px] font-bold text-emerald-800 bg-emerald-50 px-2.5 py-1 rounded-full border border-emerald-200">
                              <CheckCircle2 className="w-3 h-3 text-emerald-600" />
                              FULLY PAID
                            </span>
                          ) : status === 'PARTIALLY_PAID' ? (
                            <span className="inline-flex items-center gap-1 text-[10px] font-bold text-amber-800 bg-amber-50 px-2.5 py-1 rounded-full border border-amber-200">
                              <Clock className="w-3 h-3 text-amber-600" />
                              PARTIAL
                            </span>
                          ) : (
                            <span className="inline-flex items-center gap-1 text-[10px] font-bold text-rose-800 bg-rose-50 px-2.5 py-1 rounded-full border border-rose-200">
                              <BadgeAlert className="w-3 h-3 text-rose-600" />
                              UNPAID
                            </span>
                          )}
                        </td>
                        <td className="px-5 py-4 text-right">
                          <div className="inline-flex flex-col items-end gap-1.5">
                            <button
                              onClick={() => handleOpenPayoutModal('vendor', v.store_id, v.store_name, available)}
                              disabled={available <= 0}
                              className="px-3.5 py-1.5 bg-emerald-600 hover:bg-emerald-700 text-white rounded-lg font-bold text-xs shadow-xs transition disabled:opacity-40 disabled:hover:bg-emerald-600"
                            >
                              {available <= 0 ? (held > 0 ? 'On Hold' : 'All Settled') : 'Record Payout'}
                            </button>
                            <button
                              type="button"
                              onClick={() =>
                                openAdjustmentModal(
                                  'vendor',
                                  v.store_id,
                                  v.store_name,
                                  held > 0 ? 'HOLD_RELEASE' : 'RESPONSIBILITY_CREDIT',
                                  held > 0 ? held : 0
                                )
                              }
                              className="px-2.5 py-1 bg-slate-100 hover:bg-slate-200 text-slate-700 rounded-md font-bold text-[10px] transition"
                            >
                              {held > 0 ? 'Adjust / Release Hold' : 'Ledger Adjust'}
                            </button>
                          </div>
                        </td>
                      </tr>
                    );
                  })
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* TAB 2: Runner Delivery Settlements */}
      {activeTab === 'runners' && (
        <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
          <div className="p-5 border-b border-slate-100 flex flex-col md:flex-row md:items-center justify-between gap-3">
            <div>
              <h3 className="text-sm font-extrabold text-slate-900">
                Runner Delivery Earnings (80% Distance-Based Delivery Share)
              </h3>
              <p className="text-xs text-slate-500 mt-0.5">
                Runners receive exact 80% delivery fee share for verified OTP handovers.
              </p>
            </div>
            <button
              onClick={onDownloadRunnerCsv}
              className="px-3.5 py-2 bg-slate-900 hover:bg-slate-800 text-white rounded-xl font-bold text-xs shadow-xs flex items-center space-x-1.5 transition"
            >
              <Download className="w-3.5 h-3.5" />
              <span>Export Unpaid Runners CSV</span>
            </button>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs">
              <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
                <tr>
                  <th className="px-5 py-3">Runner Partner</th>
                  <th className="px-5 py-3">Bank / UPI Account</th>
                  <th className="px-5 py-3">Completed Deliveries</th>
                  <th className="px-5 py-3">Total Eligible (₹)</th>
                  <th className="px-5 py-3">Total Paid (₹)</th>
                  <th className="px-5 py-3">Held / Incidents</th>
                  <th className="px-5 py-3">Maturing (&lt;48h)</th>
                  <th className="px-5 py-3">Available Payout (₹)</th>
                  <th className="px-5 py-3">Payout Status</th>
                  <th className="px-5 py-3 text-right">Action</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 font-medium text-slate-700">
                {(ledger?.runner_settlements || []).length === 0 ? (
                  <tr>
                    <td colSpan={10} className="px-5 py-10 text-center text-slate-400">
                      No delivered runner orders recorded yet.
                    </td>
                  </tr>
                ) : (
                  (ledger?.runner_settlements || []).map((r) => {
                    const rName = r.runner_name || `Runner #${r.runner_id.slice(0, 8)}`;
                    const eligible = r.total_eligible_earnings ?? r.delivery_fees ?? r.total_payout;
                    const paid = r.total_paid ?? 0;
                    const unpaid = r.unpaid_balance ?? r.total_payout;
                    const held = r.held_amount ?? 0;
                    const maturing = r.maturing_amount ?? 0;
                    const available = r.available_for_payout ?? Math.max(0, unpaid - held - maturing);
                    const comp = r.compensation_earnings ?? 0;
                    const baseFees = r.base_delivery_earnings ?? r.delivery_fees ?? eligible;
                    const incidents = r.verified_responsibility_incidents ?? 0;
                    const status = r.payout_status || (unpaid === 0 && paid > 0 ? 'FULLY_PAID' : paid > 0 ? 'PARTIALLY_PAID' : 'UNPAID');

                    return (
                      <tr key={r.runner_id} className="hover:bg-slate-50/80 transition">
                        <td className="px-5 py-4">
                          <div className="font-bold text-slate-900">{rName}</div>
                          <div className="text-[10px] font-mono text-slate-400">ID: {r.runner_id.slice(0, 8)}</div>
                        </td>
                        <td className="px-5 py-4 font-mono text-[11px] text-slate-600">
                          {r.bank_account && r.bank_account !== 'NOT_CONFIGURED' ? (
                            <div>
                              <span className="font-bold">{r.bank_account}</span>
                              <div className="text-[10px] text-slate-400">IFSC: {r.ifsc || 'N/A'}</div>
                            </div>
                          ) : r.upi_id && r.upi_id !== 'NOT_CONFIGURED' ? (
                            <span className="text-blue-700 font-bold">{r.upi_id}</span>
                          ) : (
                            <span className="text-slate-400 italic">Not Configured</span>
                          )}
                        </td>
                        <td className="px-5 py-4">
                          <span className="font-bold text-slate-900">{r.order_count}</span>
                          <span className="text-[10px] text-slate-400 block">
                            (COD: {r.cod_deliveries_count ?? 0} | UPI: {r.upi_deliveries_count ?? 0})
                          </span>
                        </td>
                        <td className="px-5 py-4 font-bold text-slate-900">
                          ₹{eligible.toFixed(2)}
                          <div className="text-[10px] font-medium text-slate-500 mt-0.5">
                            Base: ₹{baseFees.toFixed(0)}
                            {comp > 0 && (
                              <span className="ml-1 text-emerald-700 font-bold">+Comp ₹{comp.toFixed(0)}</span>
                            )}
                          </div>
                        </td>
                        <td className="px-5 py-4 font-bold text-blue-700">
                          ₹{paid.toFixed(2)}
                        </td>
                        <td className="px-5 py-4 font-bold text-rose-700">
                          {held > 0 ? `₹${held.toFixed(2)}` : '—'}
                          {incidents > 0 && (
                            <div className="mt-0.5 inline-flex items-center gap-1 px-1.5 py-0.5 rounded bg-rose-50 border border-rose-200 text-[10px] font-bold text-rose-700">
                              {incidents} Fault{incidents > 1 ? 's' : ''}
                            </div>
                          )}
                        </td>
                        <td className="px-5 py-4 font-bold text-amber-700">
                          {maturing > 0 ? `₹${maturing.toFixed(2)}` : '—'}
                        </td>
                        <td className="px-5 py-4 font-black text-base text-amber-700">
                          ₹{available.toFixed(2)}
                          {(held > 0 || maturing > 0) && (
                            <div className="text-[10px] font-medium text-slate-500">Unpaid: ₹{unpaid.toFixed(0)}</div>
                          )}
                        </td>
                        <td className="px-5 py-4">
                          {status === 'FULLY_PAID' ? (
                            <span className="inline-flex items-center gap-1 text-[10px] font-bold text-emerald-800 bg-emerald-50 px-2.5 py-1 rounded-full border border-emerald-200">
                              <CheckCircle2 className="w-3 h-3 text-emerald-600" />
                              FULLY PAID
                            </span>
                          ) : status === 'PARTIALLY_PAID' ? (
                            <span className="inline-flex items-center gap-1 text-[10px] font-bold text-amber-800 bg-amber-50 px-2.5 py-1 rounded-full border border-amber-200">
                              <Clock className="w-3 h-3 text-amber-600" />
                              PARTIAL
                            </span>
                          ) : (
                            <span className="inline-flex items-center gap-1 text-[10px] font-bold text-rose-800 bg-rose-50 px-2.5 py-1 rounded-full border border-rose-200">
                              <BadgeAlert className="w-3 h-3 text-rose-600" />
                              UNPAID
                            </span>
                          )}
                        </td>
                        <td className="px-5 py-4 text-right">
                          <div className="inline-flex flex-col items-end gap-1.5">
                            <button
                              onClick={() => handleOpenPayoutModal('runner', r.runner_id, rName, available)}
                              disabled={available <= 0}
                              className="px-3.5 py-1.5 bg-blue-600 hover:bg-blue-700 text-white rounded-lg font-bold text-xs shadow-xs transition disabled:opacity-40 disabled:hover:bg-blue-600"
                            >
                              {available <= 0 ? (unpaid > 0 ? '48h Hold' : 'All Settled') : 'Record Payout'}
                            </button>
                            <button
                              type="button"
                              onClick={() =>
                                openAdjustmentModal(
                                  'runner',
                                  r.runner_id,
                                  rName,
                                  'POST_DISPATCH_CANCEL_COMP',
                                  20
                                )
                              }
                              className="px-2.5 py-1 bg-slate-100 hover:bg-slate-200 text-slate-700 rounded-md font-bold text-[10px] transition"
                            >
                              Compensate / Fault
                            </button>
                          </div>
                        </td>
                      </tr>
                    );
                  })
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* TAB 3: COD Cash Reconciliation */}
      {activeTab === 'cod' && (
        <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
          <div className="px-6 py-4 border-b border-slate-100 flex items-center justify-between">
            <div>
              <h3 className="text-sm font-extrabold text-slate-900">
                Runner COD Cash In Hand (Base Return Reconciliation)
              </h3>
              <p className="text-xs text-slate-500 mt-0.5">
                Track exact cash collected from customers, cash deposited at hub, and remaining liability.
              </p>
            </div>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs">
              <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
                <tr>
                  <th className="px-6 py-3">Runner Partner</th>
                  <th className="px-6 py-3">Phone</th>
                  <th className="px-6 py-3">Delivered COD Orders</th>
                  <th className="px-6 py-3">Cash Collected</th>
                  <th className="px-6 py-3">Cash Remitted to Hub</th>
                  <th className="px-6 py-3">Remaining Liability</th>
                  <th className="px-6 py-3">Status</th>
                  <th className="px-6 py-3 text-right">Action</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 font-medium text-slate-700">
                {codItems.length === 0 ? (
                  <tr>
                    <td colSpan={8} className="px-6 py-12 text-center text-slate-400">
                      <CheckCircle className="w-8 h-8 text-emerald-500 mx-auto mb-2 opacity-60" />
                      All runner COD cash has been received & deposited to local hub ledger.
                    </td>
                  </tr>
                ) : (
                  codItems.map((item: any) => (
                    <tr key={item.runner_id} className="hover:bg-slate-50/80 transition">
                      <td className="px-6 py-4">
                        <div className="font-bold text-slate-900">{item.runner_name}</div>
                        <div className="text-[10px] font-mono text-slate-400">
                          ID: {item.runner_id.slice(0, 8)}
                        </div>
                      </td>
                      <td className="px-6 py-4 text-slate-800 font-semibold">{item.phone}</td>
                      <td className="px-6 py-4">
                        <span className="font-bold text-slate-900">
                          {item.delivered_cod_orders_count ?? item.undeposited_orders_count}
                        </span>{' '}
                        <span className="text-[11px] text-slate-400">orders</span>
                      </td>
                      <td className="px-6 py-4 font-bold text-slate-900">
                        ₹{(item.total_cash_collected ?? item.cash_held_inr).toFixed(2)}
                      </td>
                      <td className="px-6 py-4 font-bold text-emerald-700">
                        ₹{(item.cash_remitted_inr ?? 0).toFixed(2)}
                      </td>
                      <td className="px-6 py-4">
                        <span className="text-sm font-black text-amber-700">
                          ₹{item.cash_held_inr.toFixed(2)}
                        </span>
                      </td>
                      <td className="px-6 py-4">
                        {item.cash_held_inr > 0 ? (
                          <span className="px-2.5 py-1 rounded-full text-[10px] font-bold bg-amber-100 text-amber-800">
                            HOLDING CASH
                          </span>
                        ) : (
                          <span className="px-2.5 py-1 rounded-full text-[10px] font-bold bg-emerald-100 text-emerald-800">
                            CLEAR
                          </span>
                        )}
                      </td>
                      <td className="px-6 py-4 text-right">
                        <button
                          onClick={() => handleOpenDepositModal(item)}
                          disabled={item.cash_held_inr <= 0}
                          className="px-3.5 py-1.5 bg-emerald-600 hover:bg-emerald-700 text-white rounded-lg font-bold text-xs shadow-xs transition disabled:opacity-40"
                        >
                          Record Deposit
                        </button>
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* TAB 4: Authoritative Payout History Ledger */}
      {activeTab === 'history' && (
        <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
          <div className="px-6 py-4 border-b border-slate-100 flex items-center justify-between">
            <div>
              <h3 className="text-sm font-extrabold text-slate-900 flex items-center gap-2">
                <History className="w-4 h-4 text-purple-600" />
                <span>Authoritative Manual Disbursement Ledger</span>
              </h3>
              <p className="text-xs text-slate-500 mt-0.5">
                Every external manual payment executed and recorded in the database.
              </p>
            </div>
            <button
              onClick={fetchHistory}
              disabled={isLoadingHistory}
              className="px-3 py-1.5 bg-slate-100 hover:bg-slate-200 text-slate-700 font-bold rounded-lg text-xs transition"
            >
              {isLoadingHistory ? 'Refreshing...' : 'Refresh History'}
            </button>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs">
              <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
                <tr>
                  <th className="px-6 py-3">Payment Date</th>
                  <th className="px-6 py-3">Beneficiary</th>
                  <th className="px-6 py-3">Role</th>
                  <th className="px-6 py-3">Amount Paid</th>
                  <th className="px-6 py-3">Method</th>
                  <th className="px-6 py-3">UTR / Bank Reference</th>
                  <th className="px-6 py-3">Authorized By</th>
                  <th className="px-6 py-3">Notes</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 font-medium text-slate-700">
                {isLoadingHistory ? (
                  <tr>
                    <td colSpan={8} className="px-6 py-10 text-center text-slate-400">
                      Loading authoritative payout ledger...
                    </td>
                  </tr>
                ) : payoutHistory.length === 0 ? (
                  <tr>
                    <td colSpan={8} className="px-6 py-10 text-center text-slate-400">
                      No manual payouts recorded in ledger yet.
                    </td>
                  </tr>
                ) : (
                  payoutHistory.map((item) => (
                    <tr key={item.id} className="hover:bg-slate-50/80 transition">
                      <td className="px-6 py-4 font-mono text-[11px] text-slate-600">
                        {item.payment_date ? item.payment_date.slice(0, 10) : 'N/A'}
                      </td>
                      <td className="px-6 py-4 font-bold text-slate-900">
                        {item.recipient_name}
                      </td>
                      <td className="px-6 py-4">
                        <span
                          className={`px-2 py-0.5 rounded text-[10px] font-bold uppercase ${
                            item.partner_type === 'vendor'
                              ? 'bg-emerald-50 text-emerald-800 border border-emerald-200'
                              : 'bg-blue-50 text-blue-800 border border-blue-200'
                          }`}
                        >
                          {item.partner_type}
                        </span>
                      </td>
                      <td className="px-6 py-4 font-black text-slate-900">
                        ₹{item.amount.toFixed(2)}
                      </td>
                      <td className="px-6 py-4">
                        <span className="px-2 py-0.5 rounded text-[10px] font-bold uppercase bg-slate-100 text-slate-700">
                          {item.payment_method}
                        </span>
                      </td>
                      <td className="px-6 py-4 font-mono text-xs font-bold text-slate-800">
                        {item.transaction_reference}
                      </td>
                      <td className="px-6 py-4 text-slate-600 text-[11px]">
                        {item.admin_name || 'Super Admin'}
                      </td>
                      <td className="px-6 py-4 text-slate-500 text-[11px] max-w-xs truncate">
                        {item.notes || '—'}
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* RECORD MANUAL PAYOUT MODAL */}
      {showPayoutModal && (
        <div className="fixed inset-0 bg-slate-950/75 z-50 flex items-center justify-center p-4 backdrop-blur-xs animate-in fade-in">
          <div className="bg-white rounded-3xl max-w-md w-full p-6 space-y-4 shadow-2xl border border-slate-200">
            <div className="flex items-center justify-between pb-3 border-b border-slate-100">
              <div className="flex items-center space-x-2 text-emerald-700">
                <PlusCircle className="w-5 h-5 text-emerald-600" />
                <h4 className="text-base font-extrabold text-slate-900">
                  Record External Manual Payout
                </h4>
              </div>
              <button
                onClick={() => setShowPayoutModal(false)}
                className="text-slate-400 hover:text-slate-600 p-1 rounded-lg"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            <p className="text-xs text-slate-500 leading-relaxed">
              Record an external payout completed via your bank, UPI app, or cash.
              This writes an authoritative audit entry to the persistent ledger without auto-debiting bank funds.
            </p>

            {payoutSuccess && (
              <div className="p-3 bg-emerald-50 border border-emerald-200 rounded-xl text-xs text-emerald-800 font-bold flex items-center gap-2">
                <CheckCircle2 className="w-4 h-4 text-emerald-600 shrink-0" />
                <span>{payoutSuccess}</span>
              </div>
            )}

            {payoutError && (
              <div className="p-3 bg-rose-50 border border-rose-200 rounded-xl text-xs text-rose-800 font-semibold flex items-center gap-2">
                <AlertTriangle className="w-4 h-4 text-rose-600 shrink-0" />
                <span>{payoutError}</span>
              </div>
            )}

            <div className="space-y-3.5 text-xs">
              {/* Partner Type Toggle */}
              <div>
                <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                  Partner Type
                </label>
                <div className="grid grid-cols-2 gap-2">
                  <button
                    type="button"
                    onClick={() => handlePartnerTypeToggle('vendor')}
                    className={`py-2 px-3 rounded-xl font-bold text-xs flex items-center justify-center gap-1.5 transition ${
                      payoutPartnerType === 'vendor'
                        ? 'bg-emerald-600 text-white shadow-xs'
                        : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
                    }`}
                  >
                    <Store className="w-3.5 h-3.5" />
                    <span>Kirana Vendor</span>
                  </button>
                  <button
                    type="button"
                    onClick={() => handlePartnerTypeToggle('runner')}
                    className={`py-2 px-3 rounded-xl font-bold text-xs flex items-center justify-center gap-1.5 transition ${
                      payoutPartnerType === 'runner'
                        ? 'bg-blue-600 text-white shadow-xs'
                        : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
                    }`}
                  >
                    <Bike className="w-3.5 h-3.5" />
                    <span>Delivery Runner</span>
                  </button>
                </div>
              </div>

              {/* Recipient Dropdown */}
              <div>
                <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                  Recipient Beneficiary *
                </label>
                <select
                  value={payoutPartnerId}
                  onChange={(e) => handlePartnerSelectChange(e.target.value)}
                  className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl outline-none font-medium text-xs text-slate-900"
                >
                  {payoutPartnerType === 'vendor'
                    ? (ledger?.vendor_settlements || []).map((v) => {
                        const avail = v.available_for_payout ?? Math.max(0, (v.unpaid_balance ?? v.total_payout) - (v.held_amount ?? 0) - (v.maturing_amount ?? 0));
                        const mat = v.maturing_amount ?? 0;
                        return (
                          <option key={v.store_id} value={v.store_id}>
                            {v.store_name} — Matured Available: ₹{avail.toFixed(2)}{mat > 0 ? ` (<48h: ₹${mat.toFixed(2)})` : ''}
                          </option>
                        );
                      })
                    : (ledger?.runner_settlements || []).map((r) => {
                        const avail = r.available_for_payout ?? Math.max(0, (r.unpaid_balance ?? r.total_payout) - (r.held_amount ?? 0) - (r.maturing_amount ?? 0));
                        const mat = r.maturing_amount ?? 0;
                        return (
                          <option key={r.runner_id} value={r.runner_id}>
                            {r.runner_name || r.runner_id} — Matured Available: ₹{avail.toFixed(2)}{mat > 0 ? ` (<48h: ₹${mat.toFixed(2)})` : ''}
                          </option>
                        );
                      })}
                </select>
              </div>

              {/* Outstanding Matured Payout Balance Banner */}
              <div className="bg-amber-50 border border-amber-200 p-2.5 rounded-xl flex items-center justify-between text-xs">
                <span className="text-amber-800 font-semibold">Available Matured Balance (T+2 / 48h):</span>
                <span className="text-base font-black text-amber-900">₹{payoutMaxAmount.toFixed(2)}</span>
              </div>

              {/* Amount Input with Quick-Fill buttons */}
              <div>
                <div className="flex items-center justify-between mb-1">
                  <label className="text-[10px] font-bold uppercase text-slate-500">
                    Payout Amount (₹) *
                  </label>
                  <div className="flex gap-1">
                    <button
                      type="button"
                      onClick={() => setPayoutAmount((payoutMaxAmount * 0.5).toFixed(2))}
                      className="text-[10px] bg-slate-100 hover:bg-slate-200 text-slate-700 font-bold px-1.5 py-0.5 rounded"
                    >
                      50%
                    </button>
                    <button
                      type="button"
                      onClick={() => setPayoutAmount(payoutMaxAmount.toFixed(2))}
                      className="text-[10px] bg-emerald-100 hover:bg-emerald-200 text-emerald-800 font-bold px-1.5 py-0.5 rounded"
                    >
                      Full Balance
                    </button>
                  </div>
                </div>
                <input
                  type="number"
                  step="0.01"
                  max={payoutMaxAmount}
                  value={payoutAmount}
                  onChange={(e) => setPayoutAmount(e.target.value)}
                  placeholder="0.00"
                  className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl outline-none font-black text-emerald-700 text-base"
                />
              </div>

              {/* Payment Method Selector */}
              <div>
                <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                  Disbursement Method *
                </label>
                <div className="grid grid-cols-3 gap-2">
                  {(['UPI', 'BANK_TRANSFER', 'CASH'] as const).map((m) => (
                    <button
                      key={m}
                      type="button"
                      onClick={() => setPayoutMethod(m)}
                      className={`py-1.5 px-2 rounded-xl text-xs font-bold transition text-center ${
                        payoutMethod === m
                          ? 'bg-slate-900 text-white shadow-xs'
                          : 'bg-slate-100 text-slate-600 hover:bg-slate-200'
                      }`}
                    >
                      {m === 'BANK_TRANSFER' ? 'NEFT / IMPS' : m}
                    </button>
                  ))}
                </div>
              </div>

              {/* Transaction Reference / UTR */}
              <div>
                <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                  Transaction Reference / UTR / Cash Receipt # *
                </label>
                <input
                  type="text"
                  placeholder="e.g. UTR123456789012 or CHQ-0012"
                  value={payoutReference}
                  onChange={(e) => setPayoutReference(e.target.value)}
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none font-mono text-xs uppercase"
                />
              </div>

              {/* Payment Date & Notes */}
              <div className="grid grid-cols-2 gap-2">
                <div>
                  <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                    Disbursement Date
                  </label>
                  <input
                    type="date"
                    value={payoutDate}
                    onChange={(e) => setPayoutDate(e.target.value)}
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none text-xs font-mono"
                  />
                </div>
                <div>
                  <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                    Notes (Optional)
                  </label>
                  <input
                    type="text"
                    placeholder="Weekly batch, etc."
                    value={payoutNotes}
                    onChange={(e) => setPayoutNotes(e.target.value)}
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none text-xs"
                  />
                </div>
              </div>
            </div>

            <div className="pt-2 flex items-center justify-end space-x-2 border-t border-slate-100">
              <button
                type="button"
                onClick={() => setShowPayoutModal(false)}
                className="px-4 py-2 text-xs font-semibold text-slate-600 hover:text-slate-900"
              >
                Cancel
              </button>
              <button
                type="button"
                onClick={handleConfirmManualPayout}
                disabled={isSubmittingPayout || payoutMaxAmount <= 0}
                className="px-5 py-2.5 bg-emerald-600 hover:bg-emerald-700 text-white font-extrabold text-xs rounded-xl shadow-md transition disabled:opacity-50"
              >
                {isSubmittingPayout ? 'Recording...' : 'Record Payment in Ledger'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* COD Deposit Confirmation Modal */}
      {selectedCodRunner && (
        <div className="fixed inset-0 bg-slate-950/75 z-50 flex items-center justify-center p-4 backdrop-blur-xs animate-in fade-in">
          <div className="bg-white rounded-3xl max-w-md w-full p-6 space-y-4 shadow-2xl border border-slate-200">
            <div className="flex items-center justify-between pb-3 border-b border-slate-100">
              <div className="flex items-center space-x-2">
                <Receipt className="w-5 h-5 text-emerald-600" />
                <h4 className="text-sm font-extrabold text-slate-900">
                  {lang === 'hi' ? 'हब नकद जमा समाधान' : 'Record Hub COD Cash Deposit'}
                </h4>
              </div>
              <button
                onClick={() => setSelectedCodRunner(null)}
                className="text-slate-400 hover:text-slate-600"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            <div className="space-y-3 text-xs">
              <div className="bg-slate-50 p-3 rounded-xl border border-slate-200">
                <div className="text-slate-500 text-[10px] uppercase font-bold">
                  {lang === 'hi' ? 'रनर विवरण' : 'Runner Information'}
                </div>
                <div className="font-bold text-slate-900 text-sm mt-0.5">
                  {selectedCodRunner.runner_name}
                </div>
                <div className="text-slate-500 text-[11px]">{selectedCodRunner.phone}</div>
              </div>

              <div>
                <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                  {lang === 'hi' ? 'प्राप्त नकद राशि (रुपये)' : 'Exact Cash Received (INR)'}
                </label>
                <input
                  type="number"
                  value={depositAmountInput}
                  onChange={(e) => setDepositAmountInput(parseFloat(e.target.value) || 0)}
                  className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl outline-none font-black text-emerald-700 text-base"
                />
              </div>

              <div>
                <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                  {lang === 'hi' ? 'हब रसीद संख्या / संदर्भ' : 'Hub Deposit Receipt / Reference'}
                </label>
                <input
                  type="text"
                  value={receiptRefInput}
                  onChange={(e) => setReceiptRefInput(e.target.value)}
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none font-mono text-xs uppercase"
                />
              </div>

              <div>
                <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                  {lang === 'hi' ? 'समाधान नोट' : 'Reconciliation Notes'}
                </label>
                <input
                  type="text"
                  value={depositNotes}
                  onChange={(e) => setDepositNotes(e.target.value)}
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none text-xs"
                />
              </div>
            </div>

            <div className="pt-2 flex items-center justify-end space-x-2">
              <button
                onClick={() => setSelectedCodRunner(null)}
                className="px-4 py-2 text-xs font-semibold text-slate-600 hover:text-slate-900"
              >
                {t.cancel}
              </button>
              <button
                onClick={handleConfirmDeposit}
                disabled={isDepositSubmitting}
                className="px-5 py-2 bg-emerald-600 hover:bg-emerald-700 text-white font-extrabold text-xs rounded-xl shadow-sm transition"
              >
                {t.receivedAndDeposited}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Partner Adjustment / Hold Release / Runner Compensation Modal */}
      {adjModalOpen && (
        <div className="fixed inset-0 bg-slate-950/75 z-50 flex items-center justify-center p-4 backdrop-blur-xs animate-in fade-in">
          <div className="bg-white rounded-3xl max-w-md w-full p-6 space-y-4 shadow-2xl border border-slate-200">
            <div className="flex items-center justify-between pb-3 border-b border-slate-100">
              <div>
                <h4 className="text-sm font-extrabold text-slate-900">
                  {adjPartnerType === 'vendor' ? 'Vendor Ledger Adjustment' : 'Runner Compensation / Responsibility'}
                </h4>
                <p className="text-[11px] text-slate-500 mt-0.5">{adjPartnerName}</p>
              </div>
              <button onClick={() => setAdjModalOpen(false)} className="text-slate-400 hover:text-slate-600">
                <X className="w-4 h-4" />
              </button>
            </div>

            {adjError && (
              <div className="p-2.5 rounded-xl bg-rose-50 border border-rose-200 text-xs font-semibold text-rose-800">
                {adjError}
              </div>
            )}

            <div className="space-y-3 text-xs">
              <div>
                <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                  Adjustment Type
                </label>
                <select
                  value={adjType}
                  onChange={(e) => setAdjType(e.target.value)}
                  className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl font-bold text-xs outline-none"
                >
                  {adjPartnerType === 'vendor' ? (
                    <>
                      <option value="HOLD_RELEASE">Release Disputed Hold (HOLD_RELEASE)</option>
                      <option value="RESPONSIBILITY_CREDIT">Responsibility Protection Credit (+)</option>
                      <option value="MANUAL_CREDIT">Manual Credit (+)</option>
                      <option value="REFUND_CLAWBACK_RECOVERY">Refund Clawback Recovery Offset (-)</option>
                      <option value="MANUAL_DEDUCTION">Manual Recovery / Deduction (-)</option>
                    </>
                  ) : (
                    <>
                      <option value="POST_DISPATCH_CANCEL_COMP">Post-Dispatch Cancel Compensation (+)</option>
                      <option value="REVERSE_PICKUP_FEE">Reverse Pickup Fee (+)</option>
                      <option value="EXCHANGE_DELIVERY_FEE">Exchange Delivery Fee (+)</option>
                      <option value="MANUAL_CREDIT">Manual Bonus / Credit (+)</option>
                      <option value="VERIFIED_DAMAGE_RESPONSIBILITY">Verified Damage Responsibility (Incident Log / Debit)</option>
                      <option value="MANUAL_DEDUCTION">Manual Deduction (-)</option>
                    </>
                  )}
                </select>
              </div>

              <div className="grid grid-cols-2 gap-2.5">
                <div>
                  <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                    Amount (₹)
                  </label>
                  <input
                    type="number"
                    step="0.01"
                    min="0"
                    value={adjAmount}
                    onChange={(e) => setAdjAmount(e.target.value)}
                    className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl font-black text-slate-900 text-sm outline-none"
                  />
                </div>
                <div>
                  <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                    Responsibility Attribution
                  </label>
                  <select
                    value={adjResponsibility}
                    onChange={(e) => setAdjResponsibility(e.target.value)}
                    className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl font-bold text-xs outline-none"
                  >
                    <option value="PLATFORM">Platform</option>
                    <option value="VENDOR">Vendor</option>
                    <option value="RUNNER">Runner</option>
                    <option value="CUSTOMER">Customer</option>
                    <option value="NEUTRAL">Neutral</option>
                  </select>
                </div>
              </div>

              <div>
                <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                  Audit Reason *
                </label>
                <input
                  type="text"
                  value={adjReason}
                  onChange={(e) => setAdjReason(e.target.value)}
                  placeholder="e.g. Verified perishable defect / Post-dispatch cancel trip fee"
                  className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl outline-none text-xs"
                />
              </div>

              <div>
                <label className="text-[10px] font-bold uppercase text-slate-500 block mb-1">
                  Internal Notes (Optional)
                </label>
                <input
                  type="text"
                  value={adjNotes}
                  onChange={(e) => setAdjNotes(e.target.value)}
                  placeholder="Order / ticket reference"
                  className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl outline-none text-xs"
                />
              </div>
            </div>

            <div className="pt-2 flex items-center justify-end space-x-2 border-t border-slate-100">
              <button
                type="button"
                onClick={() => setAdjModalOpen(false)}
                className="px-4 py-2 text-xs font-semibold text-slate-600 hover:text-slate-900"
              >
                Cancel
              </button>
              <button
                type="button"
                onClick={handleSubmitAdjustment}
                disabled={adjSubmitting}
                className="px-5 py-2 bg-slate-900 hover:bg-slate-800 text-white font-extrabold text-xs rounded-xl shadow-sm transition disabled:opacity-50"
              >
                {adjSubmitting ? 'Saving...' : 'Apply Adjustment'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
