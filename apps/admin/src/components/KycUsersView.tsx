import React, { useState } from 'react';
import {
  ShieldCheck,
  CheckCircle,
  XCircle,
  Store,
  Bike,
  Users,
  Search,
  ExternalLink,
  Ban,
  Unlock,
  AlertCircle,
  Building,
  UserCheck,
  Check,
  X,
  CreditCard,
  FileCheck,
  MapPin,
  Phone,
  Eye,
  EyeOff,
} from 'lucide-react';
import type {
  AdminDataScope,
  PendingKycApplicant,
  KycSideBySideDetail,
  DirectoryUser,
  CustomerItem,
  CustomerFraudProfile,
} from '../types';
import type { Language } from '../i18n';
import { translations } from '../i18n';
import { adminApi } from '../api';

interface KycUsersViewProps {
  pendingApplicants: PendingKycApplicant[];
  directoryUsers: DirectoryUser[];
  onOpenSideBySide: (type: 'vendor' | 'runner', id: string) => Promise<KycSideBySideDetail>;
  onApprove: (type: 'vendor' | 'runner', id: string) => Promise<void>;
  onReject: (type: 'vendor' | 'runner', id: string, reason: string) => Promise<void>;
  onToggleUserStatus: (userId: string, isActive: boolean, reason?: string) => Promise<void>;
  lang?: Language;
  scope?: AdminDataScope;
}

export const KycUsersView: React.FC<KycUsersViewProps> = ({
  pendingApplicants,
  directoryUsers,
  onOpenSideBySide,
  onApprove,
  onReject,
  onToggleUserStatus,
  lang = 'en',
  scope = 'production',
}) => {
  const t = translations[lang];
  const [activeTab, setActiveTab] = useState<'pending' | 'directory' | 'customers'>('pending');
  const [applicantFilter, setApplicantFilter] = useState<'ALL' | 'VENDOR' | 'RUNNER'>('ALL');
  const [directorySearch, setDirectorySearch] = useState('');
  const [directoryRoleFilter, setDirectoryRoleFilter] = useState<string>('ALL');

  // Customer Fraud & Cancellation Restrictions State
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

  const loadCustomersFraudList = async () => {
    setLoadingCustomers(true);
    try {
      const list = await adminApi.getCustomers(scope);
      setCustomersList(Array.isArray(list) ? list : []);
    } finally {
      setLoadingCustomers(false);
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

  // Side-by-side Review Modal State
  const [selectedDetail, setSelectedDetail] = useState<KycSideBySideDetail | null>(null);
  const [isLoadingDetail, setIsLoadingDetail] = useState(false);
  const [showRejectModal, setShowRejectModal] = useState(false);
  const [rejectReason, setRejectReason] = useState(
    'Documents unclear. Please re-upload clear Aadhaar card and verified Bank Passbook.'
  );
  const [isActionSubmitting, setIsActionSubmitting] = useState(false);
  const [showFullAccount, setShowFullAccount] = useState(false);

  const filteredApplicants = pendingApplicants.filter((app) => {
    if (applicantFilter === 'VENDOR') return app.type === 'VENDOR';
    if (applicantFilter === 'RUNNER') return app.type === 'RUNNER';
    return true;
  });

  const filteredDirectory = directoryUsers.filter((u) => {
    const matchesSearch =
      u.name.toLowerCase().includes(directorySearch.toLowerCase()) ||
      u.phone.includes(directorySearch);
    const matchesRole =
      directoryRoleFilter === 'ALL' || u.role.toLowerCase() === directoryRoleFilter.toLowerCase();
    return matchesSearch && matchesRole;
  });

  const handleReviewClick = async (type: 'VENDOR' | 'RUNNER', id: string) => {
    setShowFullAccount(false);
    setIsLoadingDetail(true);
    try {
      const detail = await onOpenSideBySide(type.toLowerCase() as any, id);
      setSelectedDetail(detail);
    } catch (e) {
      alert(lang === 'hi' ? 'आवेदक सत्यापन विवरण लोड करने में विफल।' : 'Failed to load applicant verification details.');
    } finally {
      setIsLoadingDetail(false);
    }
  };

  const handleApproveAction = async () => {
    if (!selectedDetail) return;
    setIsActionSubmitting(true);
    try {
      await onApprove(selectedDetail.applicant_type.toLowerCase() as any, selectedDetail.id);
      setSelectedDetail(null);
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
      await onReject(
        selectedDetail.applicant_type.toLowerCase() as any,
        selectedDetail.id,
        rejectReason
      );
      setShowRejectModal(false);
      setSelectedDetail(null);
    } catch (e: any) {
      alert(`${lang === 'hi' ? 'अस्वीकृति त्रुटि' : 'Rejection error'}: ${e.message || 'Operation failed'}`);
    } finally {
      setIsActionSubmitting(false);
    }
  };

  return (
    <div className="space-y-6">
      {/* Top Navigation Tabs: Pending Approvals Queue vs Active Directory */}
      <div className="bg-white rounded-2xl p-2 border border-slate-200 shadow-xs flex items-center justify-between">
        <div className="flex items-center space-x-2">
          <button
            onClick={() => setActiveTab('pending')}
            className={`px-4 py-2 rounded-xl text-xs font-bold transition flex items-center space-x-2 ${
              activeTab === 'pending'
                ? 'bg-slate-900 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <ShieldCheck className="w-4 h-4 text-emerald-400" />
            <span>{t.pendingApprovalsQueue}</span>
            {pendingApplicants.length > 0 && (
              <span className="px-1.5 py-0.5 rounded-full text-[10px] bg-amber-500 text-white font-black">
                {pendingApplicants.length}
              </span>
            )}
          </button>

          <button
            onClick={() => setActiveTab('directory')}
            className={`px-4 py-2 rounded-xl text-xs font-bold transition flex items-center space-x-2 ${
              activeTab === 'directory'
                ? 'bg-slate-900 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <Users className="w-4 h-4 text-blue-400" />
            <span>{t.activeDirectory}</span>
            <span className="px-1.5 py-0.5 rounded-full text-[10px] bg-slate-700 text-slate-200">
              {directoryUsers.length}
            </span>
          </button>

          <button
            onClick={() => {
              setActiveTab('customers');
              void loadCustomersFraudList();
            }}
            className={`px-4 py-2 rounded-xl text-xs font-bold transition flex items-center space-x-2 ${
              activeTab === 'customers'
                ? 'bg-slate-900 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <AlertCircle className="w-4 h-4 text-amber-400" />
            <span>{lang === 'hi' ? 'ग्राहक कैंसिलेशन व रोक' : 'Customer Strikes & Restrictions'}</span>
          </button>
        </div>

        {activeTab === 'pending' && (
          <div className="flex items-center space-x-1.5 px-3">
            {(['ALL', 'VENDOR', 'RUNNER'] as const).map((filter) => (
              <button
                key={filter}
                onClick={() => setApplicantFilter(filter)}
                className={`px-2.5 py-1 text-xs font-bold rounded-lg transition ${
                  applicantFilter === filter
                    ? 'bg-emerald-100 text-emerald-800'
                    : 'text-slate-500 hover:text-slate-800'
                }`}
              >
                {filter === 'ALL'
                  ? (lang === 'hi' ? 'सभी फॉर्म' : 'All Applicants')
                  : filter === 'VENDOR'
                  ? (lang === 'hi' ? 'किराना दुकानदार' : 'Vendors (Kirana)')
                  : (lang === 'hi' ? 'डिलीवरी राइडर' : 'Delivery Runners')}
              </button>
            ))}
          </div>
        )}
      </div>

      {/* SECTION 1: Pending Approvals Queue */}
      {activeTab === 'pending' && (
        <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
          <div className="px-6 py-4 border-b border-slate-100 flex items-center justify-between">
            <div>
              <h2 className="text-sm font-extrabold text-slate-900">
                {t.newlyRegisteredHeader}
              </h2>
              <p className="text-xs text-slate-500 mt-0.5">
                {t.newlyRegisteredSub}
              </p>
            </div>
          </div>

          {filteredApplicants.length === 0 ? (
            <div className="p-12 text-center text-slate-400 text-xs">
              <CheckCircle className="w-10 h-10 text-emerald-500 mx-auto mb-2 opacity-60" />
              <p className="font-bold text-slate-700 text-sm">{t.queueEmpty}</p>
              <p className="text-slate-500 mt-1">{t.queueEmptySub}</p>
            </div>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs">
                <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
                  <tr>
                    <th className="px-6 py-3">{t.applicantStore}</th>
                    <th className="px-6 py-3">{t.applicantType}</th>
                    <th className="px-6 py-3">{t.contactVillagePin}</th>
                    <th className="px-6 py-3">{t.status}</th>
                    <th className="px-6 py-3">{t.dateApplied}</th>
                    <th className="px-6 py-3 text-right">{t.actions}</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100 font-medium text-slate-700">
                  {filteredApplicants.map((app) => (
                    <tr
                      key={app.id}
                      onClick={() => handleReviewClick(app.type, app.id)}
                      className="hover:bg-slate-50/80 transition cursor-pointer"
                      title={lang === 'hi' ? 'जाँच करने के लिए यहाँ क्लिक करें' : 'Click row to review applicant'}
                    >
                      <td className="px-6 py-4">
                        <div className="font-bold text-slate-900">{app.name}</div>
                        <div className="text-[11px] text-slate-500">
                          {app.type === 'VENDOR'
                            ? (app.shop_name || 'Rural Kirana Store')
                            : (app.vehicle_type || 'Motorcycle')}
                        </div>
                        {app.kyc_mode && (
                          <div className="mt-1">
                            <span
                              className={`inline-block px-1.5 py-0.5 rounded text-[9px] font-bold uppercase ${
                                app.kyc_mode === 'UIDAI_SIGNATURE_VERIFIED'
                                  ? 'bg-emerald-100 text-emerald-800'
                                  : app.kyc_mode === 'MANUAL_DOCUMENT_REVIEW'
                                  ? 'bg-blue-100 text-blue-800'
                                  : 'bg-rose-100 text-rose-800'
                              }`}
                            >
                              {app.kyc_mode === 'UIDAI_SIGNATURE_VERIFIED'
                                ? (lang === 'hi' ? 'आधार QR से जाँच पक्की' : 'UIDAI Signature Verified')
                                : app.kyc_mode === 'MANUAL_DOCUMENT_REVIEW'
                                ? (lang === 'hi' ? 'कागज़ात की जाँच बाकी' : 'Manual Document Review')
                                : (lang === 'hi' ? 'जाँच नहीं हुई' : 'Not Verified')}
                            </span>
                          </div>
                        )}
                      </td>
                      <td className="px-6 py-4">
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
                      <td className="px-6 py-4">
                        <div className="font-semibold text-slate-800">{app.phone}</div>
                        <div className="text-[11px] text-slate-500 flex items-center gap-1">
                          <MapPin className="w-3 h-3 text-slate-400" />
                          <span>{app.village} ({app.pincode || '843128'})</span>
                        </div>
                      </td>
                      <td className="px-6 py-4">
                        <span className="inline-flex items-center gap-1 text-amber-600 font-bold bg-amber-50 px-2 py-0.5 rounded text-[11px]">
                          <span className="w-1.5 h-1.5 rounded-full bg-amber-500 animate-ping" />
                          PENDING
                        </span>
                      </td>
                      <td className="px-6 py-4 text-slate-500 text-[11px]">
                        {app.created_at ? new Date(app.created_at).toLocaleDateString() : 'Recent'}
                      </td>
                      <td className="px-6 py-4 text-right">
                        <button
                          onClick={(e) => {
                            e.stopPropagation();
                            handleReviewClick(app.type, app.id);
                          }}
                          className="px-3 py-1.5 bg-slate-900 hover:bg-slate-800 text-white rounded-lg font-bold text-xs shadow-xs transition"
                        >
                          {t.reviewVerify}
                        </button>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </div>
      )}

      {/* SECTION 2: Active Directory & User Suspension */}
      {activeTab === 'directory' && (
        <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
          <div className="p-5 border-b border-slate-100 flex flex-col md:flex-row md:items-center justify-between gap-3">
            <div>
              <h3 className="text-sm font-extrabold text-slate-900">
                {lang === 'hi' ? 'चालू पार्टनर और कस्टमर लिस्ट' : 'Active Partner & Customer Directory'}
              </h3>
              <p className="text-xs text-slate-500 mt-0.5">
                {lang === 'hi'
                  ? 'अकाउंट तुरंत रोकने या दोबारा चालू करने का कंट्रोल।'
                  : 'Immediate security account suspension and operational status control.'}
              </p>
            </div>

            <div className="flex items-center space-x-3">
              <div className="relative">
                <Search className="w-4 h-4 text-slate-400 absolute left-3 top-2.5" />
                <input
                  type="text"
                  value={directorySearch}
                  onChange={(e) => setDirectorySearch(e.target.value)}
                  placeholder={lang === 'hi' ? 'नाम या फ़ोन से खोजें...' : 'Search by name or phone...'}
                  className="text-xs pl-9 pr-3 py-2 bg-slate-50 border border-slate-200 rounded-lg outline-none focus:bg-white focus:border-emerald-500"
                />
              </div>

              <select
                value={directoryRoleFilter}
                onChange={(e) => setDirectoryRoleFilter(e.target.value)}
                className="text-xs bg-slate-50 border border-slate-200 rounded-lg px-3 py-2 font-bold outline-none"
              >
                <option value="ALL">{lang === 'hi' ? 'सभी लोग' : 'All Roles'}</option>
                <option value="customer">{lang === 'hi' ? 'ग्राहक' : 'Customers'}</option>
                <option value="vendor">{lang === 'hi' ? 'दुकानदार' : 'Vendors'}</option>
                <option value="runner">{lang === 'hi' ? 'राइडर' : 'Runners'}</option>
              </select>
            </div>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs">
              <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
                <tr>
                  <th className="px-6 py-3">{lang === 'hi' ? 'यूज़र' : 'User'}</th>
                  <th className="px-6 py-3">{lang === 'hi' ? 'काम' : 'Role'}</th>
                  <th className="px-6 py-3">{lang === 'hi' ? 'जगह' : 'Location'}</th>
                  <th className="px-6 py-3">{lang === 'hi' ? 'ऑर्डर' : 'Orders'}</th>
                  <th className="px-6 py-3">{lang === 'hi' ? 'स्थिति' : 'Status'}</th>
                  <th className="px-6 py-3 text-right">{t.actions}</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 font-medium text-slate-700">
                {filteredDirectory.map((user) => (
                  <tr key={user.id} className="hover:bg-slate-50/80 transition">
                    <td className="px-6 py-4">
                      <div className="font-bold text-slate-900">{user.name}</div>
                      <div className="text-[11px] text-slate-500">{user.phone}</div>
                    </td>
                    <td className="px-6 py-4">
                      <span className="px-2 py-0.5 rounded text-[10px] font-extrabold uppercase bg-slate-100 text-slate-700">
                        {user.role}
                      </span>
                    </td>
                    <td className="px-6 py-4 text-slate-600">
                      {user.village || 'Muzaffarpur Operations Area'}
                    </td>
                    <td className="px-6 py-4 font-bold text-slate-800">
                      {user.orders_count}
                    </td>
                    <td className="px-6 py-4">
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
                    <td className="px-6 py-4 text-right space-x-1.5">
                      {user.role?.toLowerCase() === 'customer' && (
                        <button
                          onClick={() => void openFraudProfileDrawer(user.id)}
                          className="px-2.5 py-1 text-[11px] font-bold bg-amber-50 hover:bg-amber-100 text-amber-800 rounded-lg border border-amber-200 transition"
                        >
                          {lang === 'hi' ? 'स्ट्राइक/रोक जाँचें' : 'Strikes & COD'}
                        </button>
                      )}
                      {user.is_active ? (
                        <button
                          onClick={() => {
                            if (window.confirm(lang === 'hi' ? `क्या आप '${user.name}' का अकाउंट रोकना चाहते हैं?` : `Suspend user '${user.name}' immediately?`)) {
                              onToggleUserStatus(user.id, false, 'Administrative suspension');
                            }
                          }}
                          className="px-2.5 py-1 text-[11px] font-bold bg-rose-50 hover:bg-rose-100 text-rose-700 rounded-lg border border-rose-200 transition"
                        >
                          {lang === 'hi' ? 'अकाउंट रोकें' : 'Suspend Account'}
                        </button>
                      ) : (
                        <button
                          onClick={() => {
                            onToggleUserStatus(user.id, true);
                          }}
                          className="px-2.5 py-1 text-[11px] font-bold bg-emerald-50 hover:bg-emerald-100 text-emerald-700 rounded-lg border border-emerald-200 transition"
                        >
                          {lang === 'hi' ? 'दोबारा चालू करें' : 'Reactivate Account'}
                        </button>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* TAB 3: Customer Fraud, Strikes & COD Restrictions Console */}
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
                  <button
                    type="button"
                    disabled={fraudActionBusy}
                    onClick={() => void handleFraudOverride('CLEAR_WARNINGS')}
                    className="px-3 py-1.5 rounded-lg bg-white border border-slate-300 text-slate-800 font-bold"
                  >
                    Clear Warnings
                  </button>
                  <button
                    type="button"
                    disabled={fraudActionBusy}
                    onClick={() => void handleFraudOverride('RESTORE_COD')}
                    className="px-3 py-1.5 rounded-lg bg-emerald-600 text-white font-bold"
                  >
                    Restore COD
                  </button>
                  <button
                    type="button"
                    disabled={fraudActionBusy}
                    onClick={() => void handleFraudOverride('RESTORE_ALL')}
                    className="px-3 py-1.5 rounded-lg bg-emerald-800 text-white font-bold"
                  >
                    Restore Full Account
                  </button>
                  <button
                    type="button"
                    disabled={fraudActionBusy}
                    onClick={() => void handleFraudOverride('TEMP_RESTRICT')}
                    className="px-3 py-1.5 rounded-lg bg-amber-600 text-white font-bold"
                  >
                    Temp Restrict New Orders
                  </button>
                  <button
                    type="button"
                    disabled={fraudActionBusy}
                    onClick={() => void handleFraudOverride('CONFIRM_PERMANENT_BAN')}
                    className="px-3 py-1.5 rounded-lg bg-rose-700 text-white font-bold"
                  >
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
                  <button
                    type="button"
                    disabled={fraudActionBusy}
                    onClick={() => void handleRecordVerifiedOffence()}
                    className="px-3 py-1.5 rounded-lg bg-slate-900 text-white font-bold"
                  >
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

      {/* Side-by-Side Review & Verification Modal */}
      {selectedDetail && (
        <div className="fixed inset-0 bg-slate-950/75 z-50 flex items-center justify-center p-4 backdrop-blur-xs animate-in fade-in duration-150">
          <div className="bg-white rounded-3xl max-w-4xl w-full max-h-[92vh] overflow-y-auto shadow-2xl border border-slate-200">
            {/* Modal Header */}
            <div className="px-6 py-4 bg-slate-900 text-white flex items-center justify-between sticky top-0 z-10">
              <div className="flex items-center space-x-2.5">
                <ShieldCheck className="w-5 h-5 text-emerald-400" />
                <div>
                  <h3 className="text-sm font-black uppercase tracking-wide">
                    {lang === 'hi' ? 'KYC जाँच और दोनों ओर मिलान' : 'KYC Verification & Side-by-Side Review'}
                  </h3>
                  <span className="text-[10px] text-emerald-300 font-bold uppercase">
                    {selectedDetail.applicant_type} Application — #{selectedDetail.id.slice(0, 8)}
                  </span>
                </div>
              </div>
              <button
                onClick={() => setSelectedDetail(null)}
                className="text-slate-400 hover:text-white p-1"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            {/* Modal Body: User Details & Verification */}
            <div className="p-6 grid grid-cols-1 md:grid-cols-2 gap-6 divide-y md:divide-y-0 md:divide-x divide-slate-200">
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
                    <span className="text-[10px] text-slate-400 uppercase font-bold block">
                      {lang === 'hi' ? 'पूरा नाम' : 'Applicant Full Name'}
                    </span>
                    <span className="font-bold text-slate-900 text-sm">
                      {selectedDetail.user_submitted.name}
                    </span>
                  </div>

                  {selectedDetail.user_submitted.shop_name && (
                    <div>
                      <span className="text-[10px] text-slate-400 uppercase font-bold block">
                        {lang === 'hi' ? 'दुकान का नाम और काम' : 'Shop Name & Category'}
                      </span>
                      <span className="font-bold text-slate-800">
                        {selectedDetail.user_submitted.shop_name} ({selectedDetail.user_submitted.category || 'Kirana'})
                      </span>
                    </div>
                  )}

                  {selectedDetail.user_submitted.vehicle_type && (
                    <div>
                      <span className="text-[10px] text-slate-400 uppercase font-bold block">
                        {lang === 'hi' ? 'गाड़ी और नंबर' : 'Vehicle Type & Registration'}
                      </span>
                      <span className="font-bold text-slate-800">
                        {selectedDetail.user_submitted.vehicle_type} — {selectedDetail.user_submitted.vehicle_number || 'Not Provided'}
                      </span>
                    </div>
                  )}

                  <div className="grid grid-cols-2 gap-2">
                    <div>
                      <span className="text-[10px] text-slate-400 uppercase font-bold block">
                        {lang === 'hi' ? 'पंजीकृत मोबाइल' : 'Contact Phone'}
                      </span>
                      <span className="font-bold text-slate-800">
                        {selectedDetail.user_submitted.phone}
                      </span>
                    </div>
                    <div>
                      <span className="text-[10px] text-slate-400 uppercase font-bold block">
                        {lang === 'hi' ? 'ग्राम एवं पिनकोड' : 'Village & Pin'}
                      </span>
                      <span className="font-bold text-slate-800">
                        {selectedDetail.user_submitted.village}{selectedDetail.user_submitted.pincode ? ` (${selectedDetail.user_submitted.pincode})` : ''}
                      </span>
                    </div>
                  </div>

                  <div className="bg-slate-50 p-3 rounded-xl border border-slate-200 space-y-2">
                    <div className="flex items-center justify-between">
                      <span className="text-[10px] font-black uppercase text-slate-500 flex items-center gap-1">
                        <CreditCard className="w-3.5 h-3.5 text-slate-500" /> {lang === 'hi' ? 'पेआउट विवरण (बैंक / UPI)' : 'Payout Account Details'}
                      </span>
                      <span className="text-[10px] font-semibold text-slate-600 bg-slate-200/70 px-2 py-0.5 rounded">
                        {selectedDetail.user_submitted.payment_method === 'UPI' ? 'UPI' : 'Bank Account'}
                      </span>
                    </div>

                    <div className="space-y-1.5 text-xs">
                      <div className="flex justify-between items-center text-slate-600">
                        <span>{lang === 'hi' ? 'खाताधारक का नाम:' : 'Account Holder:'}</span>
                        <span className="font-bold text-slate-800">
                          {selectedDetail.user_submitted.account_holder_name || selectedDetail.user_submitted.name}
                        </span>
                      </div>

                      {selectedDetail.user_submitted.shop_name && (
                        <div className="flex justify-between items-center text-slate-600">
                          <span>{lang === 'hi' ? 'दुकान का नाम:' : 'Shop Name:'}</span>
                          <span className="font-medium text-slate-700">{selectedDetail.user_submitted.shop_name}</span>
                        </div>
                      )}

                      {selectedDetail.user_submitted.bank_account_number && selectedDetail.user_submitted.bank_account_number !== 'NOT_CONFIGURED' && (
                        <>
                          <div className="flex justify-between items-center">
                            <span className="text-slate-600">{lang === 'hi' ? 'खाता संख्या:' : 'Account No:'}</span>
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
                                title={showFullAccount ? "Hide full account" : "Reveal full account number"}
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
                          {(selectedDetail.user_submitted.bank_name || selectedDetail.user_submitted.branch_name) && (
                            <div className="flex justify-between items-center text-slate-600">
                              <span>{lang === 'hi' ? 'बैंक एवं शाखा:' : 'Bank & Branch:'}</span>
                              <span className="text-[11px] font-medium text-slate-700 text-right max-w-[200px] truncate">
                                {selectedDetail.user_submitted.bank_name} {selectedDetail.user_submitted.branch_name ? `(${selectedDetail.user_submitted.branch_name})` : ''}
                              </span>
                            </div>
                          )}
                        </>
                      )}

                      {selectedDetail.user_submitted.upi_id && selectedDetail.user_submitted.upi_id !== 'NOT_CONFIGURED' && (
                        <div className="flex justify-between items-center text-slate-600">
                          <span>UPI ID:</span>
                          <span className="font-mono font-bold text-slate-900">{selectedDetail.user_submitted.upi_id}</span>
                        </div>
                      )}

                      {selectedDetail.user_submitted.submission_date && (
                        <div className="flex justify-between items-center text-slate-400 text-[10px] pt-1 border-t border-slate-200/60">
                          <span>{lang === 'hi' ? 'प्रस्तुत करने की तिथि:' : 'Submitted Date:'}</span>
                          <span>{new Date(selectedDetail.user_submitted.submission_date).toLocaleDateString()}</span>
                        </div>
                      )}
                    </div>
                  </div>

                  {/* Photo Previews */}
                  <div>
                    <span className="text-[10px] text-slate-400 uppercase font-bold block mb-2">
                      {lang === 'hi' ? 'आवेदक तस्वीरें एवं दस्तावेज' : 'Applicant Photos & Documents'}
                    </span>
                    <div className="grid grid-cols-2 gap-2">
                      {selectedDetail.user_submitted.aadhaar_front_url && (
                        <div>
                          <img
                            src={selectedDetail.user_submitted.aadhaar_front_url}
                            alt="Aadhaar Front"
                            className="w-full h-28 object-cover rounded-lg border border-slate-200"
                          />
                          <span className="text-[9px] text-slate-500 font-semibold block text-center mt-1">
                            {lang === 'hi' ? 'आधार कार्ड (आगे)' : 'Aadhaar Card (Front)'}
                          </span>
                        </div>
                      )}
                      {selectedDetail.user_submitted.aadhaar_back_url && (
                        <div>
                          <img
                            src={selectedDetail.user_submitted.aadhaar_back_url}
                            alt="Aadhaar Back"
                            className="w-full h-28 object-cover rounded-lg border border-slate-200"
                          />
                          <span className="text-[9px] text-slate-500 font-semibold block text-center mt-1">
                            {lang === 'hi' ? 'आधार कार्ड (पीछे)' : 'Aadhaar Card (Back)'}
                          </span>
                        </div>
                      )}
                      {selectedDetail.user_submitted.selfie_url && (
                        <div>
                          <img
                            src={selectedDetail.user_submitted.selfie_url}
                            alt="Applicant Selfie"
                            className="w-full h-24 object-cover rounded-lg border border-slate-200"
                          />
                          <span className="text-[9px] text-slate-500 font-semibold block text-center mt-1">
                            {lang === 'hi' ? 'आवेदक फोटो' : 'Applicant Photo'}
                          </span>
                        </div>
                      )}
                      {selectedDetail.user_submitted.shop_photo_url && (
                        <div>
                          <img
                            src={selectedDetail.user_submitted.shop_photo_url}
                            alt="Shop Banner"
                            className="w-full h-24 object-cover rounded-lg border border-slate-200"
                          />
                          <span className="text-[9px] text-slate-500 font-semibold block text-center mt-1">
                            {lang === 'hi' ? 'दुकान का बोर्ड' : 'Store Front Signage'}
                          </span>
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
                    {lang === 'hi' ? 'सिस्टम जाँच रिकॉर्ड' : 'System Verification Records'}
                  </h4>
                </div>

                {/* Payout Account & Optional GSTIN Verification Sync */}
                <div className="bg-amber-50/70 p-3.5 rounded-xl border border-amber-200 space-y-2">
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-bold text-amber-950">
                      {lang === 'hi' ? 'पेआउट खाता जाँच स्थिति' : 'Payout Account Verification'}
                    </span>
                    <span
                      className={`px-2 py-0.5 rounded text-[10px] font-black uppercase text-white tracking-wide ${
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
                      <span className="text-slate-600">{lang === 'hi' ? 'सत्यापित लाभार्थी नाम:' : 'Verified Beneficiary:'}</span>
                      <strong className="text-amber-950 font-medium">
                        {selectedDetail.api_verified.payout_verification?.verified_beneficiary_name ||
                          'Not Verified — Pending Verification'}
                      </strong>
                    </div>
                    {selectedDetail.api_verified.payout_verification?.bank_name &&
                      selectedDetail.api_verified.payout_verification.bank_name !== 'NOT_CONFIGURED' && (
                        <div className="flex items-center justify-between">
                          <span className="text-slate-600">{lang === 'hi' ? 'बैंक एवं शाखा:' : 'Bank & Branch:'}</span>
                          <span className="text-slate-800 font-medium text-right max-w-[200px] truncate">
                            {selectedDetail.api_verified.payout_verification.bank_name}
                            {selectedDetail.api_verified.payout_verification.branch_name
                              ? ` (${selectedDetail.api_verified.payout_verification.branch_name})`
                              : ''}
                          </span>
                        </div>
                      )}
                    {selectedDetail.applicant_type === 'VENDOR' && (
                      <div className="flex items-center justify-between pt-1 border-t border-amber-200/60">
                        <span className="text-slate-600">GSTIN (Optional):</span>
                        <span className="font-mono font-bold text-slate-900">
                          {selectedDetail.user_submitted.gst_number
                            ? `${selectedDetail.user_submitted.gst_number} (${selectedDetail.user_submitted.gst_verification_status || 'PENDING'})`
                            : 'Optional — Not Provided'}
                        </span>
                      </div>
                    )}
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
                          {lang === 'hi' ? 'पेआउट खाता पक्का करें' : 'Mark Payout Verified'}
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
                            {lang === 'hi' ? 'GSTIN पक्का करें' : 'Verify GSTIN'}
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
                  const isManualDoc = !isUidaiVerified && aadhaarInfo?.aadhaar_uidai_status === 'MANUAL_DOCUMENT_SUBMITTED';
                  return (
                    <div
                      className={`p-3.5 rounded-xl border space-y-2 ${
                        isUidaiVerified
                          ? 'bg-emerald-50/70 border-emerald-200'
                          : isManualDoc
                          ? 'bg-amber-50/70 border-amber-200'
                          : 'bg-rose-50/70 border-rose-200'
                      }`}
                    >
                      <div className="flex items-center justify-between gap-2">
                        <span className="text-xs font-bold text-slate-900">
                          {lang === 'hi' ? 'आधार और उम्र (18+) जाँच' : 'Aadhaar & Age Verification'}
                        </span>
                        <span
                          className={`px-2 py-0.5 rounded text-[10px] font-black uppercase text-white ${
                            isUidaiVerified ? 'bg-emerald-600' : isManualDoc ? 'bg-amber-600' : 'bg-rose-600'
                          }`}
                        >
                          {isUidaiVerified
                            ? (lang === 'hi' ? 'जाँच पक्की' : 'UIDAI VERIFIED')
                            : isManualDoc
                            ? (lang === 'hi' ? 'कागज़ात जाँच बाकी' : 'MANUAL REVIEW')
                            : (lang === 'hi' ? 'जाँच नहीं हुई' : 'NOT VERIFIED')}
                        </span>
                      </div>
                      <div className="space-y-1 text-xs">
                        <div className="flex items-center justify-between">
                          <span className="text-slate-600">{lang === 'hi' ? 'जाँच का तरीका:' : 'Method:'}</span>
                          <span className="font-bold text-slate-900">
                            {aadhaarInfo?.verification_method || 'NONE'}
                          </span>
                        </div>
                        <div className="flex items-center justify-between">
                          <span className="text-slate-600">{lang === 'hi' ? 'आधार डिजिटल जाँच:' : 'UIDAI Signature:'}</span>
                          <span className={`font-bold ${isUidaiVerified ? 'text-emerald-700' : 'text-amber-800'}`}>
                            {aadhaarInfo?.aadhaar_uidai_status || 'NOT_VERIFIED'}
                          </span>
                        </div>
                        <div className="flex items-center justify-between">
                          <span className="text-slate-600">{lang === 'hi' ? 'जन्म तिथि / 18+:' : 'DOB / 18+ Check:'}</span>
                          <span className="font-bold text-slate-900">
                            {aadhaarInfo?.dob || selectedDetail.user_submitted.dob || '—'}
                            {aadhaarInfo?.age_18_plus
                              ? (lang === 'hi' ? ' (18+ योग्य)' : ' (18+ Eligible)')
                              : (lang === 'hi' ? ' (जांच आवश्यक)' : ' (Review Required)')}
                          </span>
                        </div>
                      </div>
                    </div>
                  );
                })()}

                {/* Gatekeeper Decision Protocol */}
                <div className="p-3 bg-slate-100 rounded-xl text-xs text-slate-600">
                  <p className="font-semibold text-slate-800 mb-1">
                    {lang === 'hi' ? 'गेटकीपर सुरक्षा प्रोटोकॉल:' : 'Gatekeeper Security Protocol:'}
                  </p>
                  {lang === 'hi'
                    ? 'स्वीकृत करने पर भागीदार ऐप तुरंत संचालन के लिए अनलॉक हो जाता है।'
                    : 'Approving updates status to ACTIVE, instantly unlocking partner mobile app for orders.'}
                </div>
              </div>
            </div>

            {/* Modal Action Buttons: Approve & Activate vs Reject */}
            <div className="px-6 py-4 bg-slate-50 border-t border-slate-200 flex flex-col sm:flex-row gap-3 sm:items-center sm:justify-between sticky bottom-0">
              <button
                onClick={() => setShowRejectModal(true)}
                disabled={isActionSubmitting}
                className="w-full sm:w-auto min-h-[44px] px-4 py-2.5 bg-rose-50 hover:bg-rose-100 text-rose-700 font-bold text-xs rounded-xl border border-rose-300 transition flex items-center justify-center space-x-1.5"
              >
                <XCircle className="w-4 h-4" />
                <span>{t.rejectApplication}</span>
              </button>

              <div className="flex flex-col sm:flex-row items-center gap-2 w-full sm:w-auto">
                <button
                  onClick={() => setSelectedDetail(null)}
                  className="w-full sm:w-auto min-h-[44px] px-4 py-2.5 text-slate-600 hover:text-slate-900 text-xs font-semibold flex items-center justify-center"
                >
                  {t.cancel}
                </button>
                <button
                  onClick={handleApproveAction}
                  disabled={isActionSubmitting}
                  className="w-full sm:w-auto min-h-[44px] px-6 py-2.5 bg-emerald-600 hover:bg-emerald-700 text-white font-extrabold text-xs rounded-xl shadow-md transition flex items-center justify-center space-x-2"
                >
                  <CheckCircle className="w-4 h-4" />
                  <span>{t.approveAndActivate}</span>
                </button>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Rejection Reason Modal */}
      {showRejectModal && (
        <div className="fixed inset-0 bg-slate-950/80 z-60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-4 shadow-2xl border border-slate-200">
            <h4 className="text-sm font-black text-rose-950">
              {t.rejectApplication}
            </h4>
            <p className="text-xs text-slate-600">
              {t.rejectReasonPrompt}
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
                onClick={handleRejectConfirm}
                disabled={isActionSubmitting}
                className="px-4 py-1.5 bg-rose-600 hover:bg-rose-700 text-white font-bold text-xs rounded-lg shadow-xs"
              >
                {t.confirmRejection}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
