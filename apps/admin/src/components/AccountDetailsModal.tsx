import React from 'react';
import {
  X,
  UserCheck,
  Store,
  Bike,
  Phone,
  MapPin,
  Clock,
  ShieldCheck,
  AlertCircle,
  CheckCircle2,
  XCircle,
  FileText,
  CreditCard,
} from 'lucide-react';
import type { AccountDetailRecord, KycHistoryEvent } from '../types';
import type { Language } from '../i18n';

interface AccountDetailsModalProps {
  account: AccountDetailRecord;
  lang: Language;
  onClose: () => void;
  onOpenKycReview?: (type: 'VENDOR' | 'RUNNER', partnerId: string) => void;
  onToggleUserStatus?: (userId: string, isActive: boolean, reason?: string) => Promise<void>;
}

export function formatIstDateTime(val?: string | null): string {
  if (!val) return '—';
  try {
    return new Date(val).toLocaleString('en-IN', {
      timeZone: 'Asia/Kolkata',
      day: '2-digit',
      month: 'short',
      year: 'numeric',
      hour: '2-digit',
      minute: '2-digit',
      hour12: true,
    });
  } catch {
    return String(val);
  }
}

export function kycModeBadgeMeta(kycMode?: string, lang: Language = 'en') {
  switch ((kycMode || '').toUpperCase()) {
    case 'UIDAI_SIGNATURE_VERIFIED':
      return {
        label: lang === 'hi' ? 'आधार QR से सत्यापित' : 'UIDAI QR Verified',
        cls: 'bg-emerald-100 text-emerald-800 border border-emerald-200',
      };
    case 'MANUAL_KYC_VERIFIED':
      return {
        label: lang === 'hi' ? 'मैनुअल KYC सत्यापित' : 'Manual KYC Verified',
        cls: 'bg-teal-100 text-teal-800 border border-teal-200',
      };
    case 'SANDBOX_DEMO_APPROVED':
      return {
        label: 'Sandbox Demo KYC',
        cls: 'bg-purple-100 text-purple-800 border border-purple-200',
      };
    case 'MANUAL_DOCUMENT_REVIEW':
      return {
        label: lang === 'hi' ? 'दस्तावेज़ जाँच बाकी' : 'KYC Pending Review',
        cls: 'bg-blue-100 text-blue-800 border border-blue-200',
      };
    case 'CORRECTION_REQUESTED':
      return {
        label: lang === 'hi' ? 'सुधार आवश्यक' : 'Correction Requested',
        cls: 'bg-orange-100 text-orange-800 border border-orange-200',
      };
    case 'REJECTED':
      return {
        label: lang === 'hi' ? 'KYC अस्वीकृत' : 'KYC Rejected',
        cls: 'bg-rose-100 text-rose-800 border border-rose-200',
      };
    default:
      return {
        label: lang === 'hi' ? 'असत्यापित' : 'Not Verified',
        cls: 'bg-slate-100 text-slate-600 border border-slate-200',
      };
  }
}

export function approvalBadgeMeta(approvalStatus?: string, lang: Language = 'en') {
  switch ((approvalStatus || '').toUpperCase()) {
    case 'APPROVED':
      return {
        label: lang === 'hi' ? 'स्वीकृत (Approved)' : 'APPROVED',
        cls: 'bg-emerald-600 text-white',
      };
    case 'REJECTED':
      return {
        label: lang === 'hi' ? 'अस्वीकृत (Rejected)' : 'REJECTED',
        cls: 'bg-rose-600 text-white',
      };
    case 'CORRECTION_REQUESTED':
      return {
        label: lang === 'hi' ? 'दस्तावेज़ सुधार बाकी' : 'CORRECTION REQUESTED',
        cls: 'bg-orange-500 text-white',
      };
    case 'PENDING':
      return {
        label: lang === 'hi' ? 'लंबित (Pending)' : 'PENDING',
        cls: 'bg-amber-500 text-white',
      };
    default:
      return {
        label: 'N/A',
        cls: 'bg-slate-200 text-slate-600',
      };
  }
}

export const KycHistoryTimeline: React.FC<{ history: KycHistoryEvent[]; lang: Language }> = ({
  history,
  lang,
}) => {
  if (!history || history.length === 0) {
    return (
      <div className="p-4 rounded-xl bg-slate-50 border border-slate-200 text-xs text-slate-500 text-center">
        {lang === 'hi'
          ? 'अभी तक कोई सत्यापन गतिविधि दर्ज नहीं है।'
          : 'No verification or status-change activity recorded yet.'}
      </div>
    );
  }

  return (
    <div className="space-y-2.5 max-h-72 overflow-y-auto pr-1">
      {history.map((ev) => {
        const isApprove = ev.new_status === 'APPROVED' || ev.action.includes('APPROVED');
        const isReject = ev.new_status === 'REJECTED' || ev.action.includes('REJECTED');
        const isCorrection =
          ev.new_status === 'CORRECTION_REQUESTED' || ev.action.includes('CORRECTION');
        return (
          <div
            key={ev.id}
            className="p-3 rounded-xl border border-slate-200 bg-white flex flex-col sm:flex-row sm:items-start justify-between gap-2"
          >
            <div className="space-y-1 min-w-0">
              <div className="flex flex-wrap items-center gap-1.5">
                {isApprove ? (
                  <CheckCircle2 className="w-3.5 h-3.5 text-emerald-600 shrink-0" />
                ) : isReject ? (
                  <XCircle className="w-3.5 h-3.5 text-rose-600 shrink-0" />
                ) : isCorrection ? (
                  <AlertCircle className="w-3.5 h-3.5 text-orange-500 shrink-0" />
                ) : (
                  <Clock className="w-3.5 h-3.5 text-slate-400 shrink-0" />
                )}
                <span className="font-mono text-[11px] font-bold text-slate-900">
                  {ev.action}
                </span>
                {(ev.previous_status || ev.new_status) && (
                  <span className="text-[10px] font-bold px-2 py-0.5 rounded-full bg-slate-100 text-slate-700 border border-slate-200">
                    {ev.previous_status ? `${ev.previous_status} → ` : ''}
                    {ev.new_status || 'UPDATED'}
                  </span>
                )}
              </div>
              {ev.reason && (
                <div className="text-[11px] text-rose-700 bg-rose-50 px-2 py-1 rounded border border-rose-100">
                  <strong>{lang === 'hi' ? 'कारण:' : 'Reason:'}</strong> {ev.reason}
                </div>
              )}
              {ev.remarks && (
                <div className="text-[11px] text-slate-700">
                  <strong>{lang === 'hi' ? 'टिप्पणी:' : 'Remarks:'}</strong> {ev.remarks}
                </div>
              )}
              {!ev.reason && !ev.remarks && ev.details && (
                <div className="text-[11px] text-slate-600 break-words">{ev.details}</div>
              )}
              <div className="text-[10px] text-slate-500">
                {lang === 'hi' ? 'द्वारा:' : 'By:'}{' '}
                <span className="font-semibold text-slate-700">
                  {ev.actor_name || ev.actor_id || 'Admin'}
                </span>
                {ev.actor_role ? ` (${ev.actor_role})` : ''}
                {ev.actor_id && ev.actor_name !== ev.actor_id ? ` • ${ev.actor_id}` : ''}
              </div>
            </div>
            <div className="text-[10px] font-semibold text-slate-500 whitespace-nowrap shrink-0">
              {formatIstDateTime(ev.created_at)}
            </div>
          </div>
        );
      })}
    </div>
  );
};

export const AccountDetailsModal: React.FC<AccountDetailsModalProps> = ({
  account,
  lang,
  onClose,
  onOpenKycReview,
  onToggleUserStatus,
}) => {
  const kycMeta = kycModeBadgeMeta(account.kyc_mode, lang);
  const appMeta = approvalBadgeMeta(account.approval_status, lang);

  return (
    <div className="fixed inset-0 bg-slate-950/75 z-50 flex items-center justify-center p-3 sm:p-4 backdrop-blur-xs">
      <div className="bg-white rounded-3xl max-w-4xl w-full max-h-[92vh] overflow-y-auto shadow-2xl border border-slate-200">
        {/* Header */}
        <div className="px-6 py-4 bg-slate-900 text-white flex items-center justify-between sticky top-0 z-10">
          <div className="flex items-center space-x-3 min-w-0">
            <div className="w-9 h-9 rounded-xl bg-emerald-600/20 border border-emerald-500/40 flex items-center justify-center shrink-0">
              {account.role === 'vendor' ? (
                <Store className="w-4 h-4 text-emerald-300" />
              ) : account.role === 'runner' ? (
                <Bike className="w-4 h-4 text-emerald-300" />
              ) : (
                <UserCheck className="w-4 h-4 text-emerald-300" />
              )}
            </div>
            <div className="min-w-0">
              <h3 className="text-sm font-black uppercase tracking-wide truncate">
                {account.full_name}
                {account.store_name ? ` — ${account.store_name}` : ''}
              </h3>
              <p className="text-[11px] text-slate-300 font-mono truncate">
                {account.role.toUpperCase()} • ID: {account.id}
              </p>
            </div>
          </div>
          <button
            onClick={onClose}
            className="text-slate-400 hover:text-white p-1.5 rounded-lg hover:bg-slate-800"
            aria-label="Close account details"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="p-5 sm:p-6 space-y-5 text-xs">
          {/* Separated Status Strip (NEVER conflates Active with KYC Verified) */}
          <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
            <div className="p-3 rounded-2xl bg-slate-50 border border-slate-200">
              <div className="text-[10px] font-bold text-slate-500 uppercase">
                {lang === 'hi' ? 'अकाउंट स्थिति' : 'Account Status'}
              </div>
              <div className="mt-1.5">
                <span
                  className={`inline-flex px-2.5 py-0.5 rounded-full text-[10px] font-extrabold ${
                    account.is_active
                      ? 'bg-emerald-100 text-emerald-800'
                      : 'bg-rose-100 text-rose-800'
                  }`}
                >
                  {account.account_status}
                </span>
              </div>
              <div className="text-[10px] text-slate-500 mt-1">
                {lang === 'hi' ? 'लॉगिन उपलब्धता' : 'Login availability only'}
              </div>
            </div>

            <div className="p-3 rounded-2xl bg-slate-50 border border-slate-200">
              <div className="text-[10px] font-bold text-slate-500 uppercase">
                {lang === 'hi' ? 'अनुमोदन स्थिति' : 'Approval Decision'}
              </div>
              <div className="mt-1.5">
                <span className={`inline-flex px-2.5 py-0.5 rounded-full text-[10px] font-extrabold ${appMeta.cls}`}>
                  {appMeta.label}
                </span>
              </div>
              {account.is_online !== null && account.is_online !== undefined && (
                <div className="text-[10px] text-slate-500 mt-1">
                  {account.is_online ? 'Online' : 'Offline'}
                </div>
              )}
            </div>

            <div className="p-3 rounded-2xl bg-slate-50 border border-slate-200">
              <div className="text-[10px] font-bold text-slate-500 uppercase">
                {lang === 'hi' ? 'KYC दस्तावेज़ स्थिति' : 'KYC Verification'}
              </div>
              <div className="mt-1.5">
                <span className={`inline-flex px-2 py-0.5 rounded text-[10px] font-extrabold ${kycMeta.cls}`}>
                  {kycMeta.label}
                </span>
              </div>
              <div className="text-[10px] text-slate-500 mt-1 truncate">
                {account.kyc_verification_method || 'NONE'}
              </div>
            </div>

            <div className="p-3 rounded-2xl bg-slate-50 border border-slate-200">
              <div className="text-[10px] font-bold text-slate-500 uppercase flex items-center gap-1">
                <CreditCard className="w-3 h-3" />
                {lang === 'hi' ? 'पेआउट खाता' : 'Payout Account'}
              </div>
              <div className="mt-1.5">
                <span
                  className={`inline-flex px-2 py-0.5 rounded text-[10px] font-extrabold ${
                    account.payout_verification_status === 'VERIFIED'
                      ? 'bg-emerald-100 text-emerald-800'
                      : 'bg-amber-100 text-amber-800'
                  }`}
                >
                  {account.payout_verification_status || 'NOT_CONFIGURED'}
                </span>
              </div>
              {account.payout_method && (
                <div className="text-[10px] text-slate-500 mt-1 uppercase">
                  {account.payout_method}
                  {account.payout_account_masked ? ` • ${account.payout_account_masked}` : ''}
                </div>
              )}
            </div>
          </div>

          {/* Core Profile Grid */}
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            <div className="p-4 rounded-2xl border border-slate-200 space-y-2.5">
              <div className="text-[11px] font-black uppercase text-slate-700 flex items-center gap-1.5">
                <Phone className="w-3.5 h-3.5 text-emerald-600" />
                {lang === 'hi' ? 'खाता जानकारी' : 'Account Information'}
              </div>
              <dl className="space-y-1.5">
                <div className="flex justify-between gap-2">
                  <dt className="text-slate-500">Full Name</dt>
                  <dd className="font-bold text-slate-900 text-right">{account.full_name}</dd>
                </div>
                <div className="flex justify-between gap-2">
                  <dt className="text-slate-500">Mobile Number</dt>
                  <dd className="font-mono font-bold text-slate-900">{account.phone}</dd>
                </div>
                <div className="flex justify-between gap-2">
                  <dt className="text-slate-500">Account ID</dt>
                  <dd className="font-mono text-[11px] text-slate-700 text-right break-all">{account.id}</dd>
                </div>
                {account.partner_id && (
                  <div className="flex justify-between gap-2">
                    <dt className="text-slate-500">{account.partner_type === 'VENDOR' ? 'Store ID' : 'Runner ID'}</dt>
                    <dd className="font-mono text-[11px] text-slate-700 text-right break-all">{account.partner_id}</dd>
                  </div>
                )}
                {account.store_name && (
                  <div className="flex justify-between gap-2">
                    <dt className="text-slate-500">Store Name</dt>
                    <dd className="font-bold text-slate-900 text-right">{account.store_name}</dd>
                  </div>
                )}
                {account.vehicle_type && (
                  <div className="flex justify-between gap-2">
                    <dt className="text-slate-500">Vehicle</dt>
                    <dd className="font-bold text-slate-900 text-right">
                      {account.vehicle_type}
                      {account.vehicle_number ? ` (${account.vehicle_number})` : ''}
                    </dd>
                  </div>
                )}
                <div className="flex justify-between gap-2">
                  <dt className="text-slate-500">Role</dt>
                  <dd className="font-extrabold uppercase text-slate-800">{account.role}</dd>
                </div>
                <div className="flex justify-between gap-2">
                  <dt className="text-slate-500 flex items-center gap-1">
                    <MapPin className="w-3 h-3" /> Location
                  </dt>
                  <dd className="font-medium text-slate-800 text-right max-w-[260px]">
                    {account.address || account.village || 'Not Provided'}
                  </dd>
                </div>
              </dl>
            </div>

            <div className="p-4 rounded-2xl border border-slate-200 space-y-2.5">
              <div className="text-[11px] font-black uppercase text-slate-700 flex items-center gap-1.5">
                <ShieldCheck className="w-3.5 h-3.5 text-emerald-600" />
                {lang === 'hi' ? 'सत्यापन और समयरेखा विवरण' : 'Verification Dates & Decision Info'}
              </div>
              <dl className="space-y-1.5">
                <div className="flex justify-between gap-2">
                  <dt className="text-slate-500">Registered Date</dt>
                  <dd className="font-semibold text-slate-800 text-right">{formatIstDateTime(account.registered_at)}</dd>
                </div>
                <div className="flex justify-between gap-2">
                  <dt className="text-slate-500">KYC Submitted</dt>
                  <dd className="font-semibold text-slate-800 text-right">{formatIstDateTime(account.kyc_submitted_at)}</dd>
                </div>
                <div className="flex justify-between gap-2">
                  <dt className="text-slate-500">UIDAI Digital Signature</dt>
                  <dd className="font-bold text-slate-800">
                    {account.digital_signature_verified ? 'Yes (Cryptographic QR)' : 'No (Manual Document Review)'}
                  </dd>
                </div>
                <div className="flex justify-between gap-2">
                  <dt className="text-slate-500">Documents Submitted</dt>
                  <dd className="font-bold text-slate-800">{account.documents_submitted ? 'Yes' : 'No'}</dd>
                </div>
                {account.verified_at && (
                  <div className="flex justify-between gap-2">
                    <dt className="text-slate-500">Verified / Approved At</dt>
                    <dd className="font-bold text-emerald-700 text-right">{formatIstDateTime(account.verified_at)}</dd>
                  </div>
                )}
                {(account.verified_by_name || account.verified_by_id) && (
                  <div className="flex justify-between gap-2">
                    <dt className="text-slate-500">Approved By</dt>
                    <dd className="font-bold text-slate-900 text-right">
                      {account.verified_by_name || account.verified_by_id}
                      {account.verified_by_role ? ` (${account.verified_by_role})` : ''}
                    </dd>
                  </div>
                )}
                {account.rejected_at && (
                  <div className="flex justify-between gap-2">
                    <dt className="text-slate-500">Rejected At</dt>
                    <dd className="font-bold text-rose-700 text-right">{formatIstDateTime(account.rejected_at)}</dd>
                  </div>
                )}
                {(account.rejected_by_name || account.rejected_by_id) && (
                  <div className="flex justify-between gap-2">
                    <dt className="text-slate-500">Rejected By</dt>
                    <dd className="font-bold text-slate-900 text-right">
                      {account.rejected_by_name || account.rejected_by_id}
                      {account.rejected_by_role ? ` (${account.rejected_by_role})` : ''}
                    </dd>
                  </div>
                )}
              </dl>
              {account.rejection_reason && (
                <div className="mt-2 p-2.5 rounded-xl bg-rose-50 border border-rose-200 text-rose-800 text-[11px]">
                  <strong>Rejection / Correction Reason:</strong> {account.rejection_reason}
                </div>
              )}
            </div>
          </div>

          {/* Permanent Append-Only Verification Activity History */}
          <div className="space-y-2.5">
            <div className="flex items-center justify-between">
              <h4 className="text-xs font-black uppercase tracking-wide text-slate-900 flex items-center gap-1.5">
                <FileText className="w-4 h-4 text-slate-600" />
                {lang === 'hi'
                  ? `सत्यापन एवं निर्णय इतिहास (${account.history.length})`
                  : `Permanent Verification & Activity History (${account.history.length})`}
              </h4>
              <span className="text-[10px] font-semibold text-slate-500">
                Append-only • Never overwritten
              </span>
            </div>
            <KycHistoryTimeline history={account.history} lang={lang} />
          </div>
        </div>

        {/* Footer Actions */}
        <div className="px-6 py-4 bg-slate-50 border-t border-slate-200 flex flex-wrap items-center justify-between gap-2 sticky bottom-0">
          <div className="flex flex-wrap items-center gap-2">
            {account.partner_id && account.partner_type && onOpenKycReview && (
              <button
                onClick={() => onOpenKycReview(account.partner_type!, account.partner_id!)}
                className="px-4 py-2 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-extrabold shadow-xs transition"
              >
                {lang === 'hi' ? 'KYC दस्तावेज़ देखें / निर्णय बदलें' : 'Open KYC Documents & Decision'}
              </button>
            )}
            {onToggleUserStatus && account.role !== 'admin' && account.role !== 'hub_manager' && (
              <button
                onClick={() => {
                  const next = !account.is_active;
                  if (
                    next ||
                    window.confirm(
                      lang === 'hi'
                        ? `क्या आप '${account.full_name}' का अकाउंट रोकना चाहते हैं?`
                        : `Suspend '${account.full_name}'? Login will be blocked immediately.`
                    )
                  ) {
                    void onToggleUserStatus(
                      account.id,
                      next,
                      next ? 'Administrative reactivation' : 'Administrative suspension'
                    );
                  }
                }}
                className={`px-3.5 py-2 rounded-xl text-xs font-bold border transition ${
                  account.is_active
                    ? 'bg-rose-50 hover:bg-rose-100 text-rose-700 border-rose-200'
                    : 'bg-emerald-50 hover:bg-emerald-100 text-emerald-700 border-emerald-200'
                }`}
              >
                {account.is_active
                  ? (lang === 'hi' ? 'अकाउंट रोकें' : 'Suspend Account')
                  : (lang === 'hi' ? 'अकाउंट चालू करें' : 'Reactivate Account')}
              </button>
            )}
          </div>
          <button
            onClick={onClose}
            className="px-4 py-2 rounded-xl text-xs font-bold text-slate-700 hover:bg-slate-200 transition"
          >
            {lang === 'hi' ? 'बंद करें' : 'Close'}
          </button>
        </div>
      </div>
    </div>
  );
};
