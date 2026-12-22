import { createClient } from '@supabase/supabase-js';
import type {
  AdminOverview,
  ExceptionAlert,
  HourlyTrendsData,
  PendingKycApplicant,
  KycApplicationsResponse,
  AccountDetailRecord,
  KycSideBySideDetail,
  DirectoryUser,
  OrderItemRecord,
  RiderMapPin,
  DemandHeatmapZone,
  CodReconciliationItem,
  SettlementLedger,
  CatalogItem,
  CategoryRecord,
  PendingVendorProduct,
  CatalogImageIssuesReport,
  PromoCodeItem,
  PlatformSettings,
  CustomerItem,
  SupportTicketItem,
  AuditLogItem,
  AdminUser,
  AdminRole,
  AdminDataScope,
  AdminVendorStorePin,
} from './types';

function withScope(path: string, scope?: AdminDataScope): string {
  if (!scope) return path;
  const sep = path.includes('?') ? '&' : '?';
  return `${path}${sep}scope=${encodeURIComponent(scope)}`;
}

declare global {
  interface Window {
    supabase?: any;
  }
}

const SUPABASE_URL = (import.meta.env.VITE_SUPABASE_URL as string) || "https://vxewgvrjhjpntfvsmuez.supabase.co";
const SUPABASE_ANON_KEY = (import.meta.env.VITE_SUPABASE_ANON_KEY as string) || "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZ4ZXdndnJqaGpwbnRmdnNtdWV6Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTM1NDkwMzcsImV4cCI6MjEwOTEyNTAzN30.3jUR0U9RGcgc2q-zeWX7OeWaFqugSHOFdDieYoGFIwQ";

export const getApiRoot = (): string => {
  if (typeof window !== 'undefined' && (window.location.hostname === 'localhost' || window.location.hostname === '127.0.0.1')) {
    return 'http://127.0.0.1:8000/api/v1';
  }
  return (import.meta.env.VITE_API_BASE_URL as string) || 'https://gaonbazaar-village.onrender.com/api/v1';
};

const getApiBase = (): string => {
  return `${getApiRoot()}/admin`;
};

const API_BASE = getApiBase();

const TOKEN_STORAGE_KEY = 'gaonbazaar_admin_jwt_token';
const USER_STORAGE_KEY = 'gaonbazaar_admin_user_info';

function isJwtExpired(token: string | null): boolean {
  if (!token) return true;
  try {
    const parts = token.split('.');
    if (parts.length !== 3) return true;
    const base64 = parts[1].replace(/-/g, '+').replace(/_/g, '/');
    const padded = base64.padEnd(Math.ceil(base64.length / 4) * 4, '=');
    const payload = JSON.parse(atob(padded));
    if (typeof payload?.exp === 'number') {
      return payload.exp * 1000 <= Date.now();
    }
    return false;
  } catch {
    return true;
  }
}

export const getAdminToken = (): string | null => {
  try {
    const token = localStorage.getItem(TOKEN_STORAGE_KEY);
    if (!token) return null;
    if (isJwtExpired(token)) {
      localStorage.removeItem(TOKEN_STORAGE_KEY);
      localStorage.removeItem(USER_STORAGE_KEY);
      return null;
    }
    return token;
  } catch {
    return null;
  }
};

export const setAdminToken = (token: string): void => {
  try {
    localStorage.setItem(TOKEN_STORAGE_KEY, token);
  } catch {}
};

export const clearAdminToken = (): void => {
  try {
    localStorage.removeItem(TOKEN_STORAGE_KEY);
    localStorage.removeItem(USER_STORAGE_KEY);
  } catch {}
};

export const getStoredAdminUser = (): AdminUser | null => {
  try {
    const raw = localStorage.getItem(USER_STORAGE_KEY);
    return raw ? JSON.parse(raw) : null;
  } catch {
    return null;
  }
};

export const setStoredAdminUser = (user: AdminUser): void => {
  try {
    localStorage.setItem(USER_STORAGE_KEY, JSON.stringify(user));
  } catch {}
};

const getAuthHeaders = (): Record<string, string> => {
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
  };
  const token = getAdminToken();
  if (token) {
    headers['Authorization'] = `Bearer ${token}`;
  }
  return headers;
};

// Generic fetch handler with strict error propagation — ZERO fake fallback arrays
async function apiRequest<T>(endpoint: string, options: RequestInit = {}): Promise<T> {
  const url = `${API_BASE}${endpoint}`;
  const response = await fetch(url, {
    ...options,
    headers: {
      ...getAuthHeaders(),
      ...(options.headers || {}),
    },
  });

  if (!response.ok) {
    let errorDetail = `HTTP ${response.status} ${response.statusText}`;
    try {
      const body = await response.json();
      if (body.detail) {
        errorDetail = typeof body.detail === 'string' ? body.detail : JSON.stringify(body.detail);
      }
    } catch {
      // Body not JSON
    }
    const lowerErr = errorDetail.toLowerCase();
    const isStaleAdminSession =
      response.status === 401 ||
      (response.status === 403 &&
        (lowerErr.includes('administrative privileges required') ||
          lowerErr.includes('expired') ||
          lowerErr.includes('invalid') ||
          lowerErr.includes('revoked')));
    if (isStaleAdminSession) {
      clearAdminToken();
      if (typeof window !== 'undefined') {
        window.dispatchEvent(
          new CustomEvent('gb-admin-unauthorized', { detail: { reason: 'expired' } })
        );
      }
    }
    throw new Error(errorDetail);
  }

  return response.json();
}

export const adminApi = {
  isAuthenticated(): boolean {
    return !!getAdminToken();
  },

  getCurrentUser(): AdminUser | null {
    return getStoredAdminUser();
  },

  async login(phone: string, secretKey: string, role?: AdminRole): Promise<{ token: string; user: AdminUser }> {
    const response = await fetch(`${API_BASE}/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        phone: phone.trim(),
        secret_key: secretKey.trim(),
        otp: secretKey.trim(),
        role: role || undefined,
      }),
    });

    if (!response.ok) {
      let err = 'Login failed';
      try {
        const body = await response.json();
        err = body.detail || err;
      } catch {}
      throw new Error(err);
    }

    const data = await response.json();
    setAdminToken(data.access_token);
    const user: AdminUser = {
      id: data.user.id,
      phone: data.user.phone,
      name: data.user.name,
      role: data.user.role || 'super_admin',
    };
    setStoredAdminUser(user);
    return { token: data.access_token, user };
  },

  logout(): void {
    clearAdminToken();
  },

  // Module 1: Dashboard Overview, Metrics, Alerts & Trends
  async getOverview(scope?: AdminDataScope): Promise<AdminOverview> {
    return apiRequest<AdminOverview>(withScope('/overview', scope));
  },

  async getCriticalAlerts(scope?: AdminDataScope): Promise<ExceptionAlert[]> {
    return apiRequest<ExceptionAlert[]>(withScope('/alerts', scope));
  },

  async triggerSosAlert(runnerId: string, reason: string): Promise<any> {
    return apiRequest(`/alerts/sos?runner_id=${encodeURIComponent(runnerId)}&reason=${encodeURIComponent(reason)}`, {
      method: 'POST',
    });
  },

  async resolveAlert(alertId: string, notes?: string): Promise<any> {
    return apiRequest(`/alerts/${encodeURIComponent(alertId)}/resolve`, {
      method: 'POST',
      body: JSON.stringify({ resolution_notes: notes || 'Resolved from dashboard' }),
    });
  },

  async getHourlyTrends(scope?: AdminDataScope): Promise<HourlyTrendsData> {
    return apiRequest<HourlyTrendsData>(withScope('/dashboard/trends', scope));
  },

  // Module 2: KYC & User Management
  async getPendingKyc(scope?: AdminDataScope): Promise<PendingKycApplicant[]> {
    return apiRequest<PendingKycApplicant[]>(withScope('/kyc/pending', scope));
  },

  async getKycApplications(params?: {
    status?: 'all' | 'pending' | 'approved' | 'rejected' | 'correction_requested';
    role?: 'all' | 'vendor' | 'runner';
    query?: string;
    date_from?: string;
    date_to?: string;
    sort?: 'latest_registered' | 'latest_verified';
    scope?: AdminDataScope;
  }): Promise<KycApplicationsResponse> {
    const qs = new URLSearchParams();
    if (params?.status) qs.set('status', params.status);
    if (params?.role) qs.set('role', params.role);
    if (params?.query) qs.set('query', params.query);
    if (params?.date_from) qs.set('date_from', params.date_from);
    if (params?.date_to) qs.set('date_to', params.date_to);
    if (params?.sort) qs.set('sort', params.sort);
    if (params?.scope) qs.set('scope', params.scope);
    const suffix = qs.toString() ? `?${qs.toString()}` : '';
    return apiRequest<KycApplicationsResponse>(`/kyc/applications${suffix}`);
  },

  async getAccountDetails(userId: string): Promise<AccountDetailRecord> {
    return apiRequest<AccountDetailRecord>(`/users/${encodeURIComponent(userId)}/details`);
  },

  async getKycSideBySide(type: 'vendor' | 'runner', id: string): Promise<KycSideBySideDetail> {
    return apiRequest<KycSideBySideDetail>(`/kyc/${type}/${id}`);
  },

  async approveKyc(
    type: 'vendor' | 'runner',
    id: string,
    remarks?: string
  ): Promise<{ message: string; is_approved: boolean; approval_status?: string; kyc_status?: string }> {
    const qs = remarks && remarks.trim() ? `?remarks=${encodeURIComponent(remarks.trim())}` : '';
    return apiRequest(`/kyc/${type}/${id}/approve${qs}`, { method: 'POST' });
  },

  async rejectKyc(
    type: 'vendor' | 'runner',
    id: string,
    reason: string,
    remarks?: string
  ): Promise<{ message: string; is_approved: boolean; approval_status?: string; kyc_status?: string }> {
    const qs = new URLSearchParams({ reason });
    if (remarks && remarks.trim()) qs.set('remarks', remarks.trim());
    return apiRequest(`/kyc/${type}/${id}/reject?${qs.toString()}`, { method: 'POST' });
  },

  async requestKycCorrection(
    type: 'vendor' | 'runner',
    id: string,
    reason: string,
    remarks?: string
  ): Promise<{ message: string; approval_status: string; reason: string }> {
    return apiRequest(`/kyc/${type}/${id}/request-correction`, {
      method: 'POST',
      body: JSON.stringify({ reason, remarks }),
    });
  },

  async verifyVendorDetails(
    storeId: string,
    payload: { verify_payout?: boolean; verify_gst?: boolean; gst_status?: string; beneficiary_name?: string; notes?: string }
  ): Promise<{ is_payout_verified?: boolean; payout_verification_status?: string; gst_verification_status?: string | null }> {
    return apiRequest(`/kyc/vendor/${storeId}/verify-details`, {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  },

  async getActiveDirectory(query?: string, role?: string, scope?: AdminDataScope): Promise<DirectoryUser[]> {
    const params = new URLSearchParams();
    if (query) params.append('query', query);
    if (role) params.append('role', role);
    if (scope) params.append('scope', scope);
    return apiRequest<DirectoryUser[]>(`/users/directory?${params.toString()}`);
  },

  async toggleUserSuspension(userId: string, isActive: boolean, reason?: string): Promise<any> {
    return apiRequest(`/users/${userId}/status`, {
      method: 'PATCH',
      body: JSON.stringify({ is_active: isActive, reason }),
    });
  },

  // Legacy vendor/runner helpers
  async getVendors(scope?: AdminDataScope): Promise<AdminVendorStorePin[]> {
    return apiRequest<AdminVendorStorePin[]>(withScope('/vendors', scope));
  },

  async updateStoreDeliveryRadius(
    storeId: string,
    deliveryRadiusKm: number
  ): Promise<{ message: string; store_id: string; shop_name: string; delivery_radius_km: number }> {
    return apiRequest(`/vendors/${encodeURIComponent(storeId)}/radius`, {
      method: 'PATCH',
      body: JSON.stringify({ delivery_radius_km: deliveryRadiusKm }),
    });
  },

  async getRunners(scope?: AdminDataScope): Promise<any[]> {
    return apiRequest<any[]>(withScope('/runners', scope));
  },

  async approveVendor(id: string): Promise<any> {
    return this.approveKyc('vendor', id);
  },

  async rejectVendor(id: string, reason: string = 'Rejected by Admin'): Promise<any> {
    return this.rejectKyc('vendor', id, reason);
  },

  async approveRunner(id: string): Promise<any> {
    return this.approveKyc('runner', id);
  },

  async rejectRunner(id: string, reason: string = 'Rejected by Admin'): Promise<any> {
    return this.rejectKyc('runner', id, reason);
  },

  // Module 3: Order Management & God Mode
  async getOrders(scope?: AdminDataScope): Promise<OrderItemRecord[]> {
    return apiRequest<OrderItemRecord[]>(withScope('/orders', scope));
  },

  async updateOrderStatus(orderId: string, status: string, cashCollected?: boolean): Promise<any> {
    return apiRequest(`/orders/${orderId}/status`, {
      method: 'PATCH',
      body: JSON.stringify({ status, cash_collected: cashCollected }),
    });
  },

  async godModeCancelOrder(
    orderId: string,
    reason?: string,
    autoRefund: boolean = true,
    responsibility?: string,
    markAbusive: boolean = false
  ): Promise<any> {
    const qs = new URLSearchParams({
      reason: reason || 'Admin Cancel',
      auto_refund: String(autoRefund),
      mark_abusive: String(Boolean(markAbusive)),
    });
    if (responsibility) qs.set('responsibility', responsibility);
    return apiRequest(`/orders/${orderId}/god-mode/cancel?${qs.toString()}`, {
      method: 'POST',
    });
  },

  async godModeIssueRefund(orderId: string, amount: number, reason?: string): Promise<any> {
    return apiRequest(`/orders/${orderId}/god-mode/refund`, {
      method: 'POST',
      body: JSON.stringify({ amount, reason: reason || 'God Mode instant refund' }),
    });
  },

  async godModeReassignRunner(orderId: string, runnerId: string, notes?: string): Promise<any> {
    return apiRequest(`/orders/${orderId}/god-mode/reassign-runner`, {
      method: 'POST',
      body: JSON.stringify({ runner_id: runnerId, notes }),
    });
  },

  async godModeOverrideStock(orderId: string, productId: string, isAvailable: boolean, priceOverride?: number): Promise<any> {
    return apiRequest(`/orders/${orderId}/god-mode/override-stock`, {
      method: 'POST',
      body: JSON.stringify({ product_id: productId, is_available: isAvailable, price_override: priceOverride }),
    });
  },

  // Module 4: Live Map Tracking & Heatmaps
  async getMapRiders(scope?: AdminDataScope): Promise<RiderMapPin[]> {
    return apiRequest<RiderMapPin[]>(withScope('/map/riders', scope));
  },

  async pingRiderLocation(runnerId: string, lat: number, lng: number, status: string = 'IDLE'): Promise<any> {
    return apiRequest(`/map/riders/${runnerId}/ping`, {
      method: 'POST',
      body: JSON.stringify({ latitude: lat, longitude: lng, status }),
    });
  },

  async getDemandHeatmaps(scope?: AdminDataScope): Promise<DemandHeatmapZone[]> {
    return apiRequest<DemandHeatmapZone[]>(withScope('/map/heatmaps', scope));
  },

  async notifyRidersToRedZone(zoneName: string, lat: number, lng: number, message?: string): Promise<any> {
    return apiRequest('/map/heatmaps/notify-riders', {
      method: 'POST',
      body: JSON.stringify({ zone_name: zoneName, latitude: lat, longitude: lng, message }),
    });
  },

  // Module 5: Financials & Ledger (Settlements)
  async getSettlements(scope?: AdminDataScope): Promise<SettlementLedger> {
    return apiRequest<SettlementLedger>(withScope('/settlements', scope));
  },

  async getCodReconciliation(scope?: AdminDataScope): Promise<CodReconciliationItem[]> {
    return apiRequest<CodReconciliationItem[]>(withScope('/settlements/cod', scope));
  },

  async recordCodDeposit(runnerId: string, amount: number, receiptReference?: string, notes?: string): Promise<any> {
    return apiRequest('/settlements/cod-deposit', {
      method: 'POST',
      body: JSON.stringify({ runner_id: runnerId, amount, receipt_reference: receiptReference, notes }),
    });
  },

  async recordManualPayout(payload: {
    partner_type: 'vendor' | 'runner';
    partner_id: string;
    amount: number;
    payment_method: string;
    transaction_reference: string;
    payment_date?: string;
    notes?: string;
  }): Promise<any> {
    return apiRequest('/settlements/record-payout', {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  },

  async getPayoutHistory(partnerType?: string, partnerId?: string, scope?: AdminDataScope): Promise<any[]> {
    const params = new URLSearchParams();
    if (partnerType) params.append('partner_type', partnerType);
    if (partnerId) params.append('partner_id', partnerId);
    if (scope) params.append('scope', scope);
    return apiRequest<any[]>(`/settlements/payout-history?${params.toString()}`);
  },

  getVendorPayoutsCsvUrl(): string {
    const token = getAdminToken() || '';
    return `${API_BASE}/settlements/payouts/vendor-csv`;
  },

  getRunnerPayoutsCsvUrl(): string {
    return `${API_BASE}/settlements/payouts/runner-csv`;
  },

  async downloadVendorPayoutsCsv(scope?: AdminDataScope): Promise<Blob> {
    const res = await fetch(`${API_BASE}${withScope('/settlements/payouts/vendor-csv', scope)}`, {
      headers: getAuthHeaders(),
    });
    if (!res.ok) {
      const err = await res.json().catch(() => ({ detail: 'Failed to download CSV' }));
      throw new Error(err.detail || 'Download forbidden');
    }
    return res.blob();
  },

  async downloadRunnerPayoutsCsv(scope?: AdminDataScope): Promise<Blob> {
    const res = await fetch(`${API_BASE}${withScope('/settlements/payouts/runner-csv', scope)}`, {
      headers: getAuthHeaders(),
    });
    if (!res.ok) {
      const err = await res.json().catch(() => ({ detail: 'Failed to download CSV' }));
      throw new Error(err.detail || 'Download forbidden');
    }
    return res.blob();
  },

  // Module 6: Catalog, Categories, Image Audit & Vendor Approvals
  resolveMediaUrl(url?: string | null): string {
    const raw = (url || '').trim();
    if (!raw) return '';
    if (raw.startsWith('http://') || raw.startsWith('https://')) return raw;
    if (raw.startsWith('/')) {
      const apiBase = getApiRoot().replace(/\/api\/v1$/, '');
      return `${apiBase}${raw}`;
    }
    return '';
  },

  async getCategories(): Promise<CategoryRecord[]> {
    return apiRequest<CategoryRecord[]>('/categories');
  },

  async createCategory(cat: Partial<CategoryRecord> & { id: string; name_en: string; name_hi: string }): Promise<CategoryRecord> {
    return apiRequest<CategoryRecord>('/categories', {
      method: 'POST',
      body: JSON.stringify(cat),
    });
  },

  async updateCategory(id: string, cat: Partial<CategoryRecord>): Promise<CategoryRecord> {
    return apiRequest<CategoryRecord>(`/categories/${encodeURIComponent(id)}`, {
      method: 'PUT',
      body: JSON.stringify(cat),
    });
  },

  async deleteCategory(id: string): Promise<any> {
    return apiRequest(`/categories/${encodeURIComponent(id)}`, { method: 'DELETE' });
  },

  async getCatalog(): Promise<CatalogItem[]> {
    return apiRequest<CatalogItem[]>('/catalog');
  },

  async uploadStudioPhoto(
    itemId: string,
    payload: {
      content_base64?: string;
      image_url?: string;
      padding_pct?: number;
      brightness?: number;
      contrast?: number;
      trim_white?: boolean;
    }
  ): Promise<{ catalog_item: CatalogItem; image_url: string; image_verified: boolean; image_source: string; storage: string }> {
    return apiRequest(`/catalog/${encodeURIComponent(itemId)}/studio-photo`, {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  },

  async uploadPendingSubmissionStudioPhoto(
    submissionId: string,
    payload: {
      content_base64?: string;
      image_url?: string;
      padding_pct?: number;
      brightness?: number;
      contrast?: number;
      trim_white?: boolean;
    }
  ): Promise<{ id: string; image_url: string; storage: string }> {
    return apiRequest(`/catalog/pending-submissions/${encodeURIComponent(submissionId)}/studio-photo`, {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  },

  async uploadCatalogImage(file: File): Promise<{ image_url: string; image_source: string; image_verified: boolean }> {
    const base64 = await new Promise<string>((resolve, reject) => {
      const reader = new FileReader();
      reader.onload = () => {
        const res = String(reader.result || '');
        const idx = res.indexOf(',');
        resolve(idx >= 0 ? res.slice(idx + 1) : res);
      };
      reader.onerror = () => reject(new Error('Failed to read image file'));
      reader.readAsDataURL(file);
    });
    return apiRequest('/catalog/upload-image', {
      method: 'POST',
      body: JSON.stringify({
        filename: file.name || 'catalog.jpg',
        content_base64: base64,
      }),
    });
  },

  async addCatalogItem(item: CatalogItem): Promise<CatalogItem> {
    return apiRequest<CatalogItem>('/catalog', {
      method: 'POST',
      body: JSON.stringify({
        id: item.id,
        name_en: item.name_en,
        name_hi: item.name_hi,
        category: item.category,
        subcategory: item.subcategory || null,
        brand: item.brand || null,
        variant: item.variant || null,
        permitted_variants: item.permitted_variants || [],
        sku_barcode: item.sku_barcode || null,
        standard_unit: item.standard_unit || item.default_unit || '1 kg',
        suggested_price: item.suggested_price || item.suggested_mrp || 50,
        image_url: item.image_url || '',
        tags: item.tags || null,
        aliases: item.aliases || null,
        image_verified: item.image_verified ?? true,
        is_active: item.is_active ?? true,
      }),
    });
  },

  async updateCatalogItem(id: string, item: Partial<CatalogItem>): Promise<CatalogItem> {
    return apiRequest<CatalogItem>(`/catalog/${id}`, {
      method: 'PUT',
      body: JSON.stringify({
        ...item,
        standard_unit: item.standard_unit || item.default_unit,
        suggested_price: item.suggested_price ?? item.suggested_mrp,
      }),
    });
  },

  async deleteCatalogItem(id: string): Promise<any> {
    return apiRequest(`/catalog/${id}`, { method: 'DELETE' });
  },

  async getCatalogImageIssues(scope?: AdminDataScope): Promise<CatalogImageIssuesReport> {
    return apiRequest<CatalogImageIssuesReport>(withScope('/catalog/image-issues', scope));
  },

  async getPendingVendorProducts(
    statusFilter: string = 'pending_review',
    scope?: AdminDataScope
  ): Promise<PendingVendorProduct[]> {
    return apiRequest<PendingVendorProduct[]>(
      withScope(`/vendor-products/pending?status_filter=${encodeURIComponent(statusFilter)}`, scope)
    );
  },

  async reviewVendorProduct(
    productId: string,
    payload: {
      status: 'approved' | 'rejected' | 'pending_review' | 'APPROVED' | 'REJECTED' | 'PENDING_APPROVAL';
      notes?: string;
      rejection_reason?: string;
      admin_markup_override?: number;
      clear_admin_markup_override?: boolean;
      mrp?: number;
      image_url?: string;
      image_verified?: boolean;
      promote_to_catalog?: boolean;
      category?: string;
      brand?: string;
    }
  ): Promise<PendingVendorProduct> {
    return apiRequest<PendingVendorProduct>(`/vendor-products/${encodeURIComponent(productId)}/review`, {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  },

  async setStoreReviewLock(storeId: string, requireFullProductReview: boolean): Promise<{ store_id: string; shop_name: string; require_full_product_review: boolean }> {
    return apiRequest(`/stores/${encodeURIComponent(storeId)}/review-lock`, {
      method: 'PATCH',
      body: JSON.stringify({ require_full_product_review: requireFullProductReview }),
    });
  },

  async getSettings(): Promise<PlatformSettings> {
    return apiRequest<PlatformSettings>('/settings');
  },

  async updateSettings(settings: Partial<PlatformSettings>): Promise<any> {
    return apiRequest('/settings', {
      method: 'PATCH',
      body: JSON.stringify(settings),
    });
  },

  async getPromos(): Promise<PromoCodeItem[]> {
    return apiRequest<PromoCodeItem[]>('/pricing/promos');
  },

  async createPromo(code: string, discountPct: number, minOrder: number = 99, maxDiscount: number = 100): Promise<any> {
    return apiRequest('/pricing/promos', {
      method: 'POST',
      body: JSON.stringify({
        code,
        discount_pct: discountPct,
        min_order_value: minOrder,
        max_discount: maxDiscount,
      }),
    });
  },

  // Secondary Modules: Customers, Tickets, Audit Logs, Refunds
  async getCustomers(scope?: AdminDataScope): Promise<CustomerItem[]> {
    return apiRequest<CustomerItem[]>(withScope('/customers', scope));
  },

  async getTickets(category?: string, status?: string, scope?: AdminDataScope): Promise<SupportTicketItem[]> {
    const params = new URLSearchParams();
    if (category) params.append('category', category);
    if (status) params.append('status', status);
    if (scope) params.append('scope', scope);
    return apiRequest<SupportTicketItem[]>(`/tickets?${params.toString()}`);
  },

  async replyTicket(ticketId: string, message: string): Promise<any> {
    return apiRequest(`/tickets/${ticketId}/reply`, {
      method: 'POST',
      body: JSON.stringify({ message }),
    });
  },

  async updateTicketStatus(ticketId: string, status: 'OPEN' | 'RESOLVED' | 'CLOSED', notes?: string): Promise<any> {
    return apiRequest(`/tickets/${ticketId}`, {
      method: 'PATCH',
      body: JSON.stringify({ status, resolution_notes: notes }),
    });
  },

  async getAuditLogs(
    filters?: { action?: string; target_type?: string; actor_id?: string },
    scope?: AdminDataScope
  ): Promise<AuditLogItem[]> {
    const qs = new URLSearchParams();
    if (filters?.action) qs.set('action', filters.action);
    if (filters?.target_type) qs.set('target_type', filters.target_type);
    if (filters?.actor_id) qs.set('actor_id', filters.actor_id);
    if (scope) qs.set('scope', scope);
    const suffix = qs.toString() ? `?${qs.toString()}` : '';
    return apiRequest<AuditLogItem[]>(`/audit-logs${suffix}`);
  },

  async getRefunds(scope?: AdminDataScope): Promise<any[]> {
    return apiRequest<any[]>(withScope('/refunds', scope));
  },

  async syncRefundStatus(refundId: string): Promise<any> {
    return apiRequest(`/refunds/${encodeURIComponent(refundId)}/sync-status`, {
      method: 'POST',
    });
  },

  async getCustomerFraudProfile(userId: string): Promise<any> {
    return apiRequest(`/customers/${encodeURIComponent(userId)}/fraud-profile`);
  },

  async recordCustomerOffence(
    userId: string,
    payload: { order_id?: string; reason_code: string; notes?: string }
  ): Promise<any> {
    return apiRequest(`/customers/${encodeURIComponent(userId)}/record-offence`, {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  },

  async overrideCustomerFraud(
    userId: string,
    payload: {
      action: 'CLEAR_WARNINGS' | 'RESTORE_COD' | 'RESTORE_ALL' | 'DISABLE_COD' | 'TEMP_RESTRICT' | 'CONFIRM_PERMANENT_BAN';
      notes?: string;
      restricted_days?: number;
    }
  ): Promise<any> {
    return apiRequest(`/customers/${encodeURIComponent(userId)}/override`, {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  },

  async getPartnerAdjustments(
    filters?: { partner_type?: string; partner_id?: string; order_id?: string },
    scope?: AdminDataScope
  ): Promise<any[]> {
    const qs = new URLSearchParams();
    if (filters?.partner_type) qs.set('partner_type', filters.partner_type);
    if (filters?.partner_id) qs.set('partner_id', filters.partner_id);
    if (filters?.order_id) qs.set('order_id', filters.order_id);
    if (scope) qs.set('scope', scope);
    const suffix = qs.toString() ? `?${qs.toString()}` : '';
    return apiRequest<any[]>(`/partners/adjustments${suffix}`);
  },

  async createPartnerAdjustment(payload: {
    partner_type: 'vendor' | 'runner';
    partner_id: string;
    adjustment_type: string;
    amount: number;
    order_id?: string;
    return_request_id?: string;
    responsibility?: string;
    reason: string;
    notes?: string;
  }): Promise<any> {
    return apiRequest('/partners/adjustments', {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  },

  async getPendingCatalogSubmissions(statusFilter: string = 'pending'): Promise<any[]> {
    return apiRequest(`/catalog/pending-submissions?status_filter=${encodeURIComponent(statusFilter)}`);
  },

  async publishPendingCatalogSubmission(
    submissionId: string,
    payload: {
      name_en?: string;
      name_hi?: string;
      brand?: string;
      category_key?: string;
      pack_size?: string;
      reference_mrp?: number;
      image_url?: string;
      crop_pad_image?: boolean;
    }
  ): Promise<any> {
    return apiRequest(`/catalog/pending-submissions/${encodeURIComponent(submissionId)}/publish`, {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  },

  async dismissPendingCatalogSubmission(submissionId: string): Promise<any> {
    return apiRequest(`/catalog/pending-submissions/${encodeURIComponent(submissionId)}/dismiss`, {
      method: 'POST',
    });
  },

  async importCatalogCsv(csvText: string): Promise<{ total_rows: number; inserted: number; updated: number; skipped: number; errors: any[] }> {
    return apiRequest('/catalog/import-csv', {
      method: 'POST',
      body: JSON.stringify({ csv_text: csvText }),
    });
  },

  async getCategoryMarkupRules(): Promise<any[]> {
    return apiRequest<any[]>('/pricing/markup-rules');
  },

  async updateCategoryMarkupRule(
    categoryKey: string,
    payload: {
      mrp_mode: 'required' | 'optional' | 'hidden';
      allow_below_mrp_markup: boolean;
      min_mrp_gap: number;
      slabs_json: string;
      review_mode: 'auto' | 'flagged' | 'always';
      review_price_threshold?: number | null;
      display_name?: string;
      is_active: boolean;
    }
  ): Promise<any> {
    return apiRequest(`/pricing/markup-rules/${encodeURIComponent(categoryKey)}`, {
      method: 'PUT',
      body: JSON.stringify(payload),
    });
  },

  async getCategoryPricingRules(): Promise<any[]> {
    return apiRequest<any[]>('/pricing/category-rules');
  },

  async updateCategoryPricingRule(
    categoryId: string,
    payload: {
      markup_pct: number;
      max_markup_amount?: number | null;
      return_window_hours: number;
      return_resolution: string;
      uses_existing_grocery_rules?: boolean;
    }
  ): Promise<any> {
    return apiRequest(`/pricing/category-rules/${encodeURIComponent(categoryId)}`, {
      method: 'PUT',
      body: JSON.stringify(payload),
    });
  },

  async getAdminReturns(scope?: AdminDataScope): Promise<any[]> {
    return apiRequest<any[]>(withScope('/returns', scope));
  },

  async adminReturnDecision(
    returnId: string,
    payload: {
      decision: 'APPROVED' | 'REJECTED';
      runner_id?: string;
      admin_notes?: string;
      rejection_reason?: string;
      auto_execute_refund?: boolean;
      responsibility?: string;
      responsibility_notes?: string;
      runner_compensation_amount?: number;
    }
  ): Promise<any> {
    return apiRequest(`/returns/${encodeURIComponent(returnId)}/decision`, {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  },

  async adminExecuteReturnRefund(
    returnId: string,
    payload?: {
      amount?: number;
      reason?: string;
      manual_refund_reference?: string;
      manual_refund_method?: string;
      admin_notes?: string;
      responsibility?: string;
      responsibility_notes?: string;
    }
  ): Promise<any> {
    return apiRequest(`/returns/${encodeURIComponent(returnId)}/execute-refund`, {
      method: 'POST',
      body: JSON.stringify(payload || {}),
    });
  },

  // Real-Time WebSocket & Supabase Realtime Listener
  connectOperationsWebSocket(
    onMessage: (msg: any) => void,
    onError?: (err: any) => void
  ): () => void {
    const token = getAdminToken();
    if (!token || isJwtExpired(token)) {
      clearAdminToken();
      if (typeof window !== 'undefined') {
        window.dispatchEvent(
          new CustomEvent('gb-admin-unauthorized', { detail: { reason: 'expired' } })
        );
      }
      return () => {};
    }

    const baseWsUrl = API_BASE.replace(/^http/, 'ws');
    const wsUrl = `${baseWsUrl}/ws?token=${encodeURIComponent(token)}`;

    let socket: WebSocket | null = null;
    let isClosedExplicitly = false;
    let reconnectTimer: number | null = null;
    let supabaseChannel: any = null;

    const connect = () => {
      if (isClosedExplicitly) return;
      if (isJwtExpired(token)) {
        clearAdminToken();
        if (typeof window !== 'undefined') {
          window.dispatchEvent(
            new CustomEvent('gb-admin-unauthorized', { detail: { reason: 'expired' } })
          );
        }
        return;
      }
      try {
        socket = new WebSocket(wsUrl);
        socket.onmessage = (event) => {
          try {
            const data = JSON.parse(event.data);
            onMessage(data);
          } catch {}
        };
        socket.onerror = (err) => {
          if (onError) onError(err);
        };
        socket.onclose = (event) => {
          if (isClosedExplicitly) return;
          if (event.code === 1008 || isJwtExpired(token)) {
            clearAdminToken();
            if (typeof window !== 'undefined') {
              window.dispatchEvent(
                new CustomEvent('gb-admin-unauthorized', { detail: { reason: 'expired' } })
              );
            }
            return;
          }
          reconnectTimer = window.setTimeout(connect, 4000); // Auto reconnect for transient network drops only
        };
      } catch (e) {
        if (onError) onError(e);
      }
    };

    connect();

    // Native Supabase Realtime live sync across devices
    try {
      const sbClient = createClient(SUPABASE_URL, SUPABASE_ANON_KEY);
      supabaseChannel = sbClient
        .channel('super_admin_live_feed')
        .on('postgres_changes', { event: '*', schema: 'public', table: 'orders' }, (payload: any) => {
          onMessage({
            type: 'ORDER_STATUS_UPDATED',
            data: payload.new || payload.old || payload,
          });
        })
        .subscribe();
    } catch (e) {
      console.warn('Supabase Realtime subscription notice:', e);
    }

    return () => {
      isClosedExplicitly = true;
      if (reconnectTimer !== null) {
        clearTimeout(reconnectTimer);
      }
      if (socket) {
        socket.close();
      }
      if (supabaseChannel) {
        try {
          supabaseChannel.unsubscribe();
        } catch {}
      }
    };
  },
};
