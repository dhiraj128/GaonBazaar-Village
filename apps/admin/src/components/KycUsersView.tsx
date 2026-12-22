import React, { useMemo, useState } from 'react';
import {
  ShieldCheck,
  CheckCircle,
  CheckCircle2,
  XCircle,
  Store,
  Bike,
  Users,
  Search,
  AlertCircle,
  UserCheck,
  X,
  CreditCard,
  FileCheck,
  MapPin,
  Eye,
  EyeOff,
  FileText,
  Clock,
} from 'lucide-react';
import type {
  AdminDataScope,
  AccountDetailRecord,
  KycApplicationRecord,
  KycApplicationsResponse,
  PendingKycApplicant,
  KycSideBySideDetail,
  DirectoryUser,
  CustomerItem,
  CustomerFraudProfile,
} from '../types';
import type { Language } from '../i18n';
import { translations } from '../i18n';
import { adminApi } from '../api';
import {
  AccountDetailsModal,
  KycHistoryTimeline,
  approvalBadgeMeta,
  formatIstDateTime,
  kycModeBadgeMeta,
} from './AccountDetailsModal';

interface KycUsersViewProps {
  pendingApplicants: PendingKycApplicant[];
  kycApplications?: KycApplicationsResponse | null;
  directoryUsers: DirectoryUser[];
  onOpenSideBySide: (type: 'vendor' | 'runner', id: string) => Promise<KycSideBySideDetail>;
  onApprove: (type: 'vendor' | 'runner', id: string, remarks?: string) => Promise<void>;
  onReject: (type: 'vendor' | 'runner', id: string, reason: string, remarks?: string) => Promise<void>;
  onRequestCorrection?: (type: 'vendor' | 'runner', id: string, reason: string, remarks?: string) => Promise<void>;
  onToggleUserStatus: (userId: string, isActive: boolean, reason?: string) => Promise<void>;
  lang?: Language;
  scope?: AdminDataScope;
}

type KycTab = 'pending' | 'approved' | 'rejected' | 'directory' | 'customers';

export const KycUsersView: React.FC<KycUsersViewProps> = ({
  pendingApplicants,
  kycApplications,
  directoryUsers,
  onOpenSideBySide,
  onApprove,
  onReject,
  onRequestCorrection,
  onToggleUserStatus,
  lang = 'en',
  scope = 'production',
}) => {
  const t = translations[lang];
  const [activeTab, setActiveTab] = useState<KycTab>('pending');

  // Shared filter/search/sort state for Pending, Verified/Approved, and Rejected tabs
  const [appSearch, setAppSearch] = useState('');
  const [appRoleFilter, setAppRoleFilter] = useState<'ALL' | 'VENDOR' | 'RUNNER'>('ALL');
  const [dateFrom, setDateFrom] = useState('');
  const [dateTo, setDateTo] = useState('');
  const [sortBy, setSortBy] = useState<'latest_registered' | 'latest_verified'>('latest_registered');

  // All Users directory filter/search/sort state
  const [directorySearch, setDirectorySearch] = useState('');
  const [directoryRoleFilter, setDirectoryRoleFilter] = useState<string>('ALL');
  const [directoryVerifyFilter, setDirectoryVerifyFilter] = useState<string>('ALL');
  const [directoryAccountFilter, setDirectoryAccountFilter] = useState<'ALL' | 'ACTIVE' | 'SUSPENDED'>('ALL');
  const [directorySort, setDirectorySort] = useState<'latest_registered' | 'latest_verified'>('latest_registered');

  // Dedicated Account Details Modal state
  const [accountDetail, setAccountDetail] = useState<AccountDetailRecord | null>(null);
  const [loadingAccountDetail, setLoadingAccountDetail] = useState(false);

  // Customer Fraud & Cancellation Restrictions State (preserved verbatim)
  const [customersList, setCustomersList] = useState<CustomerItem[]>([]);
  const [loadingCustomers, setLoadingCustomers] = useState(false);
  const [customerSearch, setCustomerSearch] = useState('');
  const [fraudFilter, setFraudFilter] = useState<'ALL' | 'WARNED' | 'COD_DISABLED' | 'RESTRICTED'>('ALL');
  const [fraudProfile, setFraudProfile] = useState<CustomerFraudProfile | null>(null);
  const [loadingFraudProfile, setLoadingFraudProfile] = useState(false);
  const [fraudActionBusy, setFraudActionBusy] = useState(false);
  const [overrideNote, setOverrideNote] = useState('');
  const [offenceReasonCode, setOffenceReasonCode] = useState('UNJUSTIFIED_POST_DISPATCH_REFUSAL');
  const [offenceOrderId, setOffenceOrderId] = useState('');

  // Side-by-side Review Modal State
  const [selectedDetail, setSelectedDetail] = useState<KycSideBySideDetail | null>(null);
  const [isLoadingDetail, setIsLoadingDetail] = useState(false);
  const [decisionRemarks, setDecisionRemarks] = useState('');
  const [showRejectModal, setShowRejectModal] = useState(false);
  const [rejectMode, setRejectMode] = useState<'REJECT' | 'CORRECTION'>('REJECT');
  const [rejectReason, setRejectReason] = useState(
    'Documents unclear. Please re-upload clear Aadhaar card and verified Bank Passbook.'
  );
  const [isActionSubmitting, setIsActionSubmitting] = useState(false);
  const [showFullAccount, setShowFullAccount] = useState(false);

  // Derive application list from unified API (falling back safely to pendingApplicants if API hasn't returned yet)
  const allApps: KycApplicationRecord[] = useMemo(() => {
    if (kycApplications?.items) return kycApplications.items;
    return pendingApplicants.map((p) => ({
      id: p.id,
      user_id: p.user_id || p.id,
      type: p.type,
      name: p.name,
      shop_name: p.shop_name,
      vehicle_type: p.vehicle_type,
      phone: p.phone,
      village: p.village,
      pincode: p.pincode,
      is_active: p.account_status !== 'SUSPENDED',
      is_approved: false,
      account_status: p.account_status || 'ACTIVE',
      approval_status: p.approval_status || 'PENDING',
      kyc_status: p.kyc_status || 'unverified',
      kyc_mode: p.kyc_mode || 'NOT_VERIFIED',
      status: p.status || 'Pending',
      rejection_reason: p.rejection_reason,
      created_at: p.created_at,
      registered_at: p.created_at,
      kyc_submitted_at: p.kyc_submitted_at,
    }));
  }, [kycApplications, pendingApplicants]);

  const tabCounts = useMemo(() => {
    if (kycApplications?.counts) {
      return {
        pending: kycApplications.counts.pending,
        approved: kycApplications.counts.approved,
        rejected: kycApplications.counts.rejected,
        allUsers: directoryUsers.length,
      };
    }
    return {
      pending: allApps.filter((a) => (a.approval_status === 'PENDING' || a.approval_status === 'CORRECTION_REQUESTED') && a.is_active).length,
      approved: allApps.filter((a) => a.approval_status === 'APPROVED').length,
      rejected: allApps.filter((a) => a.approval_status === 'REJECTED').length,
      allUsers: directoryUsers.length,
    };
  }, [kycApplications, allApps, directoryUsers.length]);

  const filterPartnerApps = (targetStatus: 'pending' | 'approved' | 'rejected') => {
    const q = appSearch.trim().toLowerCase();
    const list = allApps.filter((app) => {
      if (targetStatus === 'pending') {
        if (!((app.approval_status === 'PENDING' || app.approval_status === 'CORRECTION_REQUESTED') && app.is_active)) return false;
      } else if (targetStatus === 'approved') {
        if (app.approval_status !== 'APPROVED') return false;
      } else {
        if (app.approval_status !== 'REJECTED') return false;
      }
      if (appRoleFilter !== 'ALL' && app.type !== appRoleFilter) return false;
      if (q) {
        const hay = `${app.name} ${app.shop_name || ''} ${app.phone} ${app.id} ${app.user_id || ''} ${app.village || ''}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      const refDate = (app.verified_at || app.rejected_at || app.registered_at || app.created_at || '').slice(0, 10);
      if (dateFrom && refDate && refDate < dateFrom) return false;
      if (dateTo && refDate && refDate > dateTo) return false;
      return true;
    });

    return list.sort((a, b) => {
      const ka =
        sortBy === 'latest_verified'
          ? (a.verified_at || a.rejected_at || a.last_action_at || a.created_at || '')
          : (a.registered_at || a.created_at || '');
      const kb =
        sortBy === 'latest_verified'
          ? (b.verified_at || b.rejected_at || b.last_action_at || b.created_at || '')
          : (b.registered_at || b.created_at || '');
      return kb.localeCompare(ka);
    });
  };

  const pendingList = useMemo(() => filterPartnerApps('pending'), [allApps, appSearch, appRoleFilter, dateFrom, dateTo, sortBy]);
  const approvedList = useMemo(() => filterPartnerApps('approved'), [allApps, appSearch, appRoleFilter, dateFrom, dateTo, sortBy]);
  const rejectedList = useMemo(() => filterPartnerApps('rejected'), [allApps, appSearch, appRoleFilter, dateFrom, dateTo, sortBy]);

  const filteredDirectory = useMemo(() => {
    const q = directorySearch.trim().toLowerCase();
    const list = directoryUsers.filter((u) => {
      const matchesSearch =
        !q ||
        u.name.toLowerCase().includes(q) ||
        (u.store_name || '').toLowerCase().includes(q) ||
        u.phone.toLowerCase().includes(q) ||
        u.id.toLowerCase().includes(q) ||
        (u.partner_id || '').toLowerCase().includes(q);
      const matchesRole =
        directoryRoleFilter === 'ALL' || u.role.toLowerCase() === directoryRoleFilter.toLowerCase();
      const matchesAccount =
        directoryAccountFilter === 'ALL' ||
        (directoryAccountFilter === 'ACTIVE' ? u.is_active : !u.is_active);
      const matchesVerify =
        directoryVerifyFilter === 'ALL' ||
        (u.approval_status || '').toUpperCase() === directoryVerifyFilter ||
        (u.kyc_mode || '').toUpperCase() === directoryVerifyFilter;
      return matchesSearch && matchesRole && matchesAccount && matchesVerify;
    });
    return list.sort((a, b) => {
      const ka = directorySort === 'latest_verified' ? (a.verified_at || a.rejected_at || a.created_at || '') : (a.created_at || '');
      const kb = directorySort === 'latest_verified' ? (b.verified_at || b.rejected_at || b.created_at || '') : (b.created_at || '');
      return kb.localeCompare(ka);
    });
  }, [directoryUsers, directorySearch, directoryRoleFilter, directoryAccountFilter, directoryVerifyFilter, directorySort]);

  const loadCustomersFraudList = async () => {
    setLoadingCustomers(true);
    try {
      const list = await adminApi.getCustomers(scope);
      setCustomersList(Array.isArray(list) ? list : []);
    } finally {
      setLoadingCustomers(false);
    }
  };

  const openAccountDetails = async (userId: string) => {
    setLoadingAccountDetail(true);
    try {
      const detail = await adminApi.getAccountDetails(userId);
      setAccountDetail(detail);
    } catch (e: any) {
      alert(e?.message || 'Failed to load account details.');
    } finally {
      setLoadingAccountDetail(false);
    }
  };

  const openFraudProfileDrawer = async (userId: string) => {
    setLoadingFraudProfile(true);
    setOverrideNote('');
    setOffenceOrderId('');
    try {
      const data = await adminApi.getCustomerFraudProfile(userId);
      setFraudProfile(data);
    } catch (e: any) {
      alert(e?.message || 'Failed to load customer fraud profile');
    } finally {
      setLoadingFraudProfile(false);
    }
  };

  const handleFraudOverride = async (
    action: 'CLEAR_WARNINGS' | 'RESTORE_COD' | 'RESTORE_ALL' | 'DISABLE_COD' | 'TEMP_RESTRICT' | 'CONFIRM_PERMANENT_BAN'
  ) => {
    if (!fraudProfile) return;
    if (
      action === 'CONFIRM_PERMANENT_BAN' &&
      !window.confirm(`Confirm permanent ordering ban for ${fraudProfile.user.name || fraudProfile.user.phone}?`)
    ) {
      return;
    }
    setFraudActionBusy(true);
    try {
      const updated = await adminApi.overrideCustomerFraud(fraudProfile.user.id, {
        action,
        notes: overrideNote.trim() || undefined,
      });
      setFraudProfile(updated);
      setOverrideNote('');
      await loadCustomersFraudList();
    } catch (e: any) {
      alert(e?.message || 'Failed to apply override');
    } finally {
      setFraudActionBusy(false);
    }
  };

  const handleRecordVerifiedOffence = async () => {
    if (!fraudProfile) return;
    setFraudActionBusy(true);
    try {
      const updated = await adminApi.recordCustomerOffence(fraudProfile.user.id, {
        order_id: offenceOrderId.trim() || undefined,
        reason_code: offenceReasonCode,
        notes: overrideNote.trim() || undefined,
      });
      setFraudProfile(updated);
      setOverrideNote('');
      setOffenceOrderId('');
      await loadCustomersFraudList();
    } catch (e: any) {
      alert(e?.message || 'Failed to record offence');
    } finally {
      setFraudActionBusy(false);
    }
  };

  const handleReviewClick = async (type: 'VENDOR' | 'RUNNER', id: string) => {
    setShowFullAccount(false);
    setDecisionRemarks('');
    setIsLoadingDetail(true);
    try {
      const detail = await onOpenSideBySide(type.toLowerCase() as any, id);
      setSelectedDetail(detail);
    } catch {
      alert(lang === 'hi' ? 'आवेदक सत्यापन विवरण लोड करने में विफल।' : 'Failed to load applicant verification details.');
    } finally {
      setIsLoadingDetail(false);
    }
  };

  const handleApproveAction = async () => {
    if (!selectedDetail) return;
    setIsActionSubmitting(true);
    try {
      await onApprove(selectedDetail.applicant_type.toLowerCase() as any, selectedDetail.id, decisionRemarks.trim() || undefined);
      setSelectedDetail(null);
      setAccountDetail(null);
      setDecisionRemarks('');
    } catch (e: any) {
      alert(`${lang === 'hi' ? 'अनुमोदन त्रुटि' : 'Approval error'}: ${e.message || 'Operation failed'}`);
    } finally {
      setIsActionSubmitting(false);
    }
  };

  const handleRejectConfirm = async () => {
    if (!selectedDetail) return;
    setIsActionSubmitting(true);
    try {
      if (rejectMode === 'CORRECTION') {
        if (onRequestCorrection) {
          await onRequestCorrection(
            selectedDetail.applicant_type.toLowerCase() as any,
            selectedDetail.id,
            rejectReason,
            decisionRemarks.trim() || undefined
          );
        } else {
          await adminApi.requestKycCorrection(
            selectedDetail.applicant_type.toLowerCase() as any,
            selectedDetail.id,
            rejectReason,
            decisionRemarks.trim() || undefined
          );
        }
      } else {
        await onReject(
          selectedDetail.applicant_type.toLowerCase() as any,
          selectedDetail.id,
          rejectReason,
          decisionRemarks.trim() || undefined
        );
      }
      setShowRejectModal(false);
      setSelectedDetail(null);
      setAccountDetail(null);
      setDecisionRemarks('');
    } catch (e: any) {
      alert(`${lang === 'hi' ? 'त्रुटि' : 'Decision error'}: ${e.message || 'Operation failed'}`);
    } finally {
      setIsActionSubmitting(false);
    }
  };

  const renderApplicationsToolbar = (
    <div className="flex flex-wrap items-center gap-2">
      <div className="relative flex-1 sm:flex-none min-w-[200px]">
        <Search className="w-3.5 h-3.5 text-slate-400 absolute left-3 top-2.5" />
        <input
          type="text"
          value={appSearch}
          onChange={(e) => setAppSearch(e.target.value)}
          placeholder={lang === 'hi' ? 'नाम, मोबाइल या ID से खोजें...' : 'Search name, mobile, or ID...'}
          className="w-full text-xs pl-8 pr-3 py-2 bg-slate-50 border border-slate-200 rounded-lg outline-none focus:bg-white focus:border-emerald-500"
        />
      </div>
      <select
        value={appRoleFilter}
        onChange={(e) => setAppRoleFilter(e.target.value as any)}
        className="text-xs bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-2 font-bold outline-none"
      >
        <option value="ALL">{lang === 'hi' ? 'सभी रोल' : 'All Roles'}</option>
        <option value="VENDOR">{lang === 'hi' ? 'दुकानदार' : 'Vendors'}</option>
        <option value="RUNNER">{lang === 'hi' ? 'राइडर' : 'Runners'}</option>
      </select>
      <input
        type="date"
        value={dateFrom}
        onChange={(e) => setDateFrom(e.target.value)}
        aria-label="From date"
        className="text-xs bg-slate-50 border border-slate-200 rounded-lg px-2 py-1.5 outline-none"
      />
      <input
        type="date"
        value={dateTo}
        onChange={(e) => setDateTo(e.target.value)}
        aria-label="To date"
        className="text-xs bg-slate-50 border border-slate-200 rounded-lg px-2 py-1.5 outline-none"
      />
      <select
        value={sortBy}
        onChange={(e) => setSortBy(e.target.value as any)}
        className="text-xs bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-2 font-bold outline-none"
      >
        <option value="latest_registered">{lang === 'hi' ? 'नया पंजीकरण पहले' : 'Latest Registered'}</option>
        <option value="latest_verified">{lang === 'hi' ? 'ताज़ा सत्यापन पहले' : 'Latest Verified / Reviewed'}</option>
      </select>
      {(appSearch || appRoleFilter !== 'ALL' || dateFrom || dateTo) && (
        <button
          type="button"
          onClick={() => {
            setAppSearch('');
            setAppRoleFilter('ALL');
            setDateFrom('');
            setDateTo('');
          }}
          className="text-[11px] font-bold text-slate-600 hover:text-slate-900 px-2 py-1"
        >
          Clear
        </button>
      )}
    </div>
  );

  const renderApplicationsTable = (
    rows: KycApplicationRecord[],
    mode: 'pending' | 'approved' | 'rejected'
  ) => {
    if (rows.length === 0) {
      return (
        <div className="p-12 text-center text-slate-400 text-xs">
          {mode === 'approved' ? (
            <CheckCircle2 className="w-10 h-10 text-emerald-500 mx-auto mb-2 opacity-60" />
          ) : mode === 'rejected' ? (
            <XCircle className="w-10 h-10 text-slate-300 mx-auto mb-2" />
          ) : (
            <CheckCircle className="w-10 h-10 text-emerald-500 mx-auto mb-2 opacity-60" />
          )}
          <p className="font-bold text-slate-700 text-sm">
            {mode === 'pending'
              ? t.queueEmpty
              : mode === 'approved'
              ? (lang === 'hi' ? 'इस स्कोप में कोई स्वीकृत भागीदार नहीं मिला।' : 'No verified / approved accounts match the current filters.')
              : (lang === 'hi' ? 'कोई अस्वीकृत आवेदन नहीं है।' : 'No rejected applications found.')}
          </p>
          {mode === 'pending' && <p className="text-slate-500 mt-1">{t.queueEmptySub}</p>}
        </div>
      );
    }

    return (
      <div className="overflow-x-auto">
        <table className="w-full text-left text-xs">
          <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
            <tr>
              <th className="px-5 py-3">{t.applicantStore}</th>
              <th className="px-4 py-3">{t.applicantType}</th>
              <th className="px-4 py-3">{t.contactVillagePin}</th>
              <th className="px-4 py-3">{lang === 'hi' ? 'स्थिति (अलग-अलग)' : 'Approval / KYC / Account'}</th>
              <th className="px-4 py-3">
                {mode === 'approved'
                  ? (lang === 'hi' ? 'सत्यापन विवरण' : 'Verified By & Date')
                  : mode === 'rejected'
                  ? (lang === 'hi' ? 'अस्वीकृति कारण व दिनांक' : 'Rejection Reason & Reviewer')
                  : t.dateApplied}
              </th>
              <th className="px-5 py-3 text-right">{t.actions}</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-100 font-medium text-slate-700">
            {rows.map((app) => {
              const appMeta = approvalBadgeMeta(app.approval_status, lang);
              const kycMeta = kycModeBadgeMeta(app.kyc_mode, lang);
              return (
                <tr
                  key={app.id}
                  onClick={() => void openAccountDetails(app.user_id)}
                  className="hover:bg-slate-50/90 transition cursor-pointer"
                >
                  <td className="px-5 py-4">
                    <div className="font-bold text-slate-900">
                      {app.shop_name ? app.shop_name : app.name}
                    </div>
                    <div className="text-[11px] text-slate-600">
                      {app.shop_name ? app.name : (app.vehicle_type || 'Motorcycle')}
                      {app.vehicle_number ? ` • ${app.vehicle_number}` : ''}
                    </div>
                    <div className="text-[10px] font-mono text-slate-400 mt-0.5 truncate max-w-[180px]" title={app.id}>
                      ID: {app.id.slice(0, 12)}
                    </div>
                  </td>
                  <td className="px-4 py-4">
                    <span
                      className={`inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-[10px] font-bold ${
                        app.type === 'VENDOR'
                          ? 'bg-amber-100 text-amber-800'
                          : 'bg-blue-100 text-blue-800'
                      }`}
                    >
                      {app.type === 'VENDOR' ? <Store className="w-3 h-3" /> : <Bike className="w-3 h-3" />}
                      {app.type}
                    </span>
                  </td>
                  <td className="px-4 py-4">
                    <div className="font-mono font-semibold text-slate-900">{app.phone}</div>
                    <div className="text-[11px] text-slate-500 flex items-center gap-1 mt-0.5">
                      <MapPin className="w-3 h-3 text-slate-400 shrink-0" />
                      <span>
                        {app.village || 'Not Provided'}
                        {app.pincode ? ` (${app.pincode})` : ''}
                      </span>
                    </div>
                  </td>
                  <td className="px-4 py-4 space-y-1">
                    <div className="flex flex-wrap items-center gap-1">
                      <span className={`px-2 py-0.5 rounded-full text-[9px] font-extrabold uppercase ${appMeta.cls}`}>
                        {appMeta.label}
                      </span>
                      <span
                        className={`px-2 py-0.5 rounded-full text-[9px] font-bold ${
                          app.is_active ? 'bg-emerald-50 text-emerald-700 border border-emerald-200' : 'bg-rose-50 text-rose-700 border border-rose-200'
                        }`}
                      >
                        {app.account_status}
                      </span>
                    </div>
                    <div>
                      <span className={`inline-block px-1.5 py-0.5 rounded text-[9px] font-bold ${kycMeta.cls}`}>
                        {kycMeta.label}
                      </span>
                    </div>
                  </td>
                  <td className="px-4 py-4 text-[11px] text-slate-600 max-w-[260px]">
                    {mode === 'approved' ? (
                      <div className="space-y-0.5">
                        <div className="font-semibold text-emerald-800">
                          {formatIstDateTime(app.verified_at || app.last_action_at)}
                        </div>
                        <div className="text-[10px] text-slate-500">
                          By: {app.verified_by_name || app.verified_by_id || 'Admin'}
                          {app.verified_by_role ? ` (${app.verified_by_role})` : ''}
                        </div>
                      </div>
                    ) : mode === 'rejected' ? (
                      <div className="space-y-0.5">
                        <div className="text-rose-700 font-semibold line-clamp-2">
                          {app.rejection_reason || 'No reason recorded'}
                        </div>
                        <div className="text-[10px] text-slate-500">
                          {app.rejected_by_name || 'Admin'} • {formatIstDateTime(app.rejected_at || app.last_action_at)}
                        </div>
                      </div>
                    ) : (
                      <div className="space-y-0.5">
                        <div>{formatIstDateTime(app.kyc_submitted_at || app.created_at)}</div>
                        {app.approval_status === 'CORRECTION_REQUESTED' && app.rejection_reason && (
                          <div className="text-[10px] text-orange-700 line-clamp-1">
                            {app.rejection_reason}
                          </div>
                        )}
                      </div>
                    )}
                  </td>
                  <td className="px-5 py-4 text-right whitespace-nowrap space-x-1.5">
                    <button
                      type="button"
                      onClick={(e) => {
                        e.stopPropagation();
                        void openAccountDetails(app.user_id);
                      }}
                      className="px-2.5 py-1.5 bg-slate-100 hover:bg-slate-200 text-slate-800 rounded-lg font-bold text-[11px] transition"
                    >
                      {loadingAccountDetail ? '...' : (lang === 'hi' ? 'विवरण' : 'Account Details')}
                    </button>
                    <button
                      type="button"
                      onClick={(e) => {
                        e.stopPropagation();
                        void handleReviewClick(app.type, app.id);
                      }}
                      className="px-3 py-1.5 bg-slate-900 hover:bg-slate-800 text-white rounded-lg font-bold text-[11px] shadow-xs transition"
                    >
                      {mode === 'pending' ? t.reviewVerify : (lang === 'hi' ? 'दस्तावेज़ / बदलें' : 'KYC Review')}
                    </button>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    );
  };

  return (
    <div className="space-y-6">
      {/* Status-Based Navigation Tabs */}
      <div className="bg-white rounded-2xl p-2 border border-slate-200 shadow-xs overflow-x-auto">
        <div className="flex items-center gap-1.5 min-w-max">
          <button
            onClick={() => setActiveTab('pending')}
            className={`px-3.5 py-2 rounded-xl text-xs font-bold transition flex items-center space-x-2 ${
              activeTab === 'pending'
                ? 'bg-slate-900 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <Clock className="w-4 h-4 text-amber-400" />
            <span>{lang === 'hi' ? 'जाँच बाकी (Pending)' : 'Pending Verification'}</span>
            <span className={`px-1.5 py-0.5 rounded-full text-[10px] font-black ${tabCounts.pending > 0 ? 'bg-amber-500 text-white' : 'bg-slate-200 text-slate-600'}`}>
              {tabCounts.pending}
            </span>
          </button>

          <button
            onClick={() => setActiveTab('approved')}
            className={`px-3.5 py-2 rounded-xl text-xs font-bold transition flex items-center space-x-2 ${
              activeTab === 'approved'
                ? 'bg-slate-900 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <CheckCircle2 className="w-4 h-4 text-emerald-400" />
            <span>{lang === 'hi' ? 'सत्यापित / स्वीकृत' : 'Verified / Approved'}</span>
            <span className={`px-1.5 py-0.5 rounded-full text-[10px] font-black ${activeTab === 'approved' ? 'bg-emerald-600 text-white' : 'bg-emerald-100 text-emerald-800'}`}>
              {tabCounts.approved}
            </span>
          </button>

          <button
            onClick={() => setActiveTab('rejected')}
            className={`px-3.5 py-2 rounded-xl text-xs font-bold transition flex items-center space-x-2 ${
              activeTab === 'rejected'
                ? 'bg-slate-900 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <XCircle className="w-4 h-4 text-rose-400" />
            <span>{lang === 'hi' ? 'अस्वीकृत (Rejected)' : 'Rejected'}</span>
            <span className={`px-1.5 py-0.5 rounded-full text-[10px] font-black ${activeTab === 'rejected' ? 'bg-rose-600 text-white' : 'bg-rose-100 text-rose-800'}`}>
              {tabCounts.rejected}
            </span>
          </button>

          <button
            onClick={() => setActiveTab('directory')}
            className={`px-3.5 py-2 rounded-xl text-xs font-bold transition flex items-center space-x-2 ${
              activeTab === 'directory'
                ? 'bg-slate-900 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <Users className="w-4 h-4 text-blue-400" />
            <span>{lang === 'hi' ? 'सभी यूज़र्स' : 'All Users'}</span>
            <span className={`px-1.5 py-0.5 rounded-full text-[10px] font-black ${activeTab === 'directory' ? 'bg-slate-700 text-slate-100' : 'bg-slate-200 text-slate-700'}`}>
              {tabCounts.allUsers}
            </span>
          </button>

          <button
            onClick={() => {
              setActiveTab('customers');
              void loadCustomersFraudList();
            }}
            className={`px-3.5 py-2 rounded-xl text-xs font-bold transition flex items-center space-x-2 ${
              activeTab === 'customers'
                ? 'bg-slate-900 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <AlertCircle className="w-4 h-4 text-amber-400" />
            <span>{lang === 'hi' ? 'ग्राहक कैंसिलेशन व रोक' : 'Customer Strikes'}</span>
          </button>
        </div>
      </div>

      {/* TAB 1: Pending Verification */}
      {activeTab === 'pending' && (
        <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
          <div className="px-5 py-4 border-b border-slate-100 space-y-3">
            <div>
              <h2 className="text-sm font-extrabold text-slate-900">
                {lang === 'hi' ? 'लंबित KYC सत्यापन कतार' : 'Pending Verification Queue'}
              </h2>
              <p className="text-xs text-slate-500 mt-0.5">
                {lang === 'hi'
                  ? 'वे सभी दुकानदार और राइडर जिनके दस्तावेज़ जाँच या सुधार के लिए प्रतीक्षा कर रहे हैं।'
                  : 'All Vendor and Runner applications waiting for Admin verification or requested document correction.'}
              </p>
            </div>
            {renderApplicationsToolbar}
          </div>
          {renderApplicationsTable(pendingList, 'pending')}
        </div>
      )}

      {/* TAB 2: Verified / Approved */}
      {activeTab === 'approved' && (
        <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
          <div className="px-5 py-4 border-b border-slate-100 space-y-3">
            <div>
              <h2 className="text-sm font-extrabold text-slate-900">
                {lang === 'hi' ? 'सत्यापित और स्वीकृत पार्टनर' : 'Verified / Approved Partners'}
              </h2>
              <p className="text-xs text-slate-500 mt-0.5">
                {lang === 'hi'
                  ? 'एडमिन द्वारा स्वीकृत सभी दुकानदार और डिलीवरी पार्टनर, अनुमोदन तिथि व एडमिन रिकॉर्ड सहित।'
                  : 'Every approved Vendor and Runner account with separate Account Active, Approval, and KYC document statuses.'}
              </p>
            </div>
            {renderApplicationsToolbar}
          </div>
          {renderApplicationsTable(approvedList, 'approved')}
        </div>
      )}

      {/* TAB 3: Rejected */}
      {activeTab === 'rejected' && (
        <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
          <div className="px-5 py-4 border-b border-slate-100 space-y-3">
            <div>
              <h2 className="text-sm font-extrabold text-slate-900">
                {lang === 'hi' ? 'अस्वीकृत आवेदन और इतिहास' : 'Rejected Applications'}
              </h2>
              <p className="text-xs text-slate-500 mt-0.5">
                {lang === 'hi'
                  ? 'कारण, समीक्षक एडमिन और दिनांक सहित सुरक्षित अस्वीकृति इतिहास।'
                  : 'Complete list of rejected Vendor and Runner applications with rejection reason, reviewer, and full decision history.'}
              </p>
            </div>
            {renderApplicationsToolbar}
          </div>
          {renderApplicationsTable(rejectedList, 'rejected')}
        </div>
      )}

      {/* TAB 4: All Users Directory */}
      {activeTab === 'directory' && (
        <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
          <div className="p-5 border-b border-slate-100 space-y-3">
            <div>
              <h3 className="text-sm font-extrabold text-slate-900">
                {lang === 'hi' ? 'सभी यूज़र्स डायरेक्टरी' : 'All Users Directory'}
              </h3>
              <p className="text-xs text-slate-500 mt-0.5">
                {lang === 'hi'
                  ? 'अकाउंट स्थिति (Active/Suspended), अनुमोदन निर्णय और KYC दस्तावेज़ सत्यापन अलग-अलग दिखता है।'
                  : 'Account availability (ACTIVE/SUSPENDED) is tracked separately from KYC verification and Approval status.'}
              </p>
            </div>

            <div className="flex flex-wrap items-center gap-2">
              <div className="relative flex-1 sm:flex-none min-w-[210px]">
                <Search className="w-3.5 h-3.5 text-slate-400 absolute left-3 top-2.5" />
                <input
                  type="text"
                  value={directorySearch}
                  onChange={(e) => setDirectorySearch(e.target.value)}
                  placeholder={lang === 'hi' ? 'नाम, फ़ोन या अकाउंट ID...' : 'Search name, mobile, or account ID...'}
                  className="w-full text-xs pl-8 pr-3 py-2 bg-slate-50 border border-slate-200 rounded-lg outline-none focus:bg-white focus:border-emerald-500"
                />
              </div>

              <select
                value={directoryRoleFilter}
                onChange={(e) => setDirectoryRoleFilter(e.target.value)}
                className="text-xs bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-2 font-bold outline-none"
              >
                <option value="ALL">All Roles</option>
                <option value="vendor">Vendors</option>
                <option value="runner">Runners</option>
                <option value="customer">Customers</option>
                <option value="admin">Admin</option>
                <option value="hub_manager">Hub Manager</option>
              </select>

              <select
                value={directoryVerifyFilter}
                onChange={(e) => setDirectoryVerifyFilter(e.target.value)}
                className="text-xs bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-2 font-bold outline-none"
              >
                <option value="ALL">All Verification States</option>
                <option value="APPROVED">Approved</option>
                <option value="PENDING">Pending</option>
                <option value="CORRECTION_REQUESTED">Correction Requested</option>
                <option value="REJECTED">Rejected</option>
                <option value="MANUAL_KYC_VERIFIED">Manual KYC Verified</option>
                <option value="UIDAI_SIGNATURE_VERIFIED">UIDAI QR Verified</option>
                <option value="NOT_VERIFIED">Not Verified</option>
              </select>

              <select
                value={directoryAccountFilter}
                onChange={(e) => setDirectoryAccountFilter(e.target.value as any)}
                className="text-xs bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-2 font-bold outline-none"
              >
                <option value="ALL">Active & Suspended</option>
                <option value="ACTIVE">Account Active</option>
                <option value="SUSPENDED">Account Suspended</option>
              </select>

              <select
                value={directorySort}
                onChange={(e) => setDirectorySort(e.target.value as any)}
                className="text-xs bg-slate-50 border border-slate-200 rounded-lg px-2.5 py-2 font-bold outline-none"
              >
                <option value="latest_registered">Latest Registered</option>
                <option value="latest_verified">Latest Verified</option>
              </select>
            </div>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs">
              <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
                <tr>
                  <th className="px-5 py-3">{lang === 'hi' ? 'यूज़र' : 'User'}</th>
                  <th className="px-4 py-3">{lang === 'hi' ? 'रोल' : 'Role'}</th>
                  <th className="px-4 py-3">{lang === 'hi' ? 'अकाउंट स्थिति' : 'Account Status'}</th>
                  <th className="px-4 py-3">{lang === 'hi' ? 'अनुमोदन' : 'Approval'}</th>
                  <th className="px-4 py-3">{lang === 'hi' ? 'KYC दस्तावेज़' : 'KYC Status'}</th>
                  <th className="px-4 py-3">{lang === 'hi' ? 'पंजीकरण' : 'Registered'}</th>
                  <th className="px-5 py-3 text-right">{t.actions}</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 font-medium text-slate-700">
                {filteredDirectory.map((user) => {
                  const appMeta = approvalBadgeMeta(user.approval_status, lang);
                  const kycMeta = kycModeBadgeMeta(user.kyc_mode, lang);
                  return (
                    <tr
                      key={user.id}
                      onClick={() => void openAccountDetails(user.id)}
                      className="hover:bg-slate-50/90 transition cursor-pointer"
                    >
                      <td className="px-5 py-4">
                        <div className="font-bold text-slate-900">
                          {user.name}
                          {user.store_name ? (
                            <span className="text-[11px] font-semibold text-emerald-700"> • {user.store_name}</span>
                          ) : null}
                        </div>
                        <div className="text-[11px] font-mono text-slate-600">{user.phone}</div>
                        <div className="text-[10px] font-mono text-slate-400 truncate max-w-[190px]" title={user.id}>
                          {user.id}
                        </div>
                      </td>
                      <td className="px-4 py-4">
                        <span className="px-2 py-0.5 rounded text-[10px] font-extrabold uppercase bg-slate-100 text-slate-700">
                          {user.role}
                        </span>
                      </td>
                      <td className="px-4 py-4">
                        {user.is_active ? (
                          <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-emerald-100 text-emerald-800">
                            ACTIVE
                          </span>
                        ) : (
                          <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-rose-100 text-rose-800">
                            SUSPENDED
                          </span>
                        )}
                      </td>
                      <td className="px-4 py-4">
                        <span className={`px-2 py-0.5 rounded-full text-[10px] font-extrabold ${appMeta.cls}`}>
                          {appMeta.label}
                        </span>
                      </td>
                      <td className="px-4 py-4">
                        <span className={`inline-block px-1.5 py-0.5 rounded text-[10px] font-bold ${kycMeta.cls}`}>
                          {kycMeta.label}
                        </span>
                      </td>
                      <td className="px-4 py-4 text-[11px] text-slate-500 whitespace-nowrap">
                        {formatIstDateTime(user.created_at)}
                      </td>
                      <td className="px-5 py-4 text-right whitespace-nowrap space-x-1.5">
                        <button
                          type="button"
                          onClick={(e) => {
                            e.stopPropagation();
                            void openAccountDetails(user.id);
                          }}
                          className="px-2.5 py-1 text-[11px] font-bold bg-slate-100 hover:bg-slate-200 text-slate-800 rounded-lg transition"
                        >
                          {lang === 'hi' ? 'विवरण' : 'Account Details'}
                        </button>
                        {user.role?.toLowerCase() === 'customer' && (
                          <button
                            type="button"
                            onClick={(e) => {
                              e.stopPropagation();
                              void openFraudProfileDrawer(user.id);
                            }}
                            className="px-2.5 py-1 text-[11px] font-bold bg-amber-50 hover:bg-amber-100 text-amber-800 rounded-lg border border-amber-200 transition"
                          >
                            {lang === 'hi' ? 'स्ट्राइक/रोक' : 'Strikes & COD'}
                          </button>
                        )}
                        {user.role !== 'admin' && user.role !== 'hub_manager' && (
                          user.is_active ? (
                            <button
                              type="button"
                              onClick={(e) => {
                                e.stopPropagation();
                                if (window.confirm(lang === 'hi' ? `क्या आप '${user.name}' का अकाउंट रोकना चाहते हैं?` : `Suspend user '${user.name}' immediately?`)) {
                                  void onToggleUserStatus(user.id, false, 'Administrative suspension');
                                }
                              }}
                              className="px-2.5 py-1 text-[11px] font-bold bg-rose-50 hover:bg-rose-100 text-rose-700 rounded-lg border border-rose-200 transition"
                            >
                              {lang === 'hi' ? 'रोकें' : 'Suspend'}
                            </button>
                          ) : (
                            <button
                              type="button"
                              onClick={(e) => {
                                e.stopPropagation();
                                void onToggleUserStatus(user.id, true);
                              }}
                              className="px-2.5 py-1 text-[11px] font-bold bg-emerald-50 hover:bg-emerald-100 text-emerald-700 rounded-lg border border-emerald-200 transition"
                            >
                              {lang === 'hi' ? 'चालू करें' : 'Reactivate'}
                            </button>
                          )
                        )}
                      </td>
                    </tr>
                  );
                })}
                {filteredDirectory.length === 0 && (
                  <tr>
                    <td colSpan={7} className="px-6 py-10 text-center text-slate-400">
                      No users match the selected filters.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* TAB 5: Customer Fraud, Strikes & COD Restrictions Console */}
      {activeTab === 'customers' && (
        <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
          <div className="p-5 border-b border-slate-100 flex flex-col md:flex-row md:items-center justify-between gap-4">
            <div>
              <h3 className="text-sm font-extrabold text-slate-900">
                {lang === 'hi' ? 'ग्राहक कैंसिलेशन स्ट्राइक व फ्रॉड समीक्षा' : 'Customer Cancellation Strikes, COD & Ordering Restrictions'}
              </h3>
              <p className="text-xs text-slate-500 mt-0.5">
                {lang === 'hi'
                  ? '1st चेतावनी • 2nd COD बंद • 3rd अस्थायी रोक (स्थायी रोक सिर्फ सुपर एडमिन पुष्टि के बाद)'
                  : '1st consecutive warning • 2nd auto COD block • 3rd order pause for review (permanent ban requires Admin approval).'}
              </p>
            </div>
            <div className="flex flex-wrap items-center gap-2">
              <div className="relative">
                <Search className="w-4 h-4 text-slate-400 absolute left-3 top-2.5" />
                <input
                  type="text"
                  value={customerSearch}
                  onChange={(e) => setCustomerSearch(e.target.value)}
                  placeholder={lang === 'hi' ? 'नाम या फ़ोन खोजें...' : 'Search customer or phone...'}
                  className="text-xs pl-9 pr-3 py-2 bg-slate-50 border border-slate-200 rounded-lg outline-none focus:bg-white focus:border-emerald-500"
                />
              </div>
              <select
                value={fraudFilter}
                onChange={(e) => setFraudFilter(e.target.value as any)}
                className="text-xs bg-slate-50 border border-slate-200 rounded-lg px-3 py-2 font-bold outline-none"
              >
                <option value="ALL">All Customers ({customersList.length})</option>
                <option value="WARNED">Warned (Strike 1+)</option>
                <option value="COD_DISABLED">COD Disabled (Strike 2+)</option>
                <option value="RESTRICTED">Ordering Restricted (Strike 3+)</option>
              </select>
              <button
                type="button"
                onClick={() => void loadCustomersFraudList()}
                className="px-3 py-2 rounded-lg bg-slate-900 text-white text-xs font-bold"
              >
                {loadingCustomers ? 'Loading...' : 'Refresh'}
              </button>
            </div>
          </div>
          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs">
              <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
                <tr>
                  <th className="px-5 py-3">Customer</th>
                  <th className="px-5 py-3">Orders / Cancels</th>
                  <th className="px-5 py-3">Consecutive Strikes</th>
                  <th className="px-5 py-3">COD Access</th>
                  <th className="px-5 py-3">Ordering Status</th>
                  <th className="px-5 py-3 text-right">Review</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {customersList
                  .filter((c) => {
                    const mSearch =
                      (c.name || '').toLowerCase().includes(customerSearch.toLowerCase()) ||
                      (c.phone || '').includes(customerSearch);
                    if (!mSearch) return false;
                    if (fraudFilter === 'WARNED') return (c.consecutive_abusive_cancels || 0) >= 1;
                    if (fraudFilter === 'COD_DISABLED') return Boolean(c.cod_disabled);
                    if (fraudFilter === 'RESTRICTED') return Boolean(c.ordering_restricted);
                    return true;
                  })
                  .map((c) => (
                    <tr key={c.id} className="hover:bg-slate-50/80">
                      <td className="px-5 py-3.5">
                        <div className="font-bold text-slate-900">{c.name}</div>
                        <div className="text-[11px] text-slate-500 font-mono">{c.phone}</div>
                      </td>
                      <td className="px-5 py-3.5">
                        <span className="font-bold text-slate-800">{c.orders_count}</span>{' '}
                        <span className="text-[11px] text-slate-500">
                          ({c.delivered_orders_count ?? 0} delivered, {c.cancelled_orders_count ?? 0} cancelled)
                        </span>
                      </td>
                      <td className="px-5 py-3.5 font-extrabold">
                        <span
                          className={`px-2 py-0.5 rounded-full text-[11px] ${
                            (c.consecutive_abusive_cancels || 0) >= 3
                              ? 'bg-rose-100 text-rose-800'
                              : (c.consecutive_abusive_cancels || 0) >= 1
                              ? 'bg-amber-100 text-amber-800'
                              : 'bg-slate-100 text-slate-600'
                          }`}
                        >
                          {c.consecutive_abusive_cancels || 0} consecutive • {c.warnings_count || 0} total warnings
                        </span>
                      </td>
                      <td className="px-5 py-3.5">
                        {c.cod_disabled ? (
                          <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-rose-100 text-rose-800">COD DISABLED</span>
                        ) : (
                          <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-emerald-100 text-emerald-800">COD ACTIVE</span>
                        )}
                      </td>
                      <td className="px-5 py-3.5">
                        {c.ordering_restricted ? (
                          <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-rose-100 text-rose-800">
                            {c.ordering_restriction_type || 'RESTRICTED'}
                          </span>
                        ) : (
                          <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-emerald-100 text-emerald-800">NORMAL</span>
                        )}
                      </td>
                      <td className="px-5 py-3.5 text-right">
                        <button
                          type="button"
                          onClick={() => void openFraudProfileDrawer(c.id)}
                          className="px-3 py-1.5 rounded-lg bg-slate-900 text-white text-[11px] font-bold hover:bg-slate-800"
                        >
                          {loadingFraudProfile ? '...' : 'Review & Override'}
                        </button>
                      </td>
                    </tr>
                  ))}
                {customersList.length === 0 && (
                  <tr>
                    <td colSpan={6} className="px-5 py-10 text-center text-slate-400">
                      No customers found in this scope.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* Customer Fraud Profile & Override Modal */}
      {fraudProfile && (
        <div className="fixed inset-0 bg-slate-950/75 z-50 flex items-center justify-center p-4 backdrop-blur-xs">
          <div className="bg-white rounded-3xl max-w-3xl w-full max-h-[90vh] overflow-y-auto shadow-2xl border border-slate-200">
            <div className="px-6 py-4 bg-slate-900 text-white flex items-center justify-between sticky top-0 z-10">
              <div>
                <h3 className="text-sm font-black uppercase">
                  Customer Fraud & Cancellation Profile — {fraudProfile.user.name || fraudProfile.user.phone}
                </h3>
                <p className="text-[11px] text-slate-300 font-mono">
                  {fraudProfile.user.phone} • Consecutive Strikes: {fraudProfile.user.consecutive_abusive_cancels} • Restriction: {fraudProfile.user.ordering_restriction_type}
                </p>
              </div>
              <button onClick={() => setFraudProfile(null)} className="text-slate-400 hover:text-white p-1">
                <X className="w-5 h-5" />
              </button>
            </div>
            <div className="p-6 space-y-5 text-xs">
              <div className="grid grid-cols-2 sm:grid-cols-4 gap-3">
                <div className="p-3 rounded-xl bg-slate-50 border border-slate-200">
                  <span className="text-[10px] text-slate-500 uppercase font-bold block">Consecutive Strikes</span>
                  <span className="text-lg font-black text-slate-900">{fraudProfile.user.consecutive_abusive_cancels}</span>
                </div>
                <div className="p-3 rounded-xl bg-slate-50 border border-slate-200">
                  <span className="text-[10px] text-slate-500 uppercase font-bold block">COD Status</span>
                  <span className={`font-extrabold ${fraudProfile.user.cod_disabled ? 'text-rose-700' : 'text-emerald-700'}`}>
                    {fraudProfile.user.cod_disabled ? 'DISABLED' : 'ENABLED'}
                  </span>
                </div>
                <div className="p-3 rounded-xl bg-slate-50 border border-slate-200">
                  <span className="text-[10px] text-slate-500 uppercase font-bold block">Ordering Status</span>
                  <span className={`font-extrabold ${fraudProfile.user.ordering_restricted ? 'text-rose-700' : 'text-emerald-700'}`}>
                    {fraudProfile.user.ordering_restricted ? fraudProfile.user.ordering_restriction_type : 'NORMAL'}
                  </span>
                </div>
                <div className="p-3 rounded-xl bg-slate-50 border border-slate-200">
                  <span className="text-[10px] text-slate-500 uppercase font-bold block">Total Warnings</span>
                  <span className="text-lg font-black text-slate-900">{fraudProfile.user.warnings_count}</span>
                </div>
              </div>

              {(fraudProfile.user.cod_disabled_reason || fraudProfile.user.ordering_restriction_reason) && (
                <div className="p-3 rounded-xl bg-amber-50 border border-amber-200 text-amber-950 space-y-1">
                  {fraudProfile.user.cod_disabled_reason && <div><strong>COD Reason:</strong> {fraudProfile.user.cod_disabled_reason}</div>}
                  {fraudProfile.user.ordering_restriction_reason && <div><strong>Restriction Reason:</strong> {fraudProfile.user.ordering_restriction_reason}</div>}
                </div>
              )}

              <div className="p-4 rounded-2xl bg-slate-50 border border-slate-200 space-y-3">
                <div className="font-extrabold text-slate-900 uppercase text-[11px]">Super Admin Controls & Overrides</div>
                <input
                  type="text"
                  value={overrideNote}
                  onChange={(e) => setOverrideNote(e.target.value)}
                  placeholder="Admin review notes / audit justification..."
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 bg-white text-xs"
                />
                <div className="flex flex-wrap gap-2">
                  <button type="button" disabled={fraudActionBusy} onClick={() => void handleFraudOverride('CLEAR_WARNINGS')} className="px-3 py-1.5 rounded-lg bg-white border border-slate-300 text-slate-800 font-bold">
                    Clear Warnings
                  </button>
                  <button type="button" disabled={fraudActionBusy} onClick={() => void handleFraudOverride('RESTORE_COD')} className="px-3 py-1.5 rounded-lg bg-emerald-600 text-white font-bold">
                    Restore COD
                  </button>
                  <button type="button" disabled={fraudActionBusy} onClick={() => void handleFraudOverride('RESTORE_ALL')} className="px-3 py-1.5 rounded-lg bg-emerald-800 text-white font-bold">
                    Restore Full Account
                  </button>
                  <button type="button" disabled={fraudActionBusy} onClick={() => void handleFraudOverride('TEMP_RESTRICT')} className="px-3 py-1.5 rounded-lg bg-amber-600 text-white font-bold">
                    Temp Restrict New Orders
                  </button>
                  <button type="button" disabled={fraudActionBusy} onClick={() => void handleFraudOverride('CONFIRM_PERMANENT_BAN')} className="px-3 py-1.5 rounded-lg bg-rose-700 text-white font-bold">
                    Confirm Permanent Ban
                  </button>
                </div>

                <div className="pt-3 border-t border-slate-200 flex flex-wrap items-center gap-2">
                  <select
                    value={offenceReasonCode}
                    onChange={(e) => setOffenceReasonCode(e.target.value)}
                    className="px-2.5 py-1.5 rounded-lg border border-slate-300 bg-white text-xs font-semibold"
                  >
                    <option value="UNJUSTIFIED_POST_DISPATCH_REFUSAL">Unjustified Post-Dispatch Refusal</option>
                    <option value="FAKE_ORDER_ABUSIVE_CANCEL">Fake Order / Abusive Cancellation</option>
                    <option value="FALSE_COMPLAINT_ABUSE">Verified False Complaint / Abuse</option>
                  </select>
                  <input
                    type="text"
                    value={offenceOrderId}
                    onChange={(e) => setOffenceOrderId(e.target.value)}
                    placeholder="Order ID (optional)"
                    className="px-2.5 py-1.5 rounded-lg border border-slate-300 bg-white text-xs font-mono"
                  />
                  <button type="button" disabled={fraudActionBusy} onClick={() => void handleRecordVerifiedOffence()} className="px-3 py-1.5 rounded-lg bg-slate-900 text-white font-bold">
                    Record Verified Strike
                  </button>
                </div>
              </div>

              <div className="space-y-2">
                <div className="font-extrabold text-slate-900 uppercase text-[11px]">
                  Strike, Exemption & Override Timeline ({fraudProfile.logs.length})
                </div>
                {fraudProfile.logs.length === 0 ? (
                  <p className="text-slate-400">No strike or cancellation abuse events recorded.</p>
                ) : (
                  <div className="space-y-1.5 max-h-56 overflow-y-auto">
                    {fraudProfile.logs.map((lg) => (
                      <div key={lg.id} className="p-2.5 rounded-xl border border-slate-200 bg-slate-50 flex justify-between gap-2">
                        <div>
                          <div className="font-bold text-slate-900">
                            {lg.event_type} {lg.order_id ? `• Order #${lg.order_id.slice(0, 8)}` : ''}
                          </div>
                          <div className="text-[11px] text-slate-600">{lg.notes || lg.reason_code || lg.genuine_exemption_reason}</div>
                        </div>
                        <div className="text-right text-[10px] text-slate-500 shrink-0">
                          <div>Count: {lg.consecutive_count_after}</div>
                          <div>{lg.created_at ? new Date(lg.created_at).toLocaleDateString() : ''}</div>
                        </div>
                      </div>
                    ))}
                  </div>
                )}
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Dedicated Account Details Modal */}
      {accountDetail && (
        <AccountDetailsModal
          account={accountDetail}
          lang={lang}
          onClose={() => setAccountDetail(null)}
          onOpenKycReview={(type, partnerId) => {
            void handleReviewClick(type, partnerId);
          }}
          onToggleUserStatus={async (uid, next, reason) => {
            await onToggleUserStatus(uid, next, reason);
            await openAccountDetails(uid);
          }}
        />
      )}

      {/* Side-by-Side Review & Verification Modal */}
      {selectedDetail && (
        <div className="fixed inset-0 bg-slate-950/75 z-50 flex items-center justify-center p-4 backdrop-blur-xs">
          <div className="bg-white rounded-3xl max-w-4xl w-full max-h-[92vh] overflow-y-auto shadow-2xl border border-slate-200">
            <div className="px-6 py-4 bg-slate-900 text-white flex items-center justify-between sticky top-0 z-10">
              <div className="flex items-center space-x-2.5">
                <ShieldCheck className="w-5 h-5 text-emerald-400" />
                <div>
                  <h3 className="text-sm font-black uppercase tracking-wide">
                    {lang === 'hi' ? 'KYC जाँच और निर्णय' : 'KYC Verification & Side-by-Side Review'}
                  </h3>
                  <span className="text-[10px] text-emerald-300 font-bold uppercase">
                    {selectedDetail.applicant_type} • #{selectedDetail.id.slice(0, 8)} • Approval: {selectedDetail.approval_status || (selectedDetail.is_approved ? 'APPROVED' : 'PENDING')}
                  </span>
                </div>
              </div>
              <button onClick={() => setSelectedDetail(null)} className="text-slate-400 hover:text-white p-1">
                <X className="w-5 h-5" />
              </button>
            </div>

            <div className="p-6 space-y-6">
              <div className="grid grid-cols-1 md:grid-cols-2 gap-6 divide-y md:divide-y-0 md:divide-x divide-slate-200">
                {/* LEFT: User-Submitted Details */}
                <div className="space-y-4">
                  <div className="flex items-center space-x-2 pb-2 border-b border-slate-100">
                    <UserCheck className="w-4 h-4 text-slate-500" />
                    <h4 className="text-xs font-black text-slate-800 uppercase tracking-wider">
                      {lang === 'hi' ? 'आवेदक की भरी हुई जानकारी' : 'User-Submitted Details'}
                    </h4>
                  </div>

                  <div className="space-y-3 text-xs">
                    <div>
                      <span className="text-[10px] text-slate-400 uppercase font-bold block">Applicant Full Name</span>
                      <span className="font-bold text-slate-900 text-sm">{selectedDetail.user_submitted.name}</span>
                    </div>

                    {selectedDetail.user_submitted.shop_name && (
                      <div>
                        <span className="text-[10px] text-slate-400 uppercase font-bold block">Shop Name & Category</span>
                        <span className="font-bold text-slate-800">
                          {selectedDetail.user_submitted.shop_name} ({selectedDetail.user_submitted.category || 'Kirana'})
                        </span>
                      </div>
                    )}

                    {selectedDetail.user_submitted.vehicle_type && (
                      <div>
                        <span className="text-[10px] text-slate-400 uppercase font-bold block">Vehicle Type & Registration</span>
                        <span className="font-bold text-slate-800">
                          {selectedDetail.user_submitted.vehicle_type} — {selectedDetail.user_submitted.vehicle_number || 'Not Provided'}
                        </span>
                      </div>
                    )}

                    <div className="grid grid-cols-2 gap-2">
                      <div>
                        <span className="text-[10px] text-slate-400 uppercase font-bold block">Contact Phone</span>
                        <span className="font-bold text-slate-800 font-mono">{selectedDetail.user_submitted.phone}</span>
                      </div>
                      <div>
                        <span className="text-[10px] text-slate-400 uppercase font-bold block">Village & Pin</span>
                        <span className="font-bold text-slate-800">
                          {selectedDetail.user_submitted.village}{selectedDetail.user_submitted.pincode ? ` (${selectedDetail.user_submitted.pincode})` : ''}
                        </span>
                      </div>
                    </div>

                    <div className="bg-slate-50 p-3 rounded-xl border border-slate-200 space-y-2">
                      <div className="flex items-center justify-between">
                        <span className="text-[10px] font-black uppercase text-slate-500 flex items-center gap-1">
                          <CreditCard className="w-3.5 h-3.5 text-slate-500" /> Payout Account Details
                        </span>
                        <span className="text-[10px] font-semibold text-slate-600 bg-slate-200/70 px-2 py-0.5 rounded">
                          {selectedDetail.user_submitted.payment_method === 'UPI' ? 'UPI' : 'Bank Account'}
                        </span>
                      </div>

                      <div className="space-y-1.5 text-xs">
                        <div className="flex justify-between items-center text-slate-600">
                          <span>Account Holder:</span>
                          <span className="font-bold text-slate-800">
                            {selectedDetail.user_submitted.account_holder_name || selectedDetail.user_submitted.name}
                          </span>
                        </div>

                        {selectedDetail.user_submitted.bank_account_number && selectedDetail.user_submitted.bank_account_number !== 'NOT_CONFIGURED' && (
                          <>
                            <div className="flex justify-between items-center">
                              <span className="text-slate-600">Account No:</span>
                              <div className="flex items-center gap-1.5">
                                <span className="font-mono font-bold text-slate-900">
                                  {showFullAccount
                                    ? selectedDetail.user_submitted.bank_account_number
                                    : (selectedDetail.user_submitted.bank_account_number_masked ||
                                       ('•••• •••• ' + selectedDetail.user_submitted.bank_account_number.slice(-4)))}
                                </span>
                                <button
                                  type="button"
                                  onClick={() => setShowFullAccount(!showFullAccount)}
                                  className="p-1 hover:bg-slate-200 text-slate-600 rounded transition"
                                >
                                  {showFullAccount ? <EyeOff className="w-3.5 h-3.5" /> : <Eye className="w-3.5 h-3.5" />}
                                </button>
                              </div>
                            </div>
                            <div className="flex justify-between items-center text-slate-600">
                              <span>IFSC:</span>
                              <span className="font-mono font-bold text-slate-800">{selectedDetail.user_submitted.bank_ifsc}</span>
                            </div>
                          </>
                        )}

                        {selectedDetail.user_submitted.upi_id && selectedDetail.user_submitted.upi_id !== 'NOT_CONFIGURED' && (
                          <div className="flex justify-between items-center text-slate-600">
                            <span>UPI ID:</span>
                            <span className="font-mono font-bold text-slate-900">{selectedDetail.user_submitted.upi_id}</span>
                          </div>
                        )}
                      </div>
                    </div>

                    <div>
                      <span className="text-[10px] text-slate-400 uppercase font-bold block mb-2">
                        Applicant Photos & Documents
                      </span>
                      <div className="grid grid-cols-2 gap-2">
                        {selectedDetail.user_submitted.aadhaar_front_url && (
                          <div>
                            <img src={selectedDetail.user_submitted.aadhaar_front_url} alt="Aadhaar Front" className="w-full h-28 object-cover rounded-lg border border-slate-200" />
                            <span className="text-[9px] text-slate-500 font-semibold block text-center mt-1">Aadhaar Card (Front)</span>
                          </div>
                        )}
                        {selectedDetail.user_submitted.aadhaar_back_url && (
                          <div>
                            <img src={selectedDetail.user_submitted.aadhaar_back_url} alt="Aadhaar Back" className="w-full h-28 object-cover rounded-lg border border-slate-200" />
                            <span className="text-[9px] text-slate-500 font-semibold block text-center mt-1">Aadhaar Card (Back)</span>
                          </div>
                        )}
                        {selectedDetail.user_submitted.selfie_url && (
                          <div>
                            <img src={selectedDetail.user_submitted.selfie_url} alt="Applicant Selfie" className="w-full h-24 object-cover rounded-lg border border-slate-200" />
                            <span className="text-[9px] text-slate-500 font-semibold block text-center mt-1">Applicant Photo</span>
                          </div>
                        )}
                        {selectedDetail.user_submitted.shop_photo_url && (
                          <div>
                            <img src={selectedDetail.user_submitted.shop_photo_url} alt="Shop Banner" className="w-full h-24 object-cover rounded-lg border border-slate-200" />
                            <span className="text-[9px] text-slate-500 font-semibold block text-center mt-1">Store Front Signage</span>
                          </div>
                        )}
                      </div>
                    </div>
                  </div>
                </div>

                {/* RIGHT: System Verification Records */}
                <div className="space-y-4 md:pl-6 pt-4 md:pt-0">
                  <div className="flex items-center space-x-2 pb-2 border-b border-slate-100">
                    <FileCheck className="w-4 h-4 text-emerald-600" />
                    <h4 className="text-xs font-black text-slate-800 uppercase tracking-wider">
                      System Verification Records
                    </h4>
                  </div>

                  {/* Payout Verification */}
                  <div className="bg-amber-50/70 p-3.5 rounded-xl border border-amber-200 space-y-2">
                    <div className="flex items-center justify-between">
                      <span className="text-xs font-bold text-amber-950">Payout Account Verification</span>
                      <span
                        className={`px-2 py-0.5 rounded text-[10px] font-black uppercase text-white ${
                          selectedDetail.api_verified.payout_verification?.verification_status === 'VERIFIED' ||
                          selectedDetail.user_submitted.is_payout_verified
                            ? 'bg-emerald-600'
                            : 'bg-amber-500'
                        }`}
                      >
                        {selectedDetail.api_verified.payout_verification?.verification_status || 'PENDING_VERIFICATION'}
                      </span>
                    </div>
                    <div className="space-y-1.5 text-xs">
                      <div className="flex items-center justify-between">
                        <span className="text-slate-600">Verified Beneficiary:</span>
                        <strong className="text-amber-950 font-medium">
                          {selectedDetail.api_verified.payout_verification?.verified_beneficiary_name || 'Not Verified — Pending Verification'}
                        </strong>
                      </div>
                      {selectedDetail.applicant_type === 'VENDOR' && (
                        <div className="flex flex-wrap gap-2 pt-1.5">
                          <button
                            type="button"
                            disabled={isActionSubmitting}
                            onClick={async () => {
                              setIsActionSubmitting(true);
                              try {
                                await adminApi.verifyVendorDetails(selectedDetail.id, { verify_payout: true });
                                const refreshed = await onOpenSideBySide('vendor', selectedDetail.id);
                                setSelectedDetail(refreshed);
                              } catch (err: any) {
                                alert(err.message || 'Payout verification sync failed');
                              } finally {
                                setIsActionSubmitting(false);
                              }
                            }}
                            className="px-2.5 py-1 rounded-lg bg-emerald-600 hover:bg-emerald-700 text-white text-[11px] font-bold"
                          >
                            Mark Payout Verified
                          </button>
                          {selectedDetail.user_submitted.gst_number && (
                            <button
                              type="button"
                              disabled={isActionSubmitting}
                              onClick={async () => {
                                setIsActionSubmitting(true);
                                try {
                                  await adminApi.verifyVendorDetails(selectedDetail.id, { verify_gst: true, gst_status: 'VERIFIED' });
                                  const refreshed = await onOpenSideBySide('vendor', selectedDetail.id);
                                  setSelectedDetail(refreshed);
                                } catch (err: any) {
                                  alert(err.message || 'GST verification failed');
                                } finally {
                                  setIsActionSubmitting(false);
                                }
                              }}
                              className="px-2.5 py-1 rounded-lg bg-indigo-600 hover:bg-indigo-700 text-white text-[11px] font-bold"
                            >
                              Verify GSTIN
                            </button>
                          )}
                        </div>
                      )}
                    </div>
                  </div>

                  {/* Truthful Aadhaar & Age Eligibility Verification */}
                  {(() => {
                    const aadhaarInfo = selectedDetail.api_verified.aadhaar_liveness;
                    const isUidaiVerified = Boolean(aadhaarInfo?.digital_signature_verified);
                    const isManualVerified = !isUidaiVerified && aadhaarInfo?.aadhaar_uidai_status === 'MANUAL_KYC_ADMIN_VERIFIED';
                    const isManualDoc = !isUidaiVerified && aadhaarInfo?.aadhaar_uidai_status === 'MANUAL_DOCUMENT_SUBMITTED';
                    return (
                      <div
                        className={`p-3.5 rounded-xl border space-y-2 ${
                          isUidaiVerified || isManualVerified
                            ? 'bg-emerald-50/70 border-emerald-200'
                            : isManualDoc
                            ? 'bg-amber-50/70 border-amber-200'
                            : 'bg-rose-50/70 border-rose-200'
                        }`}
                      >
                        <div className="flex items-center justify-between gap-2">
                          <span className="text-xs font-bold text-slate-900">Aadhaar & Age Verification</span>
                          <span
                            className={`px-2 py-0.5 rounded text-[10px] font-black uppercase text-white ${
                              isUidaiVerified
                                ? 'bg-emerald-600'
                                : isManualVerified
                                ? 'bg-teal-600'
                                : isManualDoc
                                ? 'bg-amber-600'
                                : 'bg-rose-600'
                            }`}
                          >
                            {isUidaiVerified
                              ? 'UIDAI VERIFIED'
                              : isManualVerified
                              ? 'MANUAL KYC VERIFIED'
                              : isManualDoc
                              ? 'MANUAL REVIEW'
                              : aadhaarInfo?.aadhaar_uidai_status || 'NOT VERIFIED'}
                          </span>
                        </div>
                        <div className="space-y-1 text-xs">
                          <div className="flex items-center justify-between">
                            <span className="text-slate-600">Method:</span>
                            <span className="font-bold text-slate-900">{aadhaarInfo?.verification_method || 'NONE'}</span>
                          </div>
                          <div className="flex items-center justify-between">
                            <span className="text-slate-600">UIDAI Digital Signature:</span>
                            <span className={`font-bold ${isUidaiVerified ? 'text-emerald-700' : 'text-amber-800'}`}>
                              {isUidaiVerified ? 'Verified' : 'No (Manual Review)'}
                            </span>
                          </div>
                          <div className="flex items-center justify-between">
                            <span className="text-slate-600">DOB / 18+ Check:</span>
                            <span className="font-bold text-slate-900">
                              {aadhaarInfo?.dob || selectedDetail.user_submitted.dob || '—'}
                              {aadhaarInfo?.age_18_plus ? ' (18+ Eligible)' : ' (Review Required)'}
                            </span>
                          </div>
                        </div>
                      </div>
                    );
                  })()}

                  {/* Optional remarks for audit log */}
                  <div className="space-y-1.5">
                    <label className="text-[10px] font-bold uppercase text-slate-500 block">
                      Admin Decision Remarks (Saved Permanently in Audit History)
                    </label>
                    <input
                      type="text"
                      value={decisionRemarks}
                      onChange={(e) => setDecisionRemarks(e.target.value)}
                      placeholder="Optional remarks about document check or status change..."
                      className="w-full px-3 py-2 text-xs rounded-xl border border-slate-300 bg-white outline-none focus:border-emerald-500"
                    />
                  </div>
                </div>
              </div>

              {/* Permanent Verification History inside Review Modal */}
              <div className="pt-4 border-t border-slate-200 space-y-2.5">
                <h4 className="text-xs font-black uppercase tracking-wide text-slate-800 flex items-center gap-1.5">
                  <FileText className="w-4 h-4 text-slate-500" />
                  Verification Activity History ({selectedDetail.verification_history?.length || 0})
                </h4>
                <KycHistoryTimeline history={selectedDetail.verification_history || []} lang={lang} />
              </div>
            </div>

            {/* Footer Action Buttons */}
            <div className="px-6 py-4 bg-slate-50 border-t border-slate-200 flex flex-col sm:flex-row gap-2 sm:items-center sm:justify-between sticky bottom-0">
              <div className="flex flex-wrap gap-2">
                <button
                  onClick={() => {
                    setRejectMode('REJECT');
                    setRejectReason('Documents unclear. Please re-upload clear Aadhaar card and verified Bank Passbook.');
                    setShowRejectModal(true);
                  }}
                  disabled={isActionSubmitting}
                  className="min-h-[40px] px-4 py-2 bg-rose-50 hover:bg-rose-100 text-rose-700 font-bold text-xs rounded-xl border border-rose-300 transition flex items-center gap-1.5"
                >
                  <XCircle className="w-4 h-4" />
                  <span>{t.rejectApplication}</span>
                </button>
                <button
                  onClick={() => {
                    setRejectMode('CORRECTION');
                    setRejectReason('Please re-upload a clearer front and back photo of your KYC documents.');
                    setShowRejectModal(true);
                  }}
                  disabled={isActionSubmitting}
                  className="min-h-[40px] px-4 py-2 bg-orange-50 hover:bg-orange-100 text-orange-800 font-bold text-xs rounded-xl border border-orange-300 transition flex items-center gap-1.5"
                >
                  <AlertCircle className="w-4 h-4" />
                  <span>{lang === 'hi' ? 'दस्तावेज़ सुधार माँगें' : 'Request Correction'}</span>
                </button>
              </div>

              <div className="flex items-center gap-2">
                <button
                  onClick={() => setSelectedDetail(null)}
                  className="min-h-[40px] px-4 py-2 text-slate-600 hover:text-slate-900 text-xs font-semibold"
                >
                  {t.cancel}
                </button>
                <button
                  onClick={() => void handleApproveAction()}
                  disabled={isActionSubmitting}
                  className="min-h-[40px] px-5 py-2 bg-emerald-600 hover:bg-emerald-700 text-white font-extrabold text-xs rounded-xl shadow-md transition flex items-center gap-2"
                >
                  <CheckCircle className="w-4 h-4" />
                  <span>
                    {selectedDetail.approval_status === 'APPROVED'
                      ? 'Re-Confirm Approval'
                      : t.approveAndActivate}
                  </span>
                </button>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Rejection / Document Correction Reason Modal */}
      {showRejectModal && (
        <div className="fixed inset-0 bg-slate-950/80 z-60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-4 shadow-2xl border border-slate-200">
            <h4 className="text-sm font-black text-slate-900">
              {rejectMode === 'CORRECTION'
                ? (lang === 'hi' ? 'दस्तावेज़ सुधार अनुरोध' : 'Request Document Correction')
                : t.rejectApplication}
            </h4>
            <p className="text-xs text-slate-600">
              {rejectMode === 'CORRECTION'
                ? 'Describe which document needs to be corrected or re-uploaded. This will be saved in permanent verification history.'
                : t.rejectReasonPrompt}
            </p>
            <textarea
              value={rejectReason}
              onChange={(e) => setRejectReason(e.target.value)}
              rows={3}
              className="w-full text-xs p-3 border border-slate-300 rounded-xl outline-none focus:border-rose-500"
            />
            <div className="flex items-center justify-end space-x-2 pt-2">
              <button
                onClick={() => setShowRejectModal(false)}
                className="px-3 py-1.5 text-xs text-slate-600 font-semibold"
              >
                {t.cancel}
              </button>
              <button
                onClick={() => void handleRejectConfirm()}
                disabled={isActionSubmitting}
                className={`px-4 py-1.5 text-white font-bold text-xs rounded-lg shadow-xs ${
                  rejectMode === 'CORRECTION'
                    ? 'bg-orange-500 hover:bg-orange-600'
                    : 'bg-rose-600 hover:bg-rose-700'
                }`}
              >
                {rejectMode === 'CORRECTION' ? 'Send Correction Request' : t.confirmRejection}
              </button>
            </div>
          </div>
        </div>
      )}

      {isLoadingDetail && (
        <div className="fixed bottom-5 right-5 z-50 px-4 py-2.5 rounded-xl bg-slate-900 text-white text-xs font-bold shadow-lg">
          Loading KYC documents...
        </div>
      )}
    </div>
  );
};
