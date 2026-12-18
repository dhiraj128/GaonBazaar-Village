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
  if (url.includes('/images/products/')) {
    return `/images/products/${url.split('/images/products/').pop()}`;
  }
  if (url.startsWith('/images/')) {
    return url;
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
  consecutive_abusive_cancels?: number;
  cod_disabled?: boolean;
  cod_disabled_reason?: string | null;
  cod_disabled_at?: string | null;
  ordering_restricted?: boolean;
  ordering_restriction_type?: string;
  ordering_restriction_reason?: string | null;
  ordering_restricted_until?: string | null;
  warnings_count?: number;
  is_pilot?: boolean;
  pilot_tag?: string | null;
  is_reviewer?: boolean;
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
  retryAfterSeconds?: number;
  isTimeout?: boolean;
  constructor(
    status: number,
    detail: string,
    options?: { retryAfterSeconds?: number; isTimeout?: boolean }
  ) {
    super(detail);
    this.name = 'ApiError';
    this.status = status;
    this.detail = detail;
    this.retryAfterSeconds = options?.retryAfterSeconds;
    this.isTimeout = options?.isTimeout;
  }
}

function localizedTimeoutMessage(lang: PortalLang): string {
  return lang === 'hi'
    ? 'सर्वर से प्रतिक्रिया में समय लग रहा है। कृपया पुनः प्रयास करें।'
    : 'Server response timeout. Please try again.';
}

async function fetchWithTimeout(
  input: RequestInfo | URL,
  init: RequestInit & { timeoutMs?: number } = {}
): Promise<Response> {
  const { timeoutMs = 20000, signal: outerSignal, ...rest } = init;
  if (typeof AbortController === 'undefined' || timeoutMs <= 0) {
    return fetch(input, { ...rest, signal: outerSignal });
  }
  const controller = new AbortController();
  let timedOut = false;
  let onOuterAbort: (() => void) | undefined;
  if (outerSignal) {
    if (outerSignal.aborted) {
      controller.abort();
    } else {
      onOuterAbort = () => controller.abort();
      outerSignal.addEventListener('abort', onOuterAbort, { once: true });
    }
  }
  const timer = window.setTimeout(() => {
    timedOut = true;
    controller.abort();
  }, timeoutMs);
  try {
    return await fetch(input, { ...rest, signal: controller.signal });
  } catch (err) {
    if (timedOut || (err instanceof Error && err.name === 'AbortError' && !outerSignal?.aborted)) {
      throw new ApiError(408, 'REQUEST_TIMEOUT', { isTimeout: true });
    }
    throw err;
  } finally {
    window.clearTimeout(timer);
    if (outerSignal && onOuterAbort) {
      outerSignal.removeEventListener('abort', onOuterAbort);
    }
  }
}

let lastBackendWarmOkAt = 0;
let warmUpInFlight: Promise<boolean> | null = null;

/** Non-blocking /health ping so Render cold starts wake before user clicks Send OTP. */
export async function warmUpPortalBackend(): Promise<boolean> {
  const now = Date.now();
  if (now - lastBackendWarmOkAt < 60_000) {
    return true;
  }
  if (warmUpInFlight) {
    return warmUpInFlight;
  }
  warmUpInFlight = (async () => {
    try {
      const res = await fetchWithTimeout(`${getApiOrigin()}/health`, {
        method: 'GET',
        timeoutMs: 25_000,
      });
      if (res.ok) {
        lastBackendWarmOkAt = Date.now();
        return true;
      }
      return false;
    } catch {
      return false;
    } finally {
      warmUpInFlight = null;
    }
  })();
  return warmUpInFlight;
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
      const res = await fetchWithTimeout(`${getPortalApiBase()}/auth/refresh`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ refresh_token: refresh }),
        timeoutMs: 15_000,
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
  options: RequestInit & { auth?: boolean; skipRefresh?: boolean; timeoutMs?: number } = {}
): Promise<T> {
  const { auth = true, skipRefresh = false, timeoutMs = 20_000, headers: customHeaders, ...rest } = options;
  const url = path.startsWith('http') ? path : `${getPortalApiBase()}${path.startsWith('/') ? '' : '/'}${path}`;
  const isFormData = typeof FormData !== 'undefined' && rest.body instanceof FormData;
  const roleLang = getRoleLang(role);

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
  let res: Response;
  try {
    res = await fetchWithTimeout(url, { ...rest, timeoutMs, headers: buildHeaders(token) });

    if (res.status === 401 && auth && !skipRefresh) {
      const refreshed = await tryRefreshAccessToken(role);
      if (refreshed) {
        token = refreshed;
        res = await fetchWithTimeout(url, { ...rest, timeoutMs, headers: buildHeaders(token) });
      }
    }
  } catch (err) {
    if (err instanceof ApiError && err.isTimeout) {
      throw new ApiError(408, localizedTimeoutMessage(roleLang), { isTimeout: true });
    }
    throw err;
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
    const retryAfterRaw = res.headers?.get?.('Retry-After');
    const retryAfterParsed = retryAfterRaw ? Number.parseInt(retryAfterRaw, 10) : NaN;
    throw new ApiError(res.status, extractErrorMessage(parsed, res.status), {
      retryAfterSeconds: Number.isFinite(retryAfterParsed) && retryAfterParsed > 0 ? retryAfterParsed : undefined,
    });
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
  markup_pct?: number;
  max_markup_amount?: number | null;
  return_window_hours?: number;
  return_resolution?: string;
  main_category_id?: string | null;
  main_category_en?: string | null;
  main_category_hi?: string | null;
  main_category_sort_order?: number | null;
}

export interface CustomerMainCategoryDef {
  id: string;
  name_en: string;
  name_hi: string;
  sort_order: number;
  memberIds: string[];
}

export const CUSTOMER_MAIN_CATEGORIES: CustomerMainCategoryDef[] = [
  { id: 'grocery_essentials', name_en: 'Grocery & Essentials', name_hi: 'किराना व दैनिक सामान', sort_order: 10, memberIds: ['Grocery', 'Snacks'] },
  { id: 'fruits_vegetables', name_en: 'Fruits & Vegetables', name_hi: 'फल व सब्ज़ियाँ', sort_order: 20, memberIds: ['Vegetables', 'Fruits'] },
  { id: 'dairy_milk', name_en: 'Dairy & Milk', name_hi: 'दूध व डेयरी', sort_order: 30, memberIds: ['Dairy'] },
  { id: 'food_restaurants', name_en: 'Food & Restaurants', name_hi: 'खाना व रेस्टोरेंट', sort_order: 40, memberIds: ['Food'] },
  { id: 'fashion_footwear', name_en: 'Fashion & Footwear', name_hi: 'कपड़े व फ़ुटवेयर', sort_order: 50, memberIds: ['Fashion', 'Footwear'] },
  { id: 'electronics_electricals', name_en: 'Electronics & Electricals', name_hi: 'इलेक्ट्रॉनिक्स व बिजली', sort_order: 60, memberIds: ['Mobiles', 'Laptops', 'Electronics', 'MobileAccessories', 'Electrical'] },
  { id: 'home_appliances', name_en: 'Home Appliances', name_hi: 'घरेलू उपकरण', sort_order: 70, memberIds: ['HomeAppliances'] },
  { id: 'beauty_personal_care', name_en: 'Beauty & Personal Care', name_hi: 'सौंदर्य व पर्सनल केयर', sort_order: 80, memberIds: ['Beauty', 'PersonalCare'] },
  { id: 'home_kitchen', name_en: 'Home & Kitchen', name_hi: 'घर व रसोई', sort_order: 90, memberIds: ['Kitchen', 'Household'] },
  { id: 'cleaning_laundry', name_en: 'Cleaning & Laundry', name_hi: 'सफ़ाई व लॉन्ड्री', sort_order: 100, memberIds: ['Cleaning'] },
  { id: 'stationery_school', name_en: 'Stationery & School Supplies', name_hi: 'स्टेशनरी व पढ़ाई', sort_order: 110, memberIds: ['Stationery'] },
  { id: 'puja_religious', name_en: 'Puja & Religious Items', name_hi: 'पूजा व धार्मिक सामग्री', sort_order: 120, memberIds: ['Pooja'] },
];

export function resolveMainCategoryIdForRaw(rawCategory?: string | null): string {
  const clean = (rawCategory || '').trim().toLowerCase();
  for (const grp of CUSTOMER_MAIN_CATEGORIES) {
    if (grp.id === clean || grp.memberIds.some((m) => m.toLowerCase() === clean)) {
      return grp.id;
    }
  }
  return 'grocery_essentials';
}

export interface ProductVariantItem {
  id: string;
  label: string;
  size?: string | null;
  colour?: string | null;
  design?: string | null;
  ram?: string | null;
  storage?: string | null;
  portion?: string | null;
  sku?: string | null;
  vendor_price: number;
  price: number;
  customer_price: number;
  item_margin?: number;
  mrp?: number | null;
  stock_quantity: number;
  in_stock: boolean;
  image_url?: string | null;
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
  is_payout_verified?: boolean;
  fssai_license?: string | null;
  fssai_verified?: boolean;
  supports_prepared_food?: boolean;
  default_prep_minutes?: number;
  gst_number?: string | null;
  gst_verification_status?: string | null;
  open_time?: string | null;
  close_time?: string | null;
  weekly_holidays?: string[];
  temporary_closed?: boolean;
  temporary_closed_reason?: string | null;
  distance_km?: number | null;
  delivery_radius_km?: number | null;
  is_serviceable?: boolean;
  is_pilot?: boolean;
  pilot_tag?: string | null;
}

export interface DeliveryConfigInfo {
  default_delivery_radius_km: number;
  max_delivery_radius_km: number;
  max_configurable_delivery_radius_km: number;
  min_order_value: number;
  base_delivery_fee: number;
  per_km_fee: number;
  platform_fee: number;
  cod_handling_fee?: number;
}

export async function fetchDeliveryConfig(role: PortalRole = 'customer'): Promise<DeliveryConfigInfo> {
  return apiFetch<DeliveryConfigInfo>(role, '/addresses/delivery-config', { auth: false });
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
  aliases?: string[];
  tags?: string[];
  sku_barcode?: string | null;
  unit: string;
  price: number;
  mrp?: number | null;
  vendor_price?: number | null;
  customer_price?: number | null;
  item_margin?: number | null;
  image_url?: string | null;
  thumbnail_url?: string | null;
  gallery_urls?: string[];
  specifications?: Record<string, unknown>;
  variants?: ProductVariantItem[];
  warranty_info?: string | null;
  return_policy_summary?: string | null;
  requires_serial_tracking?: boolean;
  return_window_hours?: number;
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
  permitted_variants?: string[];
  suggested_mrp?: number | null;
  mrp?: number | null;
  reference_price?: number | null;
  image_url?: string | null;
  thumbnail_url?: string | null;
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
  category?: string | null;
  selected_variant_id?: string | null;
  selected_variant_label?: string | null;
  selected_size?: string | null;
  selected_colour?: string | null;
  selected_addons?: Array<{ name: string; price: number }>;
  return_window_hours?: number;
  device_serial_masked?: string | null;
  device_serial_or_imei?: string | null;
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
  payment_submethod?: string | null;
  payment_status: string;
  collection_mode?: string | null;
  food_prep_status?: string | null;
  estimated_prep_minutes?: number | null;
  active_return_status?: string | null;
  held_vendor_amount?: number | null;
  refund_status?: string | null;
  refund_amount?: number | null;
  razorpay_refund_id?: string | null;
  refund_method?: string | null;
  refund_timeline?: string | null;
  responsibility?: string | null;
  cancel_reason_code?: string | null;
  is_abusive_cancel?: boolean;
  runner_cancel_compensation?: number;
  handover_code?: string | null;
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
  destination_latitude?: number | null;
  destination_longitude?: number | null;
  runner_latitude?: number | null;
  runner_longitude?: number | null;
  remaining_distance_km?: number | null;
  estimated_arrival_minutes?: number | null;
  distance_type?: string | null;
  distance_is_approximate?: boolean;
  route_points?: [number, number][];
  runner_name?: string | null;
  runner_phone?: string | null;
  location_timestamp?: string | null;
  last_location_updated_at?: string | null;
  gps_age_seconds?: number | null;
}

export interface OrderMessage {
  id: string;
  order_id: string;
  sender_id: string;
  sender_role: string;
  sender_name?: string;
  message_type?: string;
  content?: string | null;
  message?: string | null;
  latitude?: number | null;
  longitude?: number | null;
  location_title?: string | null;
  created_at: string;
}

export interface VendorFinances {
  store_id: string;
  gross_sales: number;
  cod_gross_sales: number;
  online_gross_sales: number;
  cod_orders_count: number;
  online_orders_count: number;
  completed_orders?: number;
  online_processing_deduction: number;
  online_processing_gst: number;
  total_online_deductions: number;
  refund_adjustments?: number;
  total_sales: number;
  total_eligible_earnings?: number;
  total_paid: number;
  settled_amount?: number;
  unpaid_balance: number;
  pending_payout?: number;
  held_amount?: number;
  held_vendor_amount?: number;
  recovery_pending_amount?: number;
  adjustments_net?: number;
  adjustments?: any[];
  matured_earnings?: number;
  maturing_amount?: number;
  available_for_payout?: number;
  settlement_eligibility_hours?: number;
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
    refund_adjustment?: number;
    net_amount: string;
    payment_method: string;
    customer_payment_status: string;
    status: string;
  }>;
}

export interface VendorPricingPreview {
  vendorPrice: number;
  mrp: number | null;
  customerPrice: number;
  markup: number;
  valid: boolean;
  ruleEn: string;
  ruleHi: string;
}

function _canonCategoryKeyWeb(category?: string | null): string {
  const raw = (category || 'grocery').trim().toLowerCase().replace(/[^a-z0-9]/g, '');
  const aliases: Record<string, string> = {
    preparedfood: 'food',
    food: 'food',
    restaurant: 'food',
    restaurants: 'food',
    foodandrestaurants: 'food',
    fashion: 'fashion',
    clothing: 'fashion',
    fashionandclothing: 'fashion',
    footwear: 'footwear',
    shoes: 'footwear',
    smartphones: 'mobiles',
    mobiles: 'mobiles',
    mobilesandtablets: 'mobiles',
    phone: 'mobiles',
    phones: 'mobiles',
    laptops: 'laptops',
    laptop: 'laptops',
    laptopsandcomputers: 'laptops',
    electronics: 'electronics',
    tv: 'electronics',
    televisions: 'electronics',
    electronicsandtvs: 'electronics',
    mobileaccessories: 'mobileaccessories',
    mobileacc: 'mobileaccessories',
    homeappliances: 'homeappliances',
    appliances: 'homeappliances',
    beauty: 'beauty',
    beautyproducts: 'beauty',
    beautyandpersonalcare: 'beauty',
  };
  return aliases[raw] || raw || 'grocery';
}

const DEFAULT_WEB_CATEGORY_MARKUP_RULES: Record<string, { usesGrocery: boolean; pct: number; maxCap: number | null }> = {
  food: { usesGrocery: false, pct: 2, maxCap: 10 },
  fashion: { usesGrocery: false, pct: 3, maxCap: 100 },
  footwear: { usesGrocery: false, pct: 3, maxCap: 100 },
  mobiles: { usesGrocery: false, pct: 2, maxCap: 500 },
  laptops: { usesGrocery: false, pct: 2, maxCap: 1500 },
  electronics: { usesGrocery: false, pct: 3, maxCap: 1000 },
  mobileaccessories: { usesGrocery: false, pct: 3, maxCap: 50 },
  homeappliances: { usesGrocery: false, pct: 3, maxCap: 1000 },
  beauty: { usesGrocery: false, pct: 2, maxCap: 30 },
};

export function computeVendorPricingWeb(
  vendorPrice: number,
  mrp?: number | null,
  category?: string | null,
  categoryRule?: CategoryItem | null
): VendorPricingPreview {
  if (!Number.isFinite(vendorPrice) || vendorPrice <= 0) {
    return {
      vendorPrice: 0,
      mrp: null,
      customerPrice: 0,
      markup: 0,
      valid: false,
      ruleEn: 'Enter selling price > ₹0',
      ruleHi: '₹0 से ज़्यादा बिक्री मूल्य लिखें',
    };
  }
  const v = Math.round(vendorPrice * 100) / 100;
  const m = mrp != null && Number.isFinite(mrp) && mrp > 0 ? Math.round(mrp * 100) / 100 : null;
  if (m != null) {
    if (v > m) {
      return {
        vendorPrice: v,
        mrp: m,
        customerPrice: v,
        markup: 0,
        valid: false,
        ruleEn: `Selling price cannot exceed printed MRP (₹${m}).`,
        ruleHi: `बिक्री मूल्य छपी MRP (₹${m}) से ज़्यादा नहीं हो सकता।`,
      };
    }
    if (m === 5 || m === 10) {
      return {
        vendorPrice: v,
        mrp: m,
        customerPrice: v,
        markup: 0,
        valid: true,
        ruleEn: 'Fixed ₹5/₹10 MRP item: ₹0 markup',
        ruleHi: '₹5/₹10 MRP पैक: ₹0 मार्कअप',
      };
    }
  }

  const key = _canonCategoryKeyWeb(category);
  const fallback = DEFAULT_WEB_CATEGORY_MARKUP_RULES[key] || { usesGrocery: true, pct: 0, maxCap: null };
  const useGrocery =
    categoryRule && categoryRule.markup_pct != null && categoryRule.markup_pct > 0
      ? false
      : fallback.usesGrocery;

  if (!useGrocery) {
    const pct = categoryRule?.markup_pct != null && categoryRule.markup_pct > 0 ? categoryRule.markup_pct : fallback.pct;
    const cap = categoryRule?.max_markup_amount !== undefined ? categoryRule.max_markup_amount : fallback.maxCap;
    let mk = Math.round((v * pct) / 100 * 100) / 100;
    if (cap != null && cap >= 0) mk = Math.min(mk, cap);
    let cp = Math.round((v + mk) * 100) / 100;
    if (m != null && cp > m) {
      cp = m;
      mk = Math.round((cp - v) * 100) / 100;
    }
    const capNoteEn = cap != null ? ` (max ₹${cap})` : '';
    const capNoteHi = cap != null ? ` (अधिकतम ₹${cap})` : '';
    return {
      vendorPrice: v,
      mrp: m,
      customerPrice: cp,
      markup: mk,
      valid: true,
      ruleEn: `Category markup ${pct}%${capNoteEn}: +₹${mk}`,
      ruleHi: `श्रेणी मार्कअप ${pct}%${capNoteHi}: +₹${mk}`,
    };
  }

  if (m != null) {
    if (v < m) {
      const cp = Math.min(v + 2, m);
      const mk = Math.round((cp - v) * 100) / 100;
      return {
        vendorPrice: v,
        mrp: m,
        customerPrice: cp,
        markup: mk,
        valid: true,
        ruleEn: `Below MRP: +₹${mk} markup (capped at MRP)`,
        ruleHi: `MRP से कम: +₹${mk} मार्कअप`,
      };
    }
    return {
      vendorPrice: v,
      mrp: m,
      customerPrice: v,
      markup: 0,
      valid: true,
      ruleEn: 'Sold at full MRP: ₹0 markup',
      ruleHi: 'पूरी MRP पर बिक्री: ₹0 मार्कअप',
    };
  }
  const cp = Math.round((v + 5) * 100) / 100;
  return {
    vendorPrice: v,
    mrp: null,
    customerPrice: cp,
    markup: 5,
    valid: true,
    ruleEn: 'Loose / Non-MRP item: +₹5 fixed markup',
    ruleHi: 'खुला / बिना MRP सामान: +₹5 तय मार्कअप',
  };
}

export function parseSpokenProductQueryWeb(spoken: string): { raw: string; productQuery: string; suggestedUnit?: string } {
  const trimmed = spoken.trim();
  if (!trimmed) return { raw: '', productQuery: '' };
  const reg = /(\d+(?:\.\d+)?)\s*(kg|kilo|kilogram|किलो|g|gm|gram|ग्राम|l|lt|ltr|litre|liter|लीटर|ml|मिली|pc|pcs|piece|पीस|pack|packet|पैकेट|dozen|दर्जन)(?=\s|$|[.,])/i;
  const match = trimmed.match(reg);
  if (!match || match.index == null) return { raw: trimmed, productQuery: trimmed };
  const numPart = match[1];
  const rawU = match[2].toLowerCase();
  let unit = rawU;
  if (rawU.includes('kilo') || rawU === 'kg' || rawU === 'किलो') unit = 'kg';
  else if (rawU === 'g' || rawU === 'gm' || rawU === 'gram' || rawU === 'ग्राम') unit = 'g';
  else if (rawU.startsWith('lit') || rawU === 'l' || rawU === 'lt' || rawU === 'ltr' || rawU === 'लीटर') unit = 'L';
  else if (rawU === 'ml' || rawU === 'मिली') unit = 'ml';
  else if (rawU.startsWith('pc') || rawU.startsWith('pi') || rawU === 'पीस') unit = 'piece';
  else if (rawU.startsWith('pack') || rawU === 'पैकेट') unit = 'packet';
  else if (rawU.startsWith('doz') || rawU === 'दर्जन') unit = 'dozen';
  const cleaned = (trimmed.slice(0, match.index) + ' ' + trimmed.slice(match.index + match[0].length)).replace(/\s+/g, ' ').trim();
  return { raw: trimmed, productQuery: cleaned || trimmed, suggestedUnit: `${numPart} ${unit}` };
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
  base_delivery_earnings?: number;
  compensation_earnings?: number;
  verified_damage_deductions?: number;
  verified_responsibility_incidents?: number;
  recovery_pending_amount?: number;
  matured_earnings?: number;
  maturing_amount?: number;
  held_amount?: number;
  available_for_payout?: number;
  settlement_eligibility_hours?: number;
  total_paid: number;
  unpaid_balance: number;
  payout_status: string;
  adjustments?: any[];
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

export interface PaymentEmiPlan {
  issuer: string;
  min_amount_inr?: number;
  tenures?: Array<{
    months: number;
    interest_rate_pct?: number | null;
    min_amount_inr?: number;
  }>;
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
  cards_enabled?: boolean;
  debit_card_enabled?: boolean;
  credit_card_enabled?: boolean;
  netbanking_enabled?: boolean;
  emi_enabled?: boolean;
  credit_card_emi_enabled?: boolean;
  debit_card_emi_enabled?: boolean;
  emi_min_amount_inr?: number;
  emi_providers?: string[];
  emi_plans?: PaymentEmiPlan[];
  cardless_emi_enabled?: boolean;
  cardless_emi_providers?: string[];
  no_cost_emi_enabled?: boolean;
  saved_cards_enabled?: boolean;
  saved_cards_status?: string;
  netbanking_banks?: Array<{ code: string; name: string }>;
  supported_methods?: string[];
}

export interface PaymentCapabilities {
  online_enabled: boolean;
  cod_enabled: boolean;
  mode: string;
  upi_intent_enabled: boolean;
  upi_qr_enabled: boolean;
  cards_enabled: boolean;
  debit_card_enabled: boolean;
  credit_card_enabled: boolean;
  netbanking_enabled: boolean;
  netbanking_banks: Array<{ code: string; name: string }>;
  emi_enabled: boolean;
  credit_card_emi_enabled?: boolean;
  debit_card_emi_enabled?: boolean;
  emi_min_amount_inr?: number;
  emi_providers: string[];
  emi_plans?: PaymentEmiPlan[];
  cardless_emi_enabled: boolean;
  cardless_emi_providers?: string[];
  saved_cards_enabled: boolean;
  saved_cards_status: string;
  no_cost_emi_enabled?: boolean;
  split_payments_enabled?: boolean;
  supported_methods: string[];
}

export interface AiConversationResponse {
  action: string;
  reply: string;
  catalog_query?: string | null;
  target_query?: string | null;
  quantity?: number;
  pack_size?: string | null;
  max_budget?: number | null;
  detected_language?: string | null;
  ai_provider?: string | null;
  ui_events?: Array<Record<string, unknown>>;
}

export interface BoloUsageInfo {
  usage?: {
    usage_date_ist: string;
    daily_limit_seconds: number;
    used_seconds: number;
    remaining_seconds: number;
    warning_5min: boolean;
    limit_reached: boolean;
    reset_at_ist: string;
  };
  preferred_voice?: 'female' | 'male';
  capabilities?: {
    gemini_live_configured?: boolean;
    gemini_rest_configured?: boolean;
    groq_configured?: boolean;
    groq_whisper_configured?: boolean;
    zero_paid_api_spend?: boolean;
  };
}

export async function getAiUsage(): Promise<BoloUsageInfo> {
  return apiFetch<BoloUsageInfo>('customer', '/ai/usage', { method: 'GET', timeoutMs: 6_000 });
}

export async function updateAiVoicePreference(preferred_voice: 'female' | 'male'): Promise<{ preferred_voice: string }> {
  return apiFetch<{ preferred_voice: string }>('customer', '/ai/voice-preference', {
    method: 'POST',
    timeoutMs: 6_000,
    body: JSON.stringify({ preferred_voice }),
  });
}

export async function fetchAiVoicePreview(
  voice: 'female' | 'male',
  lang: string
): Promise<{ available: boolean; engine: string; blobUrl?: string }> {
  const token = getRoleToken('customer');
  const headers: Record<string, string> = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  const resp = await fetch(
    `${getPortalApiBase()}/ai/voice-preview?voice=${encodeURIComponent(voice)}&lang=${encodeURIComponent(lang)}`,
    { headers }
  );
  if (resp.ok) {
    const ct = (resp.headers.get('content-type') || '').toLowerCase();
    if (ct.includes('audio/')) {
      const blob = await resp.blob();
      return { available: true, engine: 'gemini_live', blobUrl: URL.createObjectURL(blob) };
    }
    const json = (await resp.json().catch(() => ({}))) as { available?: boolean; engine?: string };
    return { available: Boolean(json.available), engine: json.engine || 'device_tts' };
  }
  return { available: false, engine: 'device_tts' };
}

export async function createAiLiveTicket(): Promise<{
  ticket: string;
  expires_in: number;
  usage?: BoloUsageInfo['usage'];
  capabilities?: BoloUsageInfo['capabilities'];
}> {
  return apiFetch('customer', '/ai/live/ticket', {
    method: 'POST',
    timeoutMs: 6_000,
    body: JSON.stringify({}),
  });
}

export function buildAiLiveWsUrl(params: {
  ticket: string;
  voice: 'female' | 'male';
  lang: string;
  latitude?: number;
  longitude?: number;
}): string {
  const base = getPortalApiBase();
  const wsBase = base.replace(/^https:/i, 'wss:').replace(/^http:/i, 'ws:');
  const qp = new URLSearchParams({
    ticket: params.ticket,
    voice: params.voice,
    lang: params.lang,
  });
  if (params.latitude != null) qp.set('lat', String(params.latitude));
  if (params.longitude != null) qp.set('lng', String(params.longitude));
  return `${wsBase}/ai/live/ws?${qp.toString()}`;
}

export async function postAiConversation(payload: {
  turn_type: 'greeting' | 'user';
  query: string;
  preferred_language: string;
  preferred_voice?: 'female' | 'male';
  latitude?: number;
  longitude?: number;
  history: Array<{ role: 'user' | 'assistant'; text: string }>;
  cart_items: Array<{ id: string; name: string; unit: string; price: number; quantity: number }>;
  active_search?: {
    query: string;
    shown_items: Array<{ id: string; name_en: string; name_hi?: string; unit: string; price: number; store_name: string }>;
  };
}): Promise<AiConversationResponse> {
  return apiFetch<AiConversationResponse>('customer', '/ai/conversation', {
    method: 'POST',
    timeoutMs: 8_000,
    body: JSON.stringify(payload),
  });
}

export async function streamAiConversation(
  payload: {
    turn_type: 'greeting' | 'user';
    query: string;
    preferred_language: string;
    preferred_voice?: 'female' | 'male';
    latitude?: number;
    longitude?: number;
    history: Array<{ role: 'user' | 'assistant'; text: string }>;
    cart_items: Array<{ id: string; name: string; unit: string; price: number; quantity: number }>;
    active_search?: {
      query: string;
      shown_items: Array<{ id: string; name_en: string; name_hi?: string; unit: string; price: number; store_name: string }>;
    };
  },
  callbacks: {
    onDelta?: (delta: string) => void;
    signal?: AbortSignal;
  } = {}
): Promise<AiConversationResponse> {
  const token = getRoleToken('customer');
  const url = `${getPortalApiBase()}/ai/conversation/stream`;
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    Accept: 'text/event-stream',
  };
  if (token) headers.Authorization = `Bearer ${token}`;

  try {
    const resp = await fetch(url, {
      method: 'POST',
      headers,
      body: JSON.stringify(payload),
      signal: callbacks.signal,
    });
    if (resp.status === 404 || resp.status === 405 || !resp.body) {
      return await postAiConversation(payload);
    }
    if (!resp.ok) {
      throw new Error(`HTTP ${resp.status}`);
    }
    const reader = resp.body.getReader();
    const decoder = new TextDecoder();
    let buffer = '';
    let finalRes: AiConversationResponse | null = null;
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      buffer += decoder.decode(value, { stream: true });
      const lines = buffer.split(/\r?\n/);
      buffer = lines.pop() ?? '';
      for (const line of lines) {
        if (!line.startsWith('data:')) continue;
        const raw = line.slice(5).trim();
        if (!raw || raw === '[DONE]') continue;
        try {
          const ev = JSON.parse(raw) as Record<string, unknown>;
          if (ev.type === 'delta' && typeof ev.delta === 'string' && ev.delta) {
            callbacks.onDelta?.(ev.delta);
          } else if (ev.type === 'final') {
            finalRes = ev as unknown as AiConversationResponse;
          }
        } catch {
          // ignore malformed partial frame
        }
      }
    }
    if (finalRes) return finalRes;
  } catch (err) {
    if (err instanceof DOMException && err.name === 'AbortError') {
      throw err;
    }
  }
  return postAiConversation(payload);
}

export interface ReturnRequestRecord {
  id: string;
  order_id: string;
  order_item_id?: string | null;
  product_id?: string | null;
  product_name_en?: string | null;
  product_name_hi?: string | null;
  customer_id: string;
  customer_name?: string | null;
  store_id: string;
  store_name?: string | null;
  runner_id?: string | null;
  runner_name?: string | null;
  category?: string | null;
  quantity: number;
  request_type: string;
  complaint_subtype?: string | null;
  reason: string;
  notes?: string | null;
  evidence_urls?: string[];
  requested_variant_id?: string | null;
  requested_variant_label?: string | null;
  requested_size?: string | null;
  requested_colour?: string | null;
  no_pickup_required?: boolean;
  statutory_exception?: boolean;
  return_window_hours?: number;
  status: string;
  vendor_status?: string;
  vendor_notes?: string | null;
  admin_status?: string;
  admin_notes?: string | null;
  rejection_reason?: string | null;
  responsibility?: string | null;
  responsibility_notes?: string | null;
  runner_compensation_amount?: number;
  pickup_otp?: string | null;
  exchange_delivery_otp?: string | null;
  refund_id?: string | null;
  refund_status?: string | null;
  gateway_refund_id?: string | null;
  refund_method?: string | null;
  refund_timeline?: string | null;
  refunded_at?: string | null;
  refund_amount?: number;
  held_vendor_amount?: number;
  restock_applied?: boolean;
  order_payment_method?: string | null;
  order_payment_status?: string | null;
  created_at?: string | null;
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

const inFlightPortalOtpSends: Partial<
  Record<string, Promise<{ message: string; session_id?: string; expires_in?: number; cooldown_seconds?: number }>>
> = {};

export async function sendPhoneOtp(
  role: PortalRole,
  phone: string,
  options?: { clientRequestId?: string }
): Promise<{ message: string; session_id?: string; expires_in?: number; cooldown_seconds?: number }> {
  const cleanPhone = phone.trim();
  const key = `${role}:${cleanPhone}`;
  const existing = inFlightPortalOtpSends[key];
  if (existing) {
    return existing;
  }
  const reqPromise = apiFetch<{ message: string; session_id?: string; expires_in?: number; cooldown_seconds?: number }>(
    role,
    '/auth/otp/send',
    {
      method: 'POST',
      auth: false,
      timeoutMs: 40_000,
      body: JSON.stringify({
        phone: cleanPhone,
        role,
        ...(options?.clientRequestId ? { client_request_id: options.clientRequestId } : {}),
      }),
    }
  ).finally(() => {
    delete inFlightPortalOtpSends[key];
  });
  inFlightPortalOtpSends[key] = reqPromise;
  return reqPromise;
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
      timeoutMs: 35_000,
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
