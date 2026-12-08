import React, { useEffect, useState } from 'react';
import { RotateCcw, CheckCircle, AlertTriangle, Truck, Ban, RefreshCw, X } from 'lucide-react';
import { adminApi } from '../api';
import { resolveMediaUrl } from '../portals/shared/apiClient';
import { StatusBadge } from '../portals/shared/components';

import type { AdminDataScope } from '../types';

export const RefundsView: React.FC<{ scope?: AdminDataScope }> = ({ scope = 'production' }) => {
  const [refunds, setRefunds] = useState<any[]>([]);
  const [returnsQueue, setReturnsQueue] = useState<any[]>([]);
  const [statusFilter, setStatusFilter] = useState<string>('ALL');
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [actionMsg, setActionMsg] = useState<string | null>(null);

  // Structured Adjudication Modal State
  const [decisionModal, setDecisionModal] = useState<{
    ret: any;
    mode: 'APPROVE' | 'ASSIGN_PICKUP' | 'REJECT' | 'EXECUTE_REFUND';
  } | null>(null);
  const [respChoice, setRespChoice] = useState<string>('VENDOR');
  const [respNotes, setRespNotes] = useState<string>('');
  const [adminNotes, setAdminNotes] = useState<string>('');
  const [rejectReason, setRejectReason] = useState<string>('Outside return window / condition mismatch');
  const [runnerIdInput, setRunnerIdInput] = useState<string>('');
  const [runnerCompInput, setRunnerCompInput] = useState<string>('');
  const [manualCodRef, setManualCodRef] = useState<string>('');
  const [manualCodMethod, setManualCodMethod] = useState<string>('UPI');

  useEffect(() => {
    void loadAll();
  }, [statusFilter, scope]);

  const loadAll = async () => {
    setLoading(true);
    try {
      const [refData, retData] = await Promise.all([
        adminApi.getRefunds(scope).catch(() => []),
        adminApi.getAdminReturns(scope).catch(() => []),
      ]);
      setRefunds(Array.isArray(refData) ? refData : []);
      const allRets = Array.isArray(retData) ? retData : [];
      setReturnsQueue(
        statusFilter === 'ALL'
          ? allRets
          : allRets.filter((r) => (r.status || '').toUpperCase() === statusFilter)
      );
    } finally {
      setLoading(false);
    }
  };

  const openModal = (ret: any, mode: 'APPROVE' | 'ASSIGN_PICKUP' | 'REJECT' | 'EXECUTE_REFUND') => {
    setDecisionModal({ ret, mode });
    setRespChoice(ret.responsibility || (ret.complaint_subtype === 'DELIVERY_ISSUE' ? 'RUNNER' : 'VENDOR'));
    setRespNotes(ret.responsibility_notes || '');
    setAdminNotes(ret.admin_notes || '');
    setRejectReason('Outside return window / condition mismatch');
    setRunnerIdInput(ret.runner_id || '');
    setRunnerCompInput(ret.runner_compensation_amount ? String(ret.runner_compensation_amount) : '');
    setManualCodRef('');
    setManualCodMethod('UPI');
  };

  const handleSubmitModal = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!decisionModal) return;
    const { ret, mode } = decisionModal;
    setBusyId(ret.id);
    setActionMsg(null);
    try {
      if (mode === 'EXECUTE_REFUND') {
        await adminApi.adminExecuteReturnRefund(ret.id, {
          manual_refund_reference: manualCodRef.trim() || undefined,
          manual_refund_method: manualCodRef.trim() ? manualCodMethod : undefined,
          admin_notes: adminNotes.trim() || undefined,
          responsibility: respChoice || undefined,
          responsibility_notes: respNotes.trim() || undefined,
        });
        setActionMsg(`Refund executed cleanly for Return #${ret.id.slice(0, 8)}.`);
      } else {
        const compNum = runnerCompInput.trim() ? parseFloat(runnerCompInput) : undefined;
        await adminApi.adminReturnDecision(ret.id, {
          decision: mode === 'REJECT' ? 'REJECTED' : 'APPROVED',
          runner_id: runnerIdInput.trim() || undefined,
          admin_notes: adminNotes.trim() || undefined,
          rejection_reason: mode === 'REJECT' ? rejectReason.trim() : undefined,
          responsibility: respChoice || undefined,
          responsibility_notes: respNotes.trim() || undefined,
          runner_compensation_amount: compNum && compNum > 0 ? compNum : undefined,
        });
        setActionMsg(`Decision (${mode}) saved for Return #${ret.id.slice(0, 8)}.`);
      }
      setDecisionModal(null);
      await loadAll();
    } catch (err: any) {
      setActionMsg(`Error: ${err?.message || 'Action failed'}`);
    } finally {
      setBusyId(null);
    }
  };

  const handleSyncRefund = async (refundId: string) => {
    setBusyId(refundId);
    setActionMsg(null);
    try {
      const res = await adminApi.syncRefundStatus(refundId);
      setActionMsg(`Synced refund #${refundId.slice(0, 8)} -> ${res.status}`);
      await loadAll();
    } catch (err: any) {
      setActionMsg(`Sync failed: ${err?.message || 'Error'}`);
    } finally {
      setBusyId(null);
    }
  };

  return (
    <div className="space-y-6">
      <div className="bg-white rounded-2xl p-5 border border-slate-200 shadow-xs flex flex-wrap items-center justify-between gap-3">
        <div>
          <div className="flex items-center space-x-2">
            <RotateCcw className="w-5 h-5 text-emerald-600" />
            <h2 className="text-sm font-extrabold text-slate-900">
              Returns, Exchanges & Refunds Arbitration Console
            </h2>
          </div>
          <p className="text-xs text-slate-500 mt-0.5">
            Arbitrate vendor-flagged disputes, assign reverse pickups, release vendor payout holds, and execute Razorpay or verified manual COD refunds.
          </p>
        </div>
        <div className="flex flex-wrap gap-1.5">
          {['ALL', 'REQUESTED', 'VENDOR_FLAGGED', 'PICKUP_ASSIGNED', 'PICKED_UP', 'APPROVED_FOR_REFUND', 'COMPLETED'].map((st) => (
            <button
              key={st}
              type="button"
              onClick={() => setStatusFilter(st)}
              className={`px-3 py-1 rounded-full text-[11px] font-bold border ${
                statusFilter === st
                  ? 'bg-slate-900 text-white border-slate-900'
                  : 'bg-slate-50 text-slate-600 border-slate-200 hover:bg-slate-100'
              }`}
            >
              {st}
            </button>
          ))}
        </div>
      </div>

      {actionMsg && (
        <div className="px-4 py-2.5 rounded-xl bg-emerald-50 border border-emerald-200 text-xs font-bold text-emerald-900">
          {actionMsg}
        </div>
      )}

      {/* Active Returns & Exchanges Queue */}
      <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
        <div className="px-5 py-3.5 border-b border-slate-100 flex items-center justify-between">
          <h3 className="text-xs font-extrabold uppercase tracking-wide text-slate-700">
            Customer Return & Exchange Requests ({returnsQueue.length})
          </h3>
          {loading && <span className="text-[11px] text-slate-400">Syncing...</span>}
        </div>
        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
              <tr>
                <th className="px-5 py-3">Return / Order</th>
                <th className="px-5 py-3">Type & Issue</th>
                <th className="px-5 py-3">Vendor Review</th>
                <th className="px-5 py-3">Held Amount</th>
                <th className="px-5 py-3">Status</th>
                <th className="px-5 py-3 text-right">Arbitration Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100 font-medium text-slate-700">
              {returnsQueue.length === 0 ? (
                <tr>
                  <td colSpan={6} className="px-5 py-10 text-center text-slate-400">
                    No return or exchange requests matching "{statusFilter}".
                  </td>
                </tr>
              ) : (
                returnsQueue.map((ret) => {
                  const isFlagged = (ret.vendor_status || '').toUpperCase() === 'FLAGGED' || (ret.status || '').includes('FLAGGED');
                  const isClosed = ['REFUNDED', 'REJECTED', 'EXCHANGE_DELIVERED', 'COMPLETED', 'CLOSED'].includes((ret.status || '').toUpperCase());
                  const canExecRefund =
                    !isClosed &&
                    (ret.request_type || '').toUpperCase() !== 'EXCHANGE' &&
                    ['APPROVED', 'PICKED_UP', 'APPROVED_FOR_REFUND', 'REFUND_PENDING'].includes((ret.status || '').toUpperCase());
                  return (
                    <tr key={ret.id} className="hover:bg-slate-50/70">
                      <td className="px-5 py-3.5">
                        <div className="font-mono font-bold text-slate-900">#{ret.id.slice(0, 8)}</div>
                        <div className="text-[11px] text-indigo-700 font-mono">Order #{(ret.order_id || '').slice(0, 8)}</div>
                        <div className="text-[10px] text-slate-500">{ret.store_name || ''}</div>
                      </td>
                      <td className="px-5 py-3.5 max-w-xs space-y-1">
                        <div className="font-bold text-slate-900">
                          {ret.request_type} • {(ret.complaint_subtype || ret.reason).replace(/_/g, ' ')} (×{ret.quantity || 1})
                        </div>
                        <div className="text-[11px] text-slate-500">
                          {ret.requested_size ? `Size: ${ret.requested_size} ` : ''}
                          {ret.requested_colour ? `Colour: ${ret.requested_colour} ` : ''}
                          {ret.statutory_exception ? '• STATUTORY EXCEPTION ' : ''}
                          {ret.no_pickup_required ? '• No-Pickup Required ' : ''}
                          {ret.responsibility ? `• Fault: ${ret.responsibility}` : ''}
                        </div>
                        {ret.notes && <div className="text-[11px] text-slate-600">{ret.notes}</div>}
                        {Array.isArray(ret.evidence_urls) && ret.evidence_urls.length > 0 && (
                          <div className="flex flex-wrap gap-1 pt-0.5">
                            {ret.evidence_urls.map((u: string, idx: number) => (
                              <a key={idx} href={resolveMediaUrl(u)} target="_blank" rel="noopener noreferrer">
                                <img src={resolveMediaUrl(u)} alt="Evidence" className="w-9 h-9 rounded object-cover border border-slate-200" />
                              </a>
                            ))}
                          </div>
                        )}
                      </td>
                      <td className="px-5 py-3.5">
                        <span
                          className={`inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold ${
                            isFlagged ? 'bg-amber-100 text-amber-800' : 'bg-slate-100 text-slate-700'
                          }`}
                        >
                          {isFlagged && <AlertTriangle className="w-3 h-3" />}
                          {ret.vendor_status || 'PENDING'}
                        </span>
                        {ret.vendor_notes && <div className="text-[10px] text-slate-500 mt-0.5">{ret.vendor_notes}</div>}
                      </td>
                      <td className="px-5 py-3.5 font-bold text-rose-700">
                        {(ret.held_vendor_amount || 0) > 0 ? `₹${Number(ret.held_vendor_amount).toFixed(2)}` : '—'}
                      </td>
                      <td className="px-5 py-3.5">
                        <StatusBadge status={ret.status} />
                      </td>
                      <td className="px-5 py-3.5 text-right space-x-1.5 whitespace-nowrap">
                        {!isClosed && (
                          <>
                            <button
                              type="button"
                              disabled={busyId === ret.id}
                              onClick={() => openModal(ret, 'APPROVE')}
                              className="px-2.5 py-1 rounded-lg bg-emerald-600 text-white text-[11px] font-bold"
                            >
                              {ret.request_type === 'EXCHANGE' ? 'Approve Exchange' : 'Approve & Assign Fault'}
                            </button>
                            {!ret.no_pickup_required && (
                              <button
                                type="button"
                                disabled={busyId === ret.id}
                                onClick={() => openModal(ret, 'ASSIGN_PICKUP')}
                                className="px-2.5 py-1 rounded-lg bg-amber-600 text-white text-[11px] font-bold inline-flex items-center gap-1"
                              >
                                <Truck className="w-3 h-3" /> Assign Pickup
                              </button>
                            )}
                            {canExecRefund && (
                              <button
                                type="button"
                                disabled={busyId === ret.id}
                                onClick={() => openModal(ret, 'EXECUTE_REFUND')}
                                className="px-2.5 py-1 rounded-lg bg-slate-900 text-white text-[11px] font-bold inline-flex items-center gap-1"
                              >
                                <CheckCircle className="w-3 h-3" /> Execute Refund
                              </button>
                            )}
                            <button
                              type="button"
                              disabled={busyId === ret.id}
                              onClick={() => openModal(ret, 'REJECT')}
                              className="px-2.5 py-1 rounded-lg border border-rose-200 text-rose-700 text-[11px] font-bold inline-flex items-center gap-1"
                            >
                              <Ban className="w-3 h-3" /> Reject
                            </button>
                          </>
                        )}
                      </td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Gateway Refunds Audit Ledger */}
      <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
        <div className="px-5 py-3 border-b border-slate-100 flex items-center justify-between">
          <h3 className="text-xs font-extrabold uppercase tracking-wide text-slate-700">
            Gateway & COD Refunds Audit Ledger ({refunds.length})
          </h3>
          <button type="button" onClick={() => void loadAll()} className="text-xs font-bold text-emerald-700 hover:underline inline-flex items-center gap-1">
            <RefreshCw className="w-3.5 h-3.5" /> Refresh
          </button>
        </div>
        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
              <tr>
                <th className="px-5 py-3">Refund / Order</th>
                <th className="px-5 py-3">Source & Ref ID</th>
                <th className="px-5 py-3">Amount & Scope</th>
                <th className="px-5 py-3">Timeline / Notes</th>
                <th className="px-5 py-3">Status</th>
                <th className="px-5 py-3 text-right">Sync</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100 font-medium text-slate-700">
              {refunds.length === 0 ? (
                <tr>
                  <td colSpan={6} className="px-6 py-10 text-center text-slate-400">
                    Zero refund disputes. All customer settlements reconciled.
                  </td>
                </tr>
              ) : (
                refunds.map((r) => (
                  <tr key={r.id} className="hover:bg-slate-50/80 transition">
                    <td className="px-5 py-4">
                      <div className="font-mono font-bold text-slate-900">#{r.id.slice(0, 8)}</div>
                      <div className="font-mono text-[11px] text-indigo-700">Order #{(r.order_id || '').slice(0, 8)}</div>
                    </td>
                    <td className="px-5 py-4">
                      <div className="font-bold text-slate-800">{r.refund_method || 'RAZORPAY_SOURCE'}</div>
                      <div className="font-mono text-[11px] text-slate-500">{r.gateway_refund_id || 'PENDING'}</div>
                    </td>
                    <td className="px-5 py-4">
                      <div className="font-black text-slate-900">₹{Number(r.amount || 0).toFixed(2)}</div>
                      <div className="text-[10px] text-slate-500">{r.refund_scope || r.refund_type}</div>
                    </td>
                    <td className="px-5 py-4 text-slate-600 max-w-xs">
                      <div>{r.reason}</div>
                      {r.timeline_note && <div className="text-[10px] text-emerald-700 font-semibold">{r.timeline_note}</div>}
                      {r.failure_reason && <div className="text-[10px] text-rose-700 font-semibold">Failed: {r.failure_reason}</div>}
                    </td>
                    <td className="px-5 py-4">
                      <StatusBadge status={r.status || 'COMPLETED'} />
                    </td>
                    <td className="px-5 py-4 text-right">
                      {!String(r.gateway_refund_id || '').startsWith('cod_') && r.status !== 'COMPLETED' && (
                        <button
                          type="button"
                          disabled={busyId === r.id}
                          onClick={() => void handleSyncRefund(r.id)}
                          className="px-2.5 py-1 rounded-lg bg-indigo-600 text-white text-[11px] font-bold"
                        >
                          Sync Razorpay
                        </button>
                      )}
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Structured Return / Responsibility / Refund Modal */}
      {decisionModal && (
        <div className="fixed inset-0 bg-slate-950/75 z-50 flex items-center justify-center p-4 backdrop-blur-xs">
          <form onSubmit={handleSubmitModal} className="bg-white rounded-2xl max-w-lg w-full p-5 space-y-3.5 shadow-2xl border border-slate-200">
            <div className="flex items-center justify-between border-b border-slate-100 pb-2.5">
              <h3 className="text-sm font-black text-slate-900">
                {decisionModal.mode.replace(/_/g, ' ')} — Return #{decisionModal.ret.id.slice(0, 8)}
              </h3>
              <button type="button" onClick={() => setDecisionModal(null)} className="text-slate-400 hover:text-slate-700">
                <X className="w-5 h-5" />
              </button>
            </div>

            {Array.isArray(decisionModal.ret.evidence_urls) && decisionModal.ret.evidence_urls.length > 0 && (
              <div className="flex flex-wrap gap-2 bg-slate-50 p-2.5 rounded-xl border border-slate-200">
                {decisionModal.ret.evidence_urls.map((u: string, idx: number) => (
                  <a key={idx} href={resolveMediaUrl(u)} target="_blank" rel="noopener noreferrer">
                    <img src={resolveMediaUrl(u)} alt="Evidence" className="w-16 h-16 rounded-lg object-cover border border-slate-300" />
                  </a>
                ))}
              </div>
            )}

            {decisionModal.mode !== 'REJECT' && (
              <div className="space-y-2 text-xs">
                <label className="block font-bold text-slate-700">Fault / Responsibility Attribution</label>
                <select
                  value={respChoice}
                  onChange={(e) => setRespChoice(e.target.value)}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 bg-white font-semibold"
                >
                  <option value="VENDOR">VENDOR (Vendor Fault / Hold Applies)</option>
                  <option value="RUNNER">RUNNER (Runner Damage — Auto Releases Vendor Hold)</option>
                  <option value="PLATFORM">PLATFORM (Platform Exception — Auto Releases Vendor Hold)</option>
                  <option value="CUSTOMER">CUSTOMER (Customer Non-Vendor Fault — Releases Vendor Hold)</option>
                  <option value="NEUTRAL">NEUTRAL (Standard Operational Resolution)</option>
                </select>
                <input
                  type="text"
                  value={respNotes}
                  onChange={(e) => setRespNotes(e.target.value)}
                  placeholder="Evidence / responsibility notes..."
                  className="w-full px-3 py-2 rounded-xl border border-slate-300"
                />
              </div>
            )}

            {decisionModal.mode === 'ASSIGN_PICKUP' && (
              <div className="grid grid-cols-2 gap-2 text-xs">
                <div>
                  <label className="block font-bold text-slate-700 mb-1">Runner ID (optional)</label>
                  <input
                    type="text"
                    value={runnerIdInput}
                    onChange={(e) => setRunnerIdInput(e.target.value)}
                    placeholder="Blank = broadcast"
                    className="w-full px-3 py-2 rounded-xl border border-slate-300 font-mono"
                  />
                </div>
                <div>
                  <label className="block font-bold text-slate-700 mb-1">Pickup Fee Override (₹)</label>
                  <input
                    type="number"
                    value={runnerCompInput}
                    onChange={(e) => setRunnerCompInput(e.target.value)}
                    placeholder="Auto tier (>=16)"
                    className="w-full px-3 py-2 rounded-xl border border-slate-300"
                  />
                </div>
              </div>
            )}

            {decisionModal.mode === 'EXECUTE_REFUND' && (decisionModal.ret.order_payment_method || '').toUpperCase() === 'COD' && (
              <div className="grid grid-cols-2 gap-2 text-xs bg-amber-50 p-3 rounded-xl border border-amber-200">
                <div>
                  <label className="block font-bold text-amber-900 mb-1">COD Refund Method</label>
                  <select value={manualCodMethod} onChange={(e) => setManualCodMethod(e.target.value)} className="w-full px-2.5 py-2 rounded-lg border border-amber-300 bg-white">
                    <option value="UPI">Manual UPI Transfer</option>
                    <option value="BANK_TRANSFER">Bank NEFT/IMPS</option>
                    <option value="CASH">Cash Settlement</option>
                  </select>
                </div>
                <div>
                  <label className="block font-bold text-amber-900 mb-1">Verified Reference / UTR</label>
                  <input
                    type="text"
                    value={manualCodRef}
                    onChange={(e) => setManualCodRef(e.target.value)}
                    placeholder="UTR / Receipt No."
                    required
                    className="w-full px-2.5 py-2 rounded-lg border border-amber-300 bg-white font-mono"
                  />
                </div>
              </div>
            )}

            {decisionModal.mode === 'REJECT' ? (
              <div className="text-xs">
                <label className="block font-bold text-slate-700 mb-1">Rejection Reason (sent to customer & releases vendor hold)</label>
                <textarea
                  rows={2}
                  value={rejectReason}
                  onChange={(e) => setRejectReason(e.target.value)}
                  required
                  className="w-full px-3 py-2 rounded-xl border border-slate-300"
                />
              </div>
            ) : (
              <div className="text-xs">
                <label className="block font-bold text-slate-700 mb-1">Admin Notes</label>
                <input
                  type="text"
                  value={adminNotes}
                  onChange={(e) => setAdminNotes(e.target.value)}
                  placeholder="Optional admin notes..."
                  className="w-full px-3 py-2 rounded-xl border border-slate-300"
                />
              </div>
            )}

            <div className="flex justify-end gap-2 pt-2">
              <button type="button" onClick={() => setDecisionModal(null)} className="px-4 py-2 rounded-xl border border-slate-200 text-xs font-bold">
                Cancel
              </button>
              <button
                type="submit"
                disabled={busyId === decisionModal.ret.id}
                className="px-4 py-2 rounded-xl bg-slate-900 text-white text-xs font-extrabold"
              >
                {decisionModal.mode === 'EXECUTE_REFUND' ? 'Confirm Refund' : 'Confirm Decision'}
              </button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
};
