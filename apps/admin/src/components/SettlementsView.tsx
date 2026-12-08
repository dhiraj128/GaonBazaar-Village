import React, { useState } from 'react';
import { CircleDollarSign, Store, Bike, CheckCircle, Download, Send, AlertTriangle, ShieldCheck, RotateCcw, X } from 'lucide-react';
import type { SettlementLedger } from '../types';
import { getAdminToken, getApiRoot } from '../api';

interface SettlementsViewProps {
  ledger: SettlementLedger | null;
}

export const SettlementsView: React.FC<SettlementsViewProps> = ({ ledger }) => {
  const [isProcessingBatch, setIsProcessingBatch] = useState(false);
  const [batchResult, setBatchResult] = useState<{
    batch_id: string;
    settled_vendors: number;
    settled_runners: number;
    total_settled_amount: number;
    message: string;
  } | null>(null);
  const [batchError, setBatchError] = useState<string | null>(null);

  // Refund Modal State
  const [showRefundModal, setShowRefundModal] = useState(false);
  const [refundOrderId, setRefundOrderId] = useState('');
  const [refundAmount, setRefundAmount] = useState('');
  const [refundReason, setRefundReason] = useState('Customer settlement refund');
  const [isRefunding, setIsRefunding] = useState(false);
  const [refundSuccessMsg, setRefundSuccessMsg] = useState<string | null>(null);
  const [refundErrorMsg, setRefundErrorMsg] = useState<string | null>(null);

  if (!ledger) {
    return <div className="p-8 text-center text-slate-500">Loading settlements ledger...</div>;
  }

  const totalVendorPayouts = ledger.vendor_settlements.reduce((sum, v) => sum + v.total_payout, 0);
  const totalRunnerPayouts = ledger.runner_settlements.reduce((sum, r) => sum + r.total_payout, 0);

  const handleTriggerWeeklyBatch = async () => {
    setIsProcessingBatch(true);
    setBatchError(null);
    setBatchResult(null);

    const token = getAdminToken();
    try {
      const res = await fetch(`${getApiRoot()}/admin/settlements/process-weekly-batch`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': token ? `Bearer ${token}` : ''
        }
      });
      const data = await res.json();
      if (res.ok && data.success) {
        setBatchResult(data);
      } else {
        setBatchError(data.detail || data.message || 'Batch payout trigger failed');
      }
    } catch {
      setBatchError('Network error while processing batch settlement');
    } finally {
      setIsProcessingBatch(false);
    }
  };

  const handleIssueRefund = async () => {
    if (!refundOrderId.trim()) {
      setRefundErrorMsg('Please enter an Order ID');
      return;
    }
    setIsRefunding(true);
    setRefundErrorMsg(null);
    setRefundSuccessMsg(null);
    const token = getAdminToken();
    try {
      const res = await fetch(`${getApiRoot()}/payments/refund`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': token ? `Bearer ${token}` : ''
        },
        body: JSON.stringify({
          order_id: refundOrderId.trim(),
          amount: refundAmount ? parseFloat(refundAmount) : null,
          refund_amount: refundAmount ? parseFloat(refundAmount) : null,
          reason: refundReason.trim()
        })
      });
      const data = await res.json();
      if (res.ok && data.id) {
        setRefundSuccessMsg(`Refund of ₹${data.amount.toFixed(2)} processed successfully! Reference: ${data.gateway_refund_id || data.id}. Order is excluded from settlements.`);
        setRefundOrderId('');
        setRefundAmount('');
      } else {
        setRefundErrorMsg(data.detail || data.message || 'Refund processing failed');
      }
    } catch {
      setRefundErrorMsg('Network error while processing refund');
    } finally {
      setIsRefunding(false);
    }
  };

  const downloadAuthenticatedCsv = async (path: string, filename: string) => {
    const token = getAdminToken();
    try {
      const res = await fetch(`${getApiRoot()}${path}`, {
        headers: token ? { 'Authorization': `Bearer ${token}` } : {},
      });
      if (!res.ok) {
        setBatchError('Failed to download CSV export');
        return;
      }
      const blob = await res.blob();
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = filename;
      document.body.appendChild(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
    } catch {
      setBatchError('Network error while downloading CSV');
    }
  };

  const downloadVendorCsv = () => {
    void downloadAuthenticatedCsv('/admin/settlements/payouts/vendor-csv', 'vendor-payouts.csv');
  };

  const downloadRunnerCsv = () => {
    void downloadAuthenticatedCsv('/admin/settlements/payouts/runner-csv', 'runner-payouts.csv');
  };

  return (
    <div className="space-y-6">
      {/* Weekly Settlement Header & Action Controls */}
      <div className="bg-gradient-to-r from-emerald-900 via-teal-900 to-slate-900 p-6 rounded-2xl text-white shadow-xl flex flex-col md:flex-row items-start md:items-center justify-between gap-4">
        <div>
          <div className="flex items-center space-x-2 text-emerald-400 text-xs font-bold uppercase tracking-wider mb-1">
            <ShieldCheck className="w-4 h-4" />
            <span>Weekly Automated Settlement Cycle</span>
          </div>
          <h2 className="text-xl font-black">Apna GaonBazaar Payout Clearinghouse</h2>
          <p className="text-xs text-slate-300 mt-1 max-w-xl leading-relaxed">
            Direct manual bank and UPI settlement queue. GaonBazaar charges 0% platform commission, ₹0 online fee on COD orders, and only 2% + 18% GST processing deduction on paid Razorpay online orders.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2.5 shrink-0">
          <button
            onClick={() => {
              setShowRefundModal(true);
              setRefundErrorMsg(null);
              setRefundSuccessMsg(null);
            }}
            className="px-3.5 py-2.5 bg-rose-500/20 hover:bg-rose-500/30 text-rose-200 hover:text-white rounded-xl text-xs font-bold flex items-center space-x-1.5 transition border border-rose-500/30 active:scale-95"
            title="Issue Order Refund"
          >
            <RotateCcw className="w-4 h-4 text-rose-400" />
            <span>Issue Refund</span>
          </button>
          <button
            onClick={downloadVendorCsv}
            className="px-3.5 py-2.5 bg-white/10 hover:bg-white/20 text-white rounded-xl text-xs font-bold flex items-center space-x-1.5 transition border border-white/20 active:scale-95"
            title="Export Corporate Bulk NEFT File"
          >
            <Download className="w-4 h-4" />
            <span>Vendor CSV</span>
          </button>
          <button
            onClick={downloadRunnerCsv}
            className="px-3.5 py-2.5 bg-white/10 hover:bg-white/20 text-white rounded-xl text-xs font-bold flex items-center space-x-1.5 transition border border-white/20 active:scale-95"
            title="Export Runner Delivery Settlement File"
          >
            <Download className="w-4 h-4" />
            <span>Runner CSV</span>
          </button>
          <button
            onClick={handleTriggerWeeklyBatch}
            disabled={isProcessingBatch}
            className="px-5 py-2.5 bg-emerald-500 hover:bg-emerald-600 active:scale-95 text-slate-950 font-black rounded-xl text-xs flex items-center space-x-2 shadow-lg shadow-emerald-500/30 transition disabled:opacity-50"
          >
            {isProcessingBatch ? (
              <>
                <div className="w-3.5 h-3.5 border-2 border-slate-950 border-t-transparent rounded-full animate-spin" />
                <span>Processing...</span>
              </>
            ) : (
              <>
                <Send className="w-4 h-4" />
                <span>Process Weekly Batch Payout</span>
              </>
            )}
          </button>
        </div>
      </div>

      {/* Issue Refund Modal */}
      {showRefundModal && (
        <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-xs flex items-center justify-center p-4 animate-in fade-in">
          <div className="bg-white rounded-2xl max-w-md w-full p-6 shadow-2xl border border-slate-200 space-y-4">
            <div className="flex items-center justify-between border-b border-slate-100 pb-3">
              <div className="flex items-center space-x-2 text-rose-600">
                <RotateCcw className="w-5 h-5" />
                <h3 className="font-extrabold text-base text-slate-900">Issue Order Refund</h3>
              </div>
              <button
                onClick={() => setShowRefundModal(false)}
                className="text-slate-400 hover:text-slate-600 p-1 rounded-lg"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            <p className="text-xs text-slate-500 leading-relaxed">
              Refunds are processed via Razorpay Gateway for online orders or registered as direct cash disbursement for COD. Refunded orders are automatically excluded from partner settlements.
            </p>

            {refundSuccessMsg && (
              <div className="p-3 bg-emerald-50 border border-emerald-200 rounded-xl text-xs text-emerald-800 font-medium">
                {refundSuccessMsg}
              </div>
            )}

            {refundErrorMsg && (
              <div className="p-3 bg-rose-50 border border-rose-200 rounded-xl text-xs text-rose-800 font-medium">
                {refundErrorMsg}
              </div>
            )}

            <div className="space-y-3">
              <div>
                <label className="text-xs font-bold text-slate-700 block mb-1">Order ID *</label>
                <input
                  type="text"
                  placeholder="e.g. ord_abc123"
                  value={refundOrderId}
                  onChange={(e) => setRefundOrderId(e.target.value)}
                  className="w-full px-3 py-2 text-xs border border-slate-200 rounded-xl focus:outline-none focus:ring-2 focus:ring-rose-500/20 focus:border-rose-500 font-mono"
                />
              </div>

              <div>
                <label className="text-xs font-bold text-slate-700 block mb-1">
                  Refund Amount (₹) <span className="text-slate-400 font-normal">(Leave empty for Full Refund)</span>
                </label>
                <input
                  type="number"
                  step="0.01"
                  placeholder="Full Order Amount"
                  value={refundAmount}
                  onChange={(e) => setRefundAmount(e.target.value)}
                  className="w-full px-3 py-2 text-xs border border-slate-200 rounded-xl focus:outline-none focus:ring-2 focus:ring-rose-500/20 focus:border-rose-500"
                />
              </div>

              <div>
                <label className="text-xs font-bold text-slate-700 block mb-1">Reason</label>
                <input
                  type="text"
                  placeholder="e.g. Item unavailable, Customer cancellation"
                  value={refundReason}
                  onChange={(e) => setRefundReason(e.target.value)}
                  className="w-full px-3 py-2 text-xs border border-slate-200 rounded-xl focus:outline-none focus:ring-2 focus:ring-rose-500/20 focus:border-rose-500"
                />
              </div>
            </div>

            <div className="flex justify-end space-x-2 pt-2 border-t border-slate-100">
              <button
                type="button"
                onClick={() => setShowRefundModal(false)}
                className="px-4 py-2 text-xs font-bold text-slate-600 hover:bg-slate-100 rounded-xl transition"
              >
                Close
              </button>
              <button
                type="button"
                onClick={handleIssueRefund}
                disabled={isRefunding}
                className="px-4 py-2 bg-rose-600 hover:bg-rose-700 text-white text-xs font-black rounded-xl transition flex items-center space-x-1.5 shadow-md shadow-rose-600/30 disabled:opacity-50"
              >
                {isRefunding ? (
                  <>
                    <div className="w-3.5 h-3.5 border-2 border-white border-t-transparent rounded-full animate-spin" />
                    <span>Processing...</span>
                  </>
                ) : (
                  <>
                    <RotateCcw className="w-3.5 h-3.5" />
                    <span>Confirm & Execute Refund</span>
                  </>
                )}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Batch Execution Results Notification */}
      {batchResult && (
        <div className="p-4 bg-emerald-50 border border-emerald-200 rounded-2xl flex items-start space-x-3 text-emerald-900 animate-in fade-in">
          <CheckCircle className="w-5 h-5 text-emerald-600 shrink-0 mt-0.5" />
          <div className="text-xs space-y-1">
            <h4 className="font-extrabold text-sm text-emerald-800">Weekly Batch Payout Executed Successfully</h4>
            <p className="text-emerald-700">{batchResult.message}</p>
            <div className="flex flex-wrap gap-4 font-mono font-bold text-[11px] pt-1">
              <span>Batch ID: {batchResult.batch_id}</span>
              <span>Settled Vendors: {batchResult.settled_vendors}</span>
              <span>Settled Runners: {batchResult.settled_runners}</span>
              <span>Total Dispatched: ₹{batchResult.total_settled_amount.toFixed(2)}</span>
            </div>
          </div>
        </div>
      )}

      {batchError && (
        <div className="p-4 bg-rose-50 border border-rose-200 rounded-2xl flex items-start space-x-3 text-rose-900 animate-in fade-in">
          <AlertTriangle className="w-5 h-5 text-rose-600 shrink-0 mt-0.5" />
          <div className="text-xs">
            <h4 className="font-bold text-rose-800">Batch Settlement Notice</h4>
            <p className="text-rose-700">{batchError}</p>
          </div>
        </div>
      )}

      {/* Financial Summary Cards (Part 4: Role-Based Display & Profit Tracking) */}
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
        {/* Card 1: Total Customer Collected */}
        <div className="bg-white p-5 rounded-2xl border border-slate-200 shadow-xs">
          <div className="flex items-center justify-between mb-2">
            <span className="text-[11px] font-bold text-slate-500 uppercase tracking-wider">
              Total Customer Collected
            </span>
            <div className="w-8 h-8 rounded-xl bg-slate-100 text-slate-700 flex items-center justify-center">
              <CircleDollarSign className="w-4 h-4" />
            </div>
          </div>
          <div className="text-2xl font-black text-slate-900">
            ₹{(ledger.total_customer_collected ?? (totalVendorPayouts + totalRunnerPayouts + ledger.platform_fee_collected)).toFixed(2)}
          </div>
          <div className="text-[11px] text-slate-400 mt-1">
            Total gross collected across {ledger.total_delivered_orders} delivered order(s)
          </div>
        </div>

        {/* Card 2: Total Vendor Payable (100% of vendor_price * qty) */}
        <div className="bg-white p-5 rounded-2xl border border-slate-200 shadow-xs">
          <div className="flex items-center justify-between mb-2">
            <span className="text-[11px] font-bold text-slate-500 uppercase tracking-wider">
              Vendor Payable (100%)
            </span>
            <div className="w-8 h-8 rounded-xl bg-emerald-50 text-emerald-700 flex items-center justify-center">
              <Store className="w-4 h-4" />
            </div>
          </div>
          <div className="text-2xl font-black text-emerald-700">
            ₹{(ledger.total_vendor_payable ?? totalVendorPayouts).toFixed(2)}
          </div>
          <div className="text-[11px] text-emerald-600 font-semibold mt-1">
            100% vendor item price (0% platform cut)
          </div>
        </div>

        {/* Card 3: Total Runner Payable (100% of delivery share) */}
        <div className="bg-white p-5 rounded-2xl border border-slate-200 shadow-xs">
          <div className="flex items-center justify-between mb-2">
            <span className="text-[11px] font-bold text-slate-500 uppercase tracking-wider">
              Runner Payable (80%)
            </span>
            <div className="w-8 h-8 rounded-xl bg-blue-50 text-blue-700 flex items-center justify-center">
              <Bike className="w-4 h-4" />
            </div>
          </div>
          <div className="text-2xl font-black text-blue-700">
            ₹{(ledger.total_runner_payable ?? totalRunnerPayouts).toFixed(2)}
          </div>
          <div className="text-[11px] text-blue-600 font-semibold mt-1">
            80% delivery fee share (0% Razorpay deduction)
          </div>
        </div>

        {/* Card 4: Net Platform Profit */}
        <div className="bg-gradient-to-br from-purple-50 to-indigo-50/50 p-5 rounded-2xl border border-purple-200 shadow-xs">
          <div className="flex items-center justify-between mb-2">
            <span className="text-[11px] font-bold text-purple-900 uppercase tracking-wider">
              Net Platform Profit
            </span>
            <div className="w-8 h-8 rounded-xl bg-purple-600 text-white flex items-center justify-center shadow-xs">
              <CircleDollarSign className="w-4 h-4" />
            </div>
          </div>
          <div className="text-2xl font-black text-purple-900">
            ₹{(ledger.net_platform_profit ?? ((ledger.item_margins_total || 0) + (ledger.platform_delivery_share_total || 0) + ledger.platform_fee_collected)).toFixed(2)}
          </div>
          <div className="text-[11px] text-purple-700 font-semibold mt-1">
            Item markups + Delivery split + ₹3 fees
          </div>
        </div>
      </div>

      {/* Clear Revenue Audit Breakdown (Part 4) */}
      <div className="bg-white rounded-2xl border border-slate-200 p-5 shadow-xs">
        <h4 className="text-xs font-black text-slate-900 uppercase tracking-wider mb-3">
          Net Platform Profit Audit Breakdown
        </h4>
        <div className="grid grid-cols-1 md:grid-cols-3 gap-3">
          <div className="p-3.5 bg-slate-50 rounded-xl border border-slate-100">
            <span className="text-[11px] font-bold text-slate-500 block">1. Item Markup Margin</span>
            <span className="text-lg font-black text-slate-900">
              ₹{(ledger.item_margins_total || 0).toFixed(2)}
            </span>
            <p className="text-[10px] text-slate-500 mt-0.5">
              ₹0 (₹5/₹10 MRP & full MRP), up to ₹2 (below MRP) & ₹5 (loose/non-MRP items)
            </p>
          </div>
          <div className="p-3.5 bg-slate-50 rounded-xl border border-slate-100">
            <span className="text-[11px] font-bold text-slate-500 block">2. Platform Delivery Share</span>
            <span className="text-lg font-black text-slate-900">
              ₹{(ledger.platform_delivery_share_total || 0).toFixed(2)}
            </span>
            <p className="text-[10px] text-slate-500 mt-0.5">
              Distance-based delivery fee tier split (e.g. ₹3/₹5 platform share)
            </p>
          </div>
          <div className="p-3.5 bg-slate-50 rounded-xl border border-slate-100">
            <span className="text-[11px] font-bold text-slate-500 block">3. Checkout Platform Fees</span>
            <span className="text-lg font-black text-slate-900">
              ₹{(ledger.platform_checkout_fee_total ?? ledger.platform_fee_collected).toFixed(2)}
            </span>
            <p className="text-[10px] text-slate-500 mt-0.5">
              Fixed ₹3.00 customer checkout fee per delivered order
            </p>
          </div>
        </div>
      </div>

      {/* Vendor Payouts Breakdown */}
      <div className="bg-white rounded-xl border border-slate-200 shadow-sm overflow-hidden">
        <div className="p-5 border-b border-slate-200 flex items-center justify-between">
          <div>
            <h4 className="font-extrabold text-slate-800 text-sm">
              Kirana Store Settlements (Product Subtotals)
            </h4>
            <p className="text-xs text-slate-500">
              Zero deduction guarantee: GaonBazaar takes 0% commission from local village merchants.
            </p>
          </div>
          <span className="text-xs font-mono font-bold px-2.5 py-1 bg-emerald-50 text-emerald-800 rounded-full border border-emerald-200">
            Weekly Cycle: Tue & Fri
          </span>
        </div>
        <div className="overflow-x-auto">
          <table className="w-full text-left border-collapse text-xs">
            <thead>
              <tr className="bg-slate-50 text-slate-600 font-bold border-b border-slate-200">
                <th className="py-3 px-4">Store Name</th>
                <th className="py-3 px-4">Orders Fulfilled</th>
                <th className="py-3 px-4">Subtotal Sales</th>
                <th className="py-3 px-4">Commission</th>
                <th className="py-3 px-4">Held (Returns)</th>
                <th className="py-3 px-4">Available Payout Due</th>
                <th className="py-3 px-4">Bank Verification</th>
                <th className="py-3 px-4">Settlement Status</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100 text-slate-700">
              {ledger.vendor_settlements.map((v, idx) => {
                const held = v.held_amount ?? v.held_vendor_amount ?? 0;
                const maturing = v.maturing_amount ?? 0;
                const avail = v.available_for_payout ?? Math.max(0, (v.unpaid_balance ?? v.total_payout) - held - maturing);
                return (
                  <tr key={idx} className="hover:bg-slate-50/50">
                    <td className="py-3 px-4 font-semibold text-slate-800">
                      {v.store_name}
                      {maturing > 0 && (
                        <div className="text-[10px] font-medium text-amber-700">Clearing (&lt;48h): ₹{maturing.toFixed(2)}</div>
                      )}
                    </td>
                    <td className="py-3 px-4">{v.order_count}</td>
                    <td className="py-3 px-4 font-bold text-slate-900">₹{v.total_payout.toFixed(2)}</td>
                    <td className="py-3 px-4 text-emerald-600 font-bold">0.0% (₹0.00)</td>
                    <td className="py-3 px-4 font-bold text-rose-700">{held > 0 ? `₹${held.toFixed(2)}` : '—'}</td>
                    <td className="py-3 px-4 font-extrabold text-emerald-700">
                      ₹{avail.toFixed(2)}
                    </td>
                  <td className="py-3 px-4">
                    <span className="inline-flex items-center gap-1 text-[11px] font-bold text-slate-700 bg-slate-100 px-2 py-0.5 rounded border border-slate-200">
                      <CheckCircle className="w-3 h-3 text-emerald-600" />
                      Account Provided
                    </span>
                  </td>
                  <td className="py-3 px-4">
                    <span className="inline-flex items-center gap-1 text-[11px] font-bold text-emerald-700 bg-emerald-50 px-2 py-0.5 rounded border border-emerald-200">
                      <CheckCircle className="w-3 h-3" />
                      Manual Payout Ready
                    </span>
                  </td>
                </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </div>

      {/* Runner Payouts Breakdown */}
      <div className="bg-white rounded-xl border border-slate-200 shadow-sm overflow-hidden">
        <div className="p-5 border-b border-slate-200 flex items-center justify-between">
          <div>
            <h4 className="font-extrabold text-slate-800 text-sm">
              Runner Delivery Fee Settlements
            </h4>
            <p className="text-xs text-slate-500">
              Runners receive 80% of customer delivery fee (0% Razorpay deduction) after 2-day (48h) delivery clearance.
            </p>
          </div>
          <span className="text-xs font-mono font-bold px-2.5 py-1 bg-blue-50 text-blue-800 rounded-full border border-blue-200">
            Settlement Window: T+2 Days (48h)
          </span>
        </div>
        <div className="overflow-x-auto">
          <table className="w-full text-left border-collapse text-xs">
            <thead>
              <tr className="bg-slate-50 text-slate-600 font-bold border-b border-slate-200">
                <th className="py-3 px-4">Runner ID</th>
                <th className="py-3 px-4">Delivered Orders</th>
                <th className="py-3 px-4">Delivery Share Earned (80%)</th>
                <th className="py-3 px-4">Gateway Fee Cut</th>
                <th className="py-3 px-4">Net Payout Due</th>
                <th className="py-3 px-4">Bank Verification</th>
                <th className="py-3 px-4">Status</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100 text-slate-700">
              {ledger.runner_settlements.map((r, idx) => (
                <tr key={idx} className="hover:bg-slate-50/50">
                  <td className="py-3 px-4 font-mono font-bold text-slate-800">{r.runner_id}</td>
                  <td className="py-3 px-4">{r.order_count}</td>
                  <td className="py-3 px-4 font-bold text-slate-900">₹{r.total_payout.toFixed(2)}</td>
                  <td className="py-3 px-4 text-slate-400">0% (₹0.00)</td>
                  <td className="py-3 px-4 font-extrabold text-blue-700">
                    ₹{r.total_payout.toFixed(2)}
                  </td>
                  <td className="py-3 px-4">
                    <span className="inline-flex items-center gap-1 text-[11px] font-bold text-slate-700 bg-slate-100 px-2 py-0.5 rounded border border-slate-200">
                      <CheckCircle className="w-3 h-3 text-blue-600" />
                      Account Provided
                    </span>
                  </td>
                  <td className="py-3 px-4">
                    <span className="inline-flex items-center gap-1 text-[11px] font-bold text-blue-700 bg-blue-50 px-2 py-0.5 rounded border border-blue-200">
                      <CheckCircle className="w-3 h-3" />
                      Manual Payout Ready
                    </span>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
};
