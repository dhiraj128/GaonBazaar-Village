// Unified typed REST client for Apna GaonBazaar Customer, Vendor & Runner Web Portals.
// Aligns 1:1 with the production FastAPI backend and Flutter apps.

export type PortalRole = 'customer' | 'vendor' | 'runner';
export type PortalLang = 'hi' | 'en';

export const DEFAULT_COORDS = {
  lat: 26.2315,
  lng: 85.361,
  village: 'Chaturshi',
  block: 'Minapur',
  district: 'Muzaffarpur',
  state: 'Bihar',
  pin_code: '843109',
  label: 'Chaturshi / Minapur, Muzaffarpur',
} as const;

export const MAX_DELIVERY_RADIUS_KM = 8.0;
export const PLATFORM_FEE_INR = 3;
export const COD_HANDLING_FEE_INR = 10;

export const DEFAULT_API_BASE = 'https://gaonbazaar-village.onrender.com/api/v1';

export function getPortalApiBase(): string {
  if (typeof window !== 'undefined') {
    try {
      const params = new URLSearchParams(window.location.search);
      if (params.get('api') === 'local') {
        return 'http://127.0.0.1:8000/api/v1';
      }
    } catch {
      // Ignore query parse failures
    }
  }
  const envUrl = (import.meta.env.VITE_API_BASE_URL as string | undefined)?.trim();
  if (envUrl) return envUrl.replace(/\/+$/, '');
  return DEFAULT_API_BASE;
}

export function getApiOrigin(): string {
  const base = getPortalApiBase();
  return base.replace(/\/api\/v1\/?$/, '');
}

export function getWsBase(): string {
  return getApiOrigin().replace(/^https:/i, 'wss:').replace(/^http:/i, 'ws:');
}

export function resolveMediaUrl(rawUrl?: string | null): string {
  const url = (rawUrl || '').trim();
  if (!url) return '';
  const upper = url.toUpperCase();
  if (
    upper === 'MISSING' ||
    upper === 'NONE' ||
    upper === 'NULL' ||
    url.includes('images.unsplash.com') ||
    url.includes('via.placeholder.com')
  ) {
    return '';
  }
  if (url.startsWith('data:') || url.startsWith('blob:') || url.startsWith('http://') || url.startsWith('https://')) {
    return url;
  }
  if (url.startsWith('/')) {
    return `${getApiOrigin()}${url}`;
  }
  return `${getApiOrigin()}/${url}`;
}

export function formatInr(amount?: number | string | null): string {
  const n = typeof amount === 'number' ? amount : Number(amount || 0);
  if (!Number.isFinite(n)) return '₹0';
  return Number.isInteger(n) ? `₹${n}` : `₹${n.toFixed(2)}`;
}

export function calculateDeliveryFeeClient(distanceKm?: number | null): number {
  if (distanceKm == null || !Number.isFinite(distanceKm)) return 15;
  if (distanceKm <= 2.0) return 15;
  if (distanceKm <= 4.0) return 20;
  if (distanceKm <= 6.0) return 25;
  return 35;
}

export function haversineDistanceKm(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const toRad = (d: number) => (d * Math.PI) / 180;
  const R = 6371;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

export function isValidIndianMobile(raw: string): string | null {
  const digits = raw.replace(/\D/g, '');
  const clean = digits.length === 12 && digits.startsWith('91') ? digits.slice(2) : digits;
  if (/^[6-9]\d{9}$/.test(clean)) return clean;
  return null;
}

// ---------------------------------------------------------------------------
// Role-isolated Safe LocalStorage Persistence
// ---------------------------------------------------------------------------

export function safeReadJson<T>(key: string, fallback: T): T {
  if (typeof window === 'undefined') return fallback;
  try {
    const raw = window.localStorage.getItem(key);
    if (!raw) return fallback;
    return JSON.parse(raw) as T;
  } catch {
    try {
      window.localStorage.removeItem(key);
    } catch {
      // ignore storage quota/access issues
    }
    return fallback;
  }
}

export function safeWriteJson(key: string, value: unknown): void {
  if (typeof window === 'undefined') return;
  try {
    if (value === null || value === undefined) {
      window.localStorage.removeItem(key);
    } else {
      window.localStorage.setItem(key, JSON.stringify(value));
    }
  } catch {
    // ignore storage errors
  }
}

export function safeGetItem(key: string): string | null {
  if (typeof window === 'undefined') return null;
  try {
    return window.localStorage.getItem(key);
  } catch {
    return null;
  }
}

export function safeSetItem(key: string, value: string | null): void {
  if (typeof window === 'undefined') return;
  try {
    if (value === null) {
      window.localStorage.removeItem(key);
    } else {
      window.localStorage.setItem(key, value);
    }
  } catch {
    // ignore
  }
}

const ROLE_KEYS: Record<
  PortalRole,
  { token: string; refresh: string; user: string; lang: string; authFlag: string }
> = {
  customer: {
    token: 'gb_customer_token',
    refresh: 'gb_customer_refresh_token',
    user: 'gb_customer_user',
    lang: 'gb_customer_lang',
    authFlag: 'gb_customer_authenticated',
  },
  vendor: {
    token: 'gb_vendor_token',
    refresh: 'gb_vendor_refresh_token',
    user: 'gb_vendor_user',
    lang: 'gb_vendor_lang',
    authFlag: 'gb_vendor_authenticated',
  },
  runner: {
    token: 'gb_runner_token',
    refresh: 'gb_runner_refresh_token',
    user: 'gb_runner_user',
    lang: 'gb_runner_lang',
    authFlag: 'gb_runner_authenticated',
  },
};

export interface PortalUser {
  id: string;
  phone: string;
  name?: string | null;
  email?: string | null;
  role: string;
  preferred_language?: string;
  is_active?: boolean;
  aadhaar_verified?: boolean;
  manual_kyc_submitted?: boolean;
  kyc_status?: string;
  verified_identity_name?: string | null;
  masked_aadhaar?: string | null;
  aadhaar_dob?: string | null;
  payout_account_verified?: boolean;
  avatar_url?: string | null;
}

export function getRoleLang(role: PortalRole): PortalLang {
  const saved = safeGetItem(ROLE_KEYS[role].lang);
  if (saved === 'en' || saved === 'hi') return saved;
  return 'hi';
}

export function hasSavedRoleLang(role: PortalRole): boolean {
  const saved = safeGetItem(ROLE_KEYS[role].lang);
  return saved === 'en' || saved === 'hi';
}

export function setRoleLang(role: PortalRole, lang: PortalLang): void {
  safeSetItem(ROLE_KEYS[role].lang, lang);
  if (role === 'customer') {
    safeSetItem('gb_lang', lang);
  }
}

export function getRoleToken(role: PortalRole): string | null {
  return safeGetItem(ROLE_KEYS[role].token) || (role === 'customer' ? safeGetItem('gb_customer_jwt') : null);
}

export function getRoleRefreshToken(role: PortalRole): string | null {
  return safeGetItem(ROLE_KEYS[role].refresh);
}

export function hasRoleSession(role: PortalRole): boolean {
  return Boolean(getRoleToken(role) || getRoleRefreshToken(role));
}

export function getRoleUser(role: PortalRole): PortalUser | null {
  return safeReadJson<PortalUser | null>(ROLE_KEYS[role].user, null);
}

export function updateRoleUserCache(role: PortalRole, user: PortalUser | null): void {
  safeWriteJson(ROLE_KEYS[role].user, user);
}

export function saveRoleSession(
  role: PortalRole,
  data: { access_token: string; refresh_token?: string | null; user?: PortalUser | null }
): void {
  const keys = ROLE_KEYS[role];
  safeSetItem(keys.token, data.access_token);
  if (data.refresh_token) safeSetItem(keys.refresh, data.refresh_token);
  if (data.user) safeWriteJson(keys.user, data.user);
  safeSetItem(keys.authFlag, 'true');

  if (role === 'customer') {
    safeSetItem('gb_customer_logged_in', 'true');
    safeSetItem('gb_auth_authenticated', 'true');
    safeSetItem('gb_customer_jwt', data.access_token);
    if (data.user?.phone) safeSetItem('gb_customer_phone', data.user.phone);
  }
}

export function clearRoleSession(role: PortalRole): void {
  const keys = ROLE_KEYS[role];
  safeSetItem(keys.token, null);
  safeSetItem(keys.refresh, null);
  safeSetItem(keys.user, null);
  safeSetItem(keys.authFlag, null);
  if (role === 'customer') {
    safeSetItem('gb_customer_logged_in', null);
    safeSetItem('gb_auth_authenticated', null);
    safeSetItem('gb_customer_jwt', null);
    safeSetItem('gb_customer_phone', null);
  } else if (role === 'vendor') {
    safeSetItem('gb_vendor_store', null);
  } else if (role === 'runner') {
    safeSetItem('gb_runner_profile', null);
  }
}

// ---------------------------------------------------------------------------
// Core HTTP Request + Refresh Handler
// ---------------------------------------------------------------------------

export class ApiError extends Error {
  status: number;
  detail: string;
  constructor(status: number, detail: string) {
    super(detail);
    this.name = 'ApiError';
    this.status = status;
    this.detail = detail;
  }
}

export function extractErrorMessage(body: unknown, statusCode: number): string {
  if (!body) return `Request failed (${statusCode})`;
  if (typeof body === 'string') return body;
  if (typeof body === 'object') {
    const obj = body as Record<string, unknown>;
    const detail = obj.detail ?? obj.message ?? obj.error;
    if (typeof detail === 'string') return detail;
    if (Array.isArray(detail) && detail.length > 0) {
      const first = detail[0] as Record<string, unknown>;
      if (first && typeof first.msg === 'string') return first.msg;
    }
  }
  return `Request failed (${statusCode})`;
}

const refreshInFlight: Partial<Record<PortalRole, Promise<string | null>>> = {};

function emitSessionRevoked(role: PortalRole): void {
  if (typeof window !== 'undefined') {
    window.dispatchEvent(new CustomEvent('gb-session-revoked', { detail: { role } }));
  }
}

async function tryRefreshAccessToken(role: PortalRole): Promise<string | null> {
  if (refreshInFlight[role]) {
    return refreshInFlight[role]!;
  }
  const refresh = getRoleRefreshToken(role);
  if (!refresh) {
    clearRoleSession(role);
    emitSessionRevoked(role);
    return null;
  }

  const task = (async (): Promise<string | null> => {
    try {
      const res = await fetch(`${getPortalApiBase()}/auth/refresh`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ refresh_token: refresh }),
      });
      if (!res.ok) {
        if (res.status === 401 || res.status === 403 || res.status === 404) {
          clearRoleSession(role);
          emitSessionRevoked(role);
        }
        return null;
      }
      const data = (await res.json()) as {
        access_token?: string;
        refresh_token?: string;
        user?: PortalUser;
      };
      if (data.access_token) {
        saveRoleSession(role, {
          access_token: data.access_token,
          refresh_token: data.refresh_token || refresh,
          user: data.user || getRoleUser(role),
        });
        return data.access_token;
      }
      return null;
    } catch {
      return null;
    } finally {
      delete refreshInFlight[role];
    }
  })();

  refreshInFlight[role] = task;
  return task;
}

export async function apiFetch<T>(
  role: PortalRole,
  path: string,
  options: RequestInit & { auth?: boolean; skipRefresh?: boolean } = {}
): Promise<T> {
  const { auth = true, skipRefresh = false, headers: customHeaders, ...rest } = options;
  const url = path.startsWith('http') ? path : `${getPortalApiBase()}${path.startsWith('/') ? '' : '/'}${path}`;
  const isFormData = typeof FormData !== 'undefined' && rest.body instanceof FormData;

  const buildHeaders = (tok: string | null): Record<string, string> => {
    const h: Record<string, string> = {};
    if (!isFormData) {
      h['Content-Type'] = 'application/json';
    }
    if (customHeaders && !(customHeaders instanceof Headers)) {
      Object.assign(h, customHeaders);
    }
    if (auth && tok) {
      h['Authorization'] = `Bearer ${tok}`;
    }
    return h;
  };

  let token = auth ? getRoleToken(role) : null;
  if (auth && !token && !skipRefresh && getRoleRefreshToken(role)) {
    token = await tryRefreshAccessToken(role);
  }
  let res = await fetch(url, { ...rest, headers: buildHeaders(token) });

  if (res.status === 401 && auth && !skipRefresh) {
    const refreshed = await tryRefreshAccessToken(role);
    if (refreshed) {
      token = refreshed;
      res = await fetch(url, { ...rest, headers: buildHeaders(token) });
    }
  }

  let parsed: unknown = null;
  const text = await res.text();
  if (text) {
    try {
      parsed = JSON.parse(text);
    } catch {
      parsed = text;
    }
  }

  if (!res.ok) {
    throw new ApiError(res.status, extractErrorMessage(parsed, res.status));
  }
  return parsed as T;
}

// ---------------------------------------------------------------------------
// Domain Data Interfaces (aligned 1:1 with backend Pydantic schemas)
// ---------------------------------------------------------------------------

export interface CategoryItem {
  id: string;
  name_en: string;
  name_hi: string;
  icon_key?: string;
  image_url?: string | null;
  subcategories?: string[];
  sort_order?: number;
  is_active?: boolean;
}

export interface StoreItem {
  id: string;
  owner_id: string;
  shop_name: string;
  owner_name: string;
  category: string;
  latitude: number;
  longitude: number;
  village: string;
  panchayat?: string | null;
  landmark?: string | null;
  block: string;
  district: string;
  state?: string | null;
  pin_code?: string | null;
  is_online: boolean;
  is_approved: boolean;
  onboarding_submitted?: boolean;
  rejection_reason?: string | null;
  kyc_status?: string;
  aadhaar_verified?: boolean;
  manual_kyc_submitted?: boolean;
  is_suspended?: boolean;
  is_featured?: boolean;
  rating: number;
  banner_url?: string | null;
  upi_id?: string | null;
  payout_method?: string | null;
  payout_verification_status?: string | null;
  payout_account_summary?: string | null;
  fssai_license?: string | null;
  gst_number?: string | null;
  distance_km?: number | null;
  is_serviceable?: boolean;
}

export interface ProductItem {
  id: string;
  store_id: string;
  global_product_id?: string | null;
  name_en: string;
  name_hi: string;
  category: string;
  subcategory?: string | null;
  brand?: string | null;
  variant?: string | null;
  sku_barcode?: string | null;
  unit: string;
  price: number;
  mrp?: number | null;
  vendor_price?: number | null;
  customer_price?: number | null;
  item_margin?: number | null;
  image_url?: string | null;
  in_stock: boolean;
  stock_quantity: number;
  approval_status?: string;
  image_status?: string;
  is_master_linked?: boolean;
  admin_review_notes?: string | null;
}

export interface GlobalCatalogProduct {
  id: string;
  name_en: string;
  name_hi: string;
  category: string;
  subcategory?: string | null;
  brand?: string | null;
  variant?: string | null;
  sku_barcode?: string | null;
  default_unit: string;
  mrp?: number | null;
  reference_price?: number | null;
  image_url?: string | null;
  tags?: string | null;
}

export interface AddressItem {
  id: string;
  user_id?: string;
  title: string;
  recipient_name: string;
  phone: string;
  latitude: number;
  longitude: number;
  village: string;
  tola?: string | null;
  house_number?: string | null;
  street?: string | null;
  panchayat?: string | null;
  post_office?: string | null;
  landmark?: string | null;
  block: string;
  district: string;
  state: string;
  pin_code?: string | null;
  is_default: boolean;
}

export interface GeoSearchPlace {
  display_name?: string;
  name?: string;
  village?: string;
  town?: string;
  city?: string;
  block?: string;
  district?: string;
  state?: string;
  pin_code?: string;
  postcode?: string;
  latitude: number;
  longitude: number;
  lat?: number;
  lng?: number;
}

export interface ReverseGeoResponse {
  latitude: number;
  longitude: number;
  display_name?: string;
  village?: string;
  tola?: string;
  panchayat?: string;
  post_office?: string;
  landmark?: string;
  block?: string;
  district?: string;
  state?: string;
  pin_code?: string;
}

export interface CartPriceBreakdown {
  subtotal: number;
  delivery_fee?: number | null;
  platform_fee: number;
  cod_fee: number;
  total_amount: number;
  is_serviceable: boolean;
  distance_km?: number | null;
  estimated_arrival_minutes?: number | null;
  warning?: string | null;
}

export interface OrderItemLine {
  id: string;
  product_id: string;
  name_en: string;
  name_hi: string;
  unit: string;
  unit_price: number;
  quantity: number;
  total_price: number;
  mrp?: number | null;
  vendor_price?: number | null;
  customer_price?: number | null;
  image_url?: string | null;
}

export interface OrderTimelineEvent {
  status: string;
  title: string;
  description?: string | null;
  timestamp: string;
}

export interface OrderRecord {
  id: string;
  order_id?: string | null;
  customer_id: string;
  vendor_id?: string | null;
  delivery_village?: string | null;
  customer_name?: string | null;
  customer_phone?: string | null;
  store_id: string;
  store_name: string;
  store_phone?: string | null;
  runner_id?: string | null;
  runner_name?: string | null;
  runner_phone?: string | null;
  delivery_address: string;
  store_latitude?: number | null;
  store_longitude?: number | null;
  store_address?: string | null;
  delivery_latitude?: number | null;
  delivery_longitude?: number | null;
  distance_km?: number | null;
  cancellation_reason?: string | null;
  status: string;
  subtotal: number;
  delivery_fee: number;
  platform_fee: number;
  cod_fee: number;
  total_amount: number;
  payment_method: string;
  payment_status: string;
  collection_mode?: string | null;
  delivery_otp?: string | null;
  runner_payout?: number | null;
  placed_at: string;
  delivered_at?: string | null;
  cancel_until?: string | null;
  can_cancel?: boolean;
  cancel_seconds_remaining?: number;
  items?: OrderItemLine[];
  timeline?: OrderTimelineEvent[];
}

export interface OrderTrackingInfo {
  order_id: string;
  status: string;
  gps_status: string;
  is_live?: boolean;
  store_latitude?: number | null;
  store_longitude?: number | null;
  delivery_latitude?: number | null;
  delivery_longitude?: number | null;
  runner_latitude?: number | null;
  runner_longitude?: number | null;
  remaining_distance_km?: number | null;
  estimated_arrival_minutes?: number | null;
  runner_name?: string | null;
  runner_phone?: string | null;
  location_timestamp?: string | null;
  gps_age_seconds?: number | null;
}

export interface OrderMessage {
  id: string;
  order_id: string;
  sender_id: string;
  sender_role: string;
  message: string;
  created_at: string;
}

export interface VendorFinances {
  store_id: string;
  gross_sales: number;
  cod_gross_sales: number;
  online_gross_sales: number;
  cod_orders_count: number;
  online_orders_count: number;
  online_processing_deduction: number;
  online_processing_gst: number;
  total_online_deductions: number;
  total_sales: number;
  total_paid: number;
  unpaid_balance: number;
  payout_status: string;
  today_sales: number;
  weekly_sales: number;
  today_orders_count: number;
  commission_rate: number;
  commission_deducted: number;
  fee_label?: string;
  total_delivered_orders: number;
  upi_id?: string;
  payout_history: Array<{
    id: string;
    amount: number;
    payment_method?: string;
    transaction_reference?: string;
    payment_date?: string | null;
    notes?: string | null;
  }>;
  recent_settlements: Array<{
    order_id: string;
    date: string;
    gross_amount: string;
    deduction_amount: string;
    gst_amount: string;
    total_deduction: number;
    net_amount: string;
    payment_method: string;
    customer_payment_status: string;
    status: string;
  }>;
}

export interface RunnerProfile {
  id: string;
  user_id: string;
  full_name?: string | null;
  vehicle_type: string;
  vehicle_number?: string | null;
  is_online: boolean;
  is_approved: boolean;
  onboarding_submitted: boolean;
  rejection_reason?: string | null;
  is_suspended?: boolean;
  rating?: number;
  upi_id?: string | null;
  payout_method?: string | null;
  payout_verification_status?: string | null;
  payout_account_summary?: string | null;
  bank_account_configured?: boolean;
  has_payout_account?: boolean;
  kyc_status?: string;
  aadhaar_verified?: boolean;
  manual_kyc_submitted?: boolean;
  verified_identity_name?: string | null;
  today_earnings?: number;
  cash_to_remit?: number;
  completed_trips?: number;
  current_latitude?: number | null;
  current_longitude?: number | null;
  service_area_latitude?: number | null;
  service_area_longitude?: number | null;
  service_area_village?: string | null;
  service_area_panchayat?: string | null;
  service_area_block?: string | null;
  service_area_district?: string | null;
  service_area_state?: string | null;
  service_area_pin_code?: string | null;
  service_radius_km?: number;
}

export interface RunnerFinances {
  runner_id: string;
  total_delivery_earnings: number;
  total_paid: number;
  unpaid_balance: number;
  payout_status: string;
  today_earnings: number;
  weekly_earnings: number;
  total_deliveries_count: number;
  today_deliveries_count: number;
  cod_collected_total: number;
  cod_remitted_total: number;
  cash_collected_to_remit: number;
  upi_id?: string;
  payout_history: Array<{
    id: string;
    amount: number;
    payment_method?: string;
    transaction_reference?: string;
    payment_date?: string | null;
    notes?: string | null;
  }>;
  deposit_history: Array<{
    id: string;
    amount: number;
    receipt_reference?: string;
    deposited_at?: string | null;
    notes?: string | null;
  }>;
  trips: Array<{
    order_id: string;
    delivered_at?: string | null;
    store_name: string;
    customer_village: string;
    distance_km?: number | null;
    runner_payout: number;
    payment_method: string;
    cod_amount: number;
    customer_payment_status: string;
  }>;
}

export interface RationListRecord {
  id: string;
  user_id: string;
  name: string;
  is_active: boolean;
  created_at: string;
  updated_at: string;
  items: Array<{
    id: string;
    list_id: string;
    product_id?: string | null;
    product_name_en: string;
    product_name_hi?: string | null;
    unit: string;
    quantity: number;
    notes?: string | null;
  }>;
}

export interface AiMatchedProduct {
  id: string;
  name_en: string;
  name_hi: string;
  unit: string;
  price: number;
  image_url?: string;
  store_id?: string | null;
  store_name?: string | null;
  in_stock: boolean;
  stock_quantity: number;
}

export interface AiQueryResponse {
  intent: string;
  query: string;
  quantity: number;
  matched_product?: AiMatchedProduct | null;
  reply: string;
  reply_hi: string;
  reply_en: string;
  items?: Array<{ product: AiMatchedProduct; quantity: number }>;
  candidate_products?: AiMatchedProduct[];
  unavailable_items?: string[];
  follow_up_suggestions?: string[];
}

export interface PaymentGatewayStatus {
  online_enabled: boolean;
  cod_enabled: boolean;
  default_method: string;
  mode: string;
  is_live_mode: boolean;
  key_id?: string | null;
  merchant_name?: string;
  message?: string;
}

export interface SupportTicketItem {
  id: string;
  order_id?: string | null;
  category: string;
  subject: string;
  message: string;
  status: string;
  resolution_notes?: string | null;
  created_at: string;
  reply_count?: number;
}

export interface KycStatusResponse {
  kyc_status: string;
  aadhaar_verified?: boolean;
  manual_kyc_submitted?: boolean;
  name?: string | null;
  dob?: string | null;
  masked_aadhaar?: string | null;
}

export interface KycQrResponse {
  valid: boolean;
  status: string;
  kyc_status: string;
  verification_method: string;
  name: string;
  gender: string;
  dob: string;
  address: string;
  last_4_digits: string;
  masked_aadhaar: string;
  digital_signature_verified: boolean;
  message: string;
}

// ---------------------------------------------------------------------------
// High-Level Shared API Calls
// ---------------------------------------------------------------------------

export async function sendPhoneOtp(
  role: PortalRole,
  phone: string
): Promise<{ message: string; session_id?: string; expires_in?: number }> {
  return apiFetch(role, '/auth/otp/send', {
    method: 'POST',
    auth: false,
    body: JSON.stringify({ phone, role }),
  });
}

export async function verifyPhoneOtp(
  role: PortalRole,
  payload: {
    phone: string;
    otp: string;
    session_id?: string;
    preferred_language: PortalLang;
  }
): Promise<{ access_token: string; refresh_token?: string; user: PortalUser }> {
  const data = await apiFetch<{ access_token: string; refresh_token?: string; user: PortalUser }>(
    role,
    '/auth/otp/verify',
    {
      method: 'POST',
      auth: false,
      body: JSON.stringify({ ...payload, role }),
    }
  );
  saveRoleSession(role, data);
  return data;
}

export async function logoutRoleSession(role: PortalRole): Promise<void> {
  const refresh = safeGetItem(ROLE_KEYS[role].refresh);
  try {
    await apiFetch(role, '/auth/logout', {
      method: 'POST',
      skipRefresh: true,
      body: JSON.stringify({ refresh_token: refresh }),
    });
  } catch {
    // Clear local session regardless of network response
  } finally {
    clearRoleSession(role);
  }
}

export async function deleteAccountPermanently(role: PortalRole, reason: string): Promise<{ message?: string }> {
  const res = await apiFetch<{ message?: string }>(role, '/auth/me', {
    method: 'DELETE',
    body: JSON.stringify({ reason: reason || 'User requested self-service account deletion', confirm: true }),
  });
  clearRoleSession(role);
  return res;
}

export async function deactivateAccount(role: PortalRole, reason: string): Promise<{ message?: string }> {
  const res = await apiFetch<{ message?: string }>(role, '/privacy/deactivate', {
    method: 'POST',
    body: JSON.stringify({ reason: reason || 'User temporarily deactivated account' }),
  });
  clearRoleSession(role);
  return res;
}

export async function lookupIfscDetails(
  role: PortalRole,
  ifsc: string
): Promise<{ BANK?: string; BRANCH?: string; CITY?: string; STATE?: string; valid?: boolean }> {
  return apiFetch(role, `/payments/ifsc/${encodeURIComponent(ifsc.trim().toUpperCase())}`, {
    auth: false,
  });
}

export async function reverseGeocodeCoords(
  role: PortalRole,
  lat: number,
  lng: number
): Promise<ReverseGeoResponse> {
  return apiFetch(role, `/addresses/reverse-geocode?lat=${lat}&lng=${lng}`, { auth: false });
}

export async function searchGeoPlaces(
  role: PortalRole,
  query: string,
  lat?: number,
  lng?: number
): Promise<GeoSearchPlace[]> {
  const qs = new URLSearchParams({ q: query });
  if (lat != null && lng != null) {
    qs.set('lat', String(lat));
    qs.set('lng', String(lng));
  }
  const res = await apiFetch<GeoSearchPlace[] | { results?: GeoSearchPlace[] }>(
    role,
    `/addresses/search?${qs.toString()}`,
    { auth: false }
  );
  if (Array.isArray(res)) return res;
  if (res && Array.isArray(res.results)) return res.results;
  return [];
}

export function fileToBase64(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => {
      const result = String(reader.result || '');
      const idx = result.indexOf(',');
      resolve(idx >= 0 ? result.slice(idx + 1) : result);
    };
    reader.onerror = () => reject(new Error('Failed to read selected file'));
    reader.readAsDataURL(file);
  });
}
