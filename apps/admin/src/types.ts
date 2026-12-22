export type AdminRole = 'super_admin' | 'admin' | 'hub_manager';
export type AdminDataScope = 'production' | 'pilot' | 'sandbox' | 'all';

export interface AdminUser {
  id: string;
  phone: string;
  name: string;
  role: AdminRole;
}

export interface AdminOverview {
  pilot_area: string;
  coverage_mode?: string;
  scope?: AdminDataScope | string;
  max_delivery_radius_km: number;
  default_delivery_radius_km?: number;
  max_configurable_delivery_radius_km?: number;
  platform_fee: number;
  vendor_commission_pct: number;
  total_stores: number;
  active_stores: number;
  total_runners: number;
  online_runners: number;
  active_riders_online: number;
  active_riders_busy: number;
  active_riders_idle: number;
  total_orders: number;
  active_orders_count: number;
  delayed_orders_count: number;
  total_gmv: number;
  revenue_today: number;
  cash_to_collect_cod: number;
  pending_vendor_approvals: number;
  pending_runner_approvals: number;
  approved_vendors_count?: number;
  approved_runners_count?: number;
  rejected_applications_count?: number;
  pending_product_reviews?: number;
  pending_catalog_queue?: number;
}

export interface ExceptionAlert {
  id: string;
  type: 'SOS_RIDER' | 'ORDER_DELAYED' | 'STORE_UNACCEPTED';
  severity: 'CRITICAL' | 'HIGH' | 'WARNING';
  title: string;
  description: string;
  order_id?: string;
  store_name?: string;
  runner_id?: string;
  runner_name?: string;
  latitude?: number;
  longitude?: number;
  elapsed_minutes?: number;
  created_at: string;
  available_actions: string[];
}

export interface HourlyTrendPoint {
  hour: string;
  today: number;
  yesterday: number;
}

export interface HourlyTrendsData {
  trend_data: HourlyTrendPoint[];
  peak_hour_today: number;
  total_today_orders: number;
  total_yesterday_orders: number;
}

export interface KycHistoryEvent {
  id: string;
  action: string;
  account_id?: string | null;
  account_name?: string | null;
  role?: string | null;
  target_type?: string | null;
  target_id?: string | null;
  previous_status?: string | null;
  new_status?: string | null;
  previous_kyc_status?: string | null;
  new_kyc_status?: string | null;
  actor_id?: string | null;
  actor_name?: string | null;
  actor_role?: string | null;
  reason?: string | null;
  remarks?: string | null;
  details?: string | null;
  created_at?: string | null;
}

export interface CatalogImageIssuesReport {

export interface KycApplicationRecord {
  id: string;
  user_id: string;
  type: 'VENDOR' | 'RUNNER';
  name: string;
  shop_name?: string | null;
  vehicle_type?: string | null;
  vehicle_number?: string | null;
  phone: string;
  village: string;
  district?: string;
  state?: string;
  pincode?: string | null;
  address?: string;
  is_pilot?: boolean;
  is_active: boolean;
  is_online?: boolean;
  is_approved: boolean;
  account_status: 'ACTIVE' | 'SUSPENDED' | string;
  approval_status: 'PENDING' | 'APPROVED' | 'REJECTED' | 'CORRECTION_REQUESTED' | string;
  entity_status?: string;
  kyc_status: string;
  kyc_mode: string;
  payout_verification_status?: string;
  status: string;
  rejection_reason?: string | null;
  created_at?: string | null;
  registered_at?: string | null;
  kyc_submitted_at?: string | null;
  verified_at?: string | null;
  verified_by_id?: string | null;
  verified_by_name?: string | null;
  verified_by_role?: string | null;
  rejected_at?: string | null;
  rejected_by_id?: string | null;
  rejected_by_name?: string | null;
  rejected_by_role?: string | null;
  last_action?: string | null;
  last_action_at?: string | null;
  last_action_by_name?: string | null;
  history_count?: number;
}

export interface KycApplicationsResponse {
  scope: string;
  counts: {
    pending: number;
    pending_only: number;
    correction_requested: number;
    approved: number;
    rejected: number;
    all_applications: number;
    all_users: number;
  };
  items: KycApplicationRecord[];
}

export interface AccountDetailRecord {
  id: string;
  full_name: string;
  account_name?: string | null;
  phone: string;
  email?: string | null;
  role: string;
  preferred_language?: string;
  is_pilot?: boolean;
  store_name?: string | null;
  partner_id?: string | null;
  partner_type?: 'VENDOR' | 'RUNNER' | null;
  vehicle_type?: string | null;
  vehicle_number?: string | null;
  village?: string | null;
  district?: string | null;
  pincode?: string | null;
  address?: string | null;
  addresses_count: number;
  orders_count: number;
  is_active: boolean;
  is_online?: boolean | null;
  is_approved: boolean;
  account_status: string;
  approval_status: string;
  entity_status?: string;
  kyc_status: string;
  kyc_mode: string;
  kyc_verification_method?: string;
  digital_signature_verified?: boolean;
  age_verified_18_plus?: boolean;
  documents_submitted?: boolean;
  payout_verification_status?: string;
  payout_method?: string | null;
  payout_account_masked?: string | null;
  registered_at?: string | null;
  kyc_submitted_at?: string | null;
  verified_at?: string | null;
  verified_by_id?: string | null;
  verified_by_name?: string | null;
  verified_by_role?: string | null;
  rejected_at?: string | null;
  rejected_by_id?: string | null;
  rejected_by_name?: string | null;
  rejected_by_role?: string | null;
  rejection_reason?: string | null;
  history: KycHistoryEvent[];
}

export interface PendingKycApplicant {
  id: string;
  user_id?: string;
  type: 'VENDOR' | 'RUNNER';
  name: string;
  shop_name?: string;
  vehicle_type?: string;
  phone: string;
  village: string;
  pincode?: string;
  account_status?: string;
  approval_status?: string;
  kyc_status?: string;
  kyc_mode?: 'UIDAI_SIGNATURE_VERIFIED' | 'MANUAL_KYC_VERIFIED' | 'MANUAL_DOCUMENT_REVIEW' | 'CORRECTION_REQUESTED' | 'REJECTED' | 'NOT_VERIFIED' | string;
  rejection_reason?: string | null;
  dob?: string | null;
  age_18_plus?: boolean;
  status: string;
  created_at?: string;
  kyc_submitted_at?: string | null;
}

export interface KycSideBySideDetail {
  applicant_type: 'VENDOR' | 'RUNNER';
  id: string;
  user_id?: string;
  is_approved: boolean;
  account_status?: string;
  approval_status?: string;
  entity_status?: string;
  kyc_mode?: string;
  rejection_reason?: string | null;
  verified_at?: string | null;
  verified_by_name?: string | null;
  verified_by_id?: string | null;
  rejected_at?: string | null;
  rejected_by_name?: string | null;
  verification_history?: KycHistoryEvent[];
  user_submitted: {
    name: string;
    shop_name?: string;
    category?: string;
    village: string;
    pincode?: string | null;
    phone: string;
    bank_account_number: string;
    bank_account_number_masked?: string;
    bank_ifsc: string;
    bank_name?: string;
    branch_name?: string;
    account_holder_name?: string;
    payment_method?: string;
    upi_id?: string;
    gst_number?: string | null;
    gst_verification_status?: string | null;
    is_payout_verified?: boolean;
    submission_date?: string | null;
    selfie_url?: string | null;
    shop_photo_url?: string | null;
    aadhaar_document_url?: string | null;
    aadhaar_front_url?: string | null;
    aadhaar_back_url?: string | null;
    dob?: string | null;
    age_years?: number | null;
    age_verified_18_plus?: boolean;
    masked_aadhaar?: string | null;
    kyc_status?: string;
    vehicle_type?: string;
    vehicle_number?: string;
    driving_license_no?: string;
    driving_license_url?: string | null;
  };
  api_verified: {
    payout_verification?: {
      verification_status: string;
      payment_method: string;
      account_holder_name: string;
      shop_name?: string;
      verified_beneficiary_name: string;
      bank_name: string;
      branch_name: string;
      ifsc_code: string;
      bank_account_number_masked: string;
      upi_id?: string;
      submission_date?: string | null;
      penny_drop_reference?: string | null;
      match_status: string;
    };
    penny_drop_bank_match: {
      verified_account_holder: string;
      bank_name: string;
      account_status: string;
      match_status: string;
      penny_drop_reference?: string | null;
    };
    aadhaar_liveness: {
      liveness_score?: number | null;
      liveness_check: string;
      face_match_confidence: string;
      aadhaar_uidai_status: string;
      digital_signature_verified?: boolean;
      manual_review_submitted?: boolean;
      verification_method?: string;
      dob?: string | null;
      age_years?: number | null;
      age_18_plus?: boolean;
      address_state_match?: string;
      dl_vahan_status?: string;
      review_mode?: string;
    };
  };
}

export interface DirectoryUser {
  id: string;
  name: string;
  account_name?: string;
  phone: string;
  role: 'customer' | 'vendor' | 'runner' | 'admin' | 'hub_manager' | string;
  is_active: boolean;
  is_online?: boolean | null;
  is_pilot?: boolean;
  account_status?: string;
  approval_status?: string;
  kyc_status?: string;
  kyc_mode?: string;
  partner_id?: string | null;
  partner_type?: 'VENDOR' | 'RUNNER' | null;
  village?: string;
  district?: string;
  pincode?: string | null;
  store_name?: string | null;
  runner_vehicle?: string | null;
  rejection_reason?: string | null;
  kyc_submitted_at?: string | null;
  verified_at?: string | null;
  verified_by_name?: string | null;
  rejected_at?: string | null;
  rejected_by_name?: string | null;
  history_count?: number;
  orders_count: number;
  created_at?: string;
}

export interface OrderItemDetail {
  id: string;
  product_id: string;
  name: string;
  quantity: number;
  unit_price: number;
  total_price: number;
}

export interface OrderItemRecord {
  id: string;
  customer_id: string;
  customer_name?: string;
  customer_phone?: string;
  store_id: string;
  store_name: string;
  runner_id?: string;
  runner_name?: string;
  runner_phone?: string;
  status: 'PLACED' | 'CONFIRMED' | 'ACCEPTED' | 'PACKED' | 'READY_FOR_PICKUP' | 'RUNNER_ASSIGNED' | 'PICKED_UP' | 'OUT_FOR_DELIVERY' | 'DELIVERED' | 'CANCELLED' | 'REJECTED';
  subtotal: number;
  delivery_fee: number;
  platform_fee: number;
  total_amount: number;
  payment_mode: 'COD' | 'ONLINE';
  payment_status: 'PENDING' | 'PAID' | 'REFUNDED';
  delivery_otp: string;
  items_count: number;
  items?: OrderItemDetail[];
  delivery_village?: string;
  elapsed_minutes?: number;
  created_at: string;
  is_cancellable?: boolean;
}

export interface RiderMapPin {
  runner_id: string;
  name: string;
  phone: string;
  vehicle_type: string;
  vehicle_number: string;
  latitude: number;
  longitude: number;
  state: 'IDLE' | 'BUSY' | 'OFFLINE' | 'ISSUE';
  color: 'green' | 'orange' | 'red';
  assigned_order_id?: string;
  assigned_order_status?: string;
  battery_level: number;
  speed_kmh: number;
  last_ping: string;
}

export interface DemandHeatmapZone {
  zone_id: string;
  zone_name: string;
  latitude: number;
  longitude: number;
  radius_meters: number;
  intensity: number;
  is_red_zone: boolean;
  active_orders: number;
  available_riders: number;
  description: string;
}

export interface CodReconciliationItem {
  runner_id: string;
  runner_name: string;
  phone: string;
  cash_held_inr: number;
  undeposited_orders_count: number;
  order_ids: string[];
  status: string;
}

export interface PartnerPayoutItem {
  id: string;
  partner_type: 'vendor' | 'runner';
  partner_id: string;
  recipient_name: string;
  amount: number;
  payment_method: string;
  transaction_reference: string;
  payment_date: string;
  admin_name: string;
  notes?: string;
  created_at?: string;
}

export interface SettlementLedger {
  vendor_settlements: {
    store_id: string;
    store_name: string;
    gross_sales?: number;
    platform_commission?: number;
    online_processing_deduction?: number;
    online_processing_gst?: number;
    total_deductions?: number;
    total_eligible_earnings?: number;
    matured_earnings?: number;
    maturing_amount?: number;
    total_paid?: number;
    unpaid_balance?: number;
    held_amount?: number;
    held_vendor_amount?: number;
    recovery_pending_amount?: number;
    adjustments_net?: number;
    adjustments?: any[];
    available_for_payout?: number;
    payout_status?: 'UNPAID' | 'PARTIALLY_PAID' | 'FULLY_PAID' | 'RECOVERY_PENDING' | string;
    total_payout: number;
    order_count: number;
    cod_orders_count?: number;
    upi_orders_count?: number;
    bank_account?: string;
    ifsc?: string;
    account_holder_name?: string;
    upi_id?: string;
    payout_history?: PartnerPayoutItem[];
  }[];
  runner_settlements: {
    runner_id: string;
    runner_name?: string;
    delivery_fees?: number;
    base_delivery_earnings?: number;
    compensation_earnings?: number;
    verified_damage_deductions?: number;
    verified_responsibility_incidents?: number;
    bonuses?: number;
    total_eligible_earnings?: number;
    matured_earnings?: number;
    maturing_amount?: number;
    total_paid?: number;
    unpaid_balance?: number;
    held_amount?: number;
    held_vendor_amount?: number;
    recovery_pending_amount?: number;
    adjustments_net?: number;
    adjustments?: any[];
    available_for_payout?: number;
    payout_status?: 'UNPAID' | 'PARTIALLY_PAID' | 'FULLY_PAID' | 'RECOVERY_PENDING' | string;
    total_payout: number;
    order_count: number;
    cod_deliveries_count?: number;
    upi_deliveries_count?: number;
    bank_account?: string;
    ifsc?: string;
    account_holder_name?: string;
    upi_id?: string;
    payout_history?: PartnerPayoutItem[];
  }[];
  vendor_payouts_due: number;
  runner_payouts_due: number;
  total_online_gateway_fee?: number;
  vendor_processing_deduction_total?: number;
  vendor_processing_gst_total?: number;
  total_vendor_deductions?: number;
  razorpay_actual_gateway_fee_total?: number;
  razorpay_actual_gateway_tax_total?: number;
  razorpay_fee_uncovered_platform_cost?: number;
  gateway_fee_disclosure?: string;
  platform_fee_collected: number;
  total_delivered_orders: number;
  total_customer_collected?: number;
  vendor_gross_payable?: number;
  total_vendor_payable?: number;
  total_vendor_paid?: number;
  total_vendor_unpaid?: number;
  total_vendor_maturing?: number;
  total_vendor_available?: number;
  total_runner_payable?: number;
  total_runner_paid?: number;
  total_runner_unpaid?: number;
  total_runner_maturing?: number;
  total_runner_available?: number;
  settlement_eligibility_hours?: number;
  item_margins_total?: number;
  platform_delivery_share_total?: number;
  platform_checkout_fee_total?: number;
  gross_platform_revenue?: number;
  net_platform_profit?: number;
}

export interface CategoryRecord {
  id: string;
  name_en: string;
  name_hi: string;
  icon_key: string;
  image_url?: string | null;
  subcategories: string[];
  sort_order: number;
  is_active: boolean;
}

export interface CatalogItem {
  id?: string;
  name_en: string;
  name_hi: string;
  category: string;
  subcategory?: string | null;
  brand?: string | null;
  variant?: string | null;
  permitted_variants?: string[];
  sku_barcode?: string | null;
  standard_unit?: string;
  default_unit?: string;
  suggested_price?: number;
  suggested_mrp?: number;
  image_url: string;
  tags?: string | null;
  aliases?: string | null;
  image_verified?: boolean;
  image_source?: string | null;
  is_active?: boolean;
  issue_type?: string;
}

export interface PendingVendorProduct {
  id: string;
  store_id: string;
  shop_name?: string;
  owner_name?: string;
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
  platform_markup?: number | null;
  admin_markup_override?: number | null;
  effective_markup?: number | null;
  display_price?: number | null;
  customer_price?: number | null;
  catalog_mrp?: number | null;
  stock_quantity: number;
  in_stock: boolean;
  image_url: string;
  approval_status: string;
  review_reason?: string | null;
  rejection_reason?: string | null;
  reviewed_by?: string | null;
  reviewed_at?: string | null;
  require_full_product_review?: boolean;
  image_status: string;
  image_source?: string | null;
  is_master_linked?: boolean;
  admin_review_notes?: string | null;
}

export interface DeliveryTier {
  min_km: number;
  max_km: number;
  customer_fee: number;
  runner_payout: number;
  platform_share: number;
}

export interface PendingCatalogSubmission {
  id: string;
  barcode_normalized: string;
  raw_barcode?: string | null;
  submitted_by_store_id?: string | null;
  shop_name?: string | null;
  name_en: string;
  name_hi?: string | null;
  brand?: string | null;
  category_key?: string | null;
  pack_size?: string | null;
  reference_mrp?: number | null;
  image_url?: string | null;
  status: 'pending' | 'published' | 'dismissed';
  published_catalog_id?: string | null;
  created_at?: string | null;
}

export interface CatalogImageIssuesReport {
  master_issues: CatalogItem[];
  store_issues: PendingVendorProduct[];
  total_issues: number;
}

export interface PromoCodeItem {
  id: string;
  code: string;
  discount_pct: number;
  min_order_value: number;
  max_discount: number;
  created_at: string;
  is_active: boolean;
}

export interface PlatformSettings {
  pilot_block: string;
  pilot_district: string;
  pilot_state: string;
  coverage_mode?: string;
  pilot_localities: { name: string; lat: number; lng: number }[];
  max_delivery_radius_km: number;
  default_delivery_radius_km?: number;
  max_configurable_delivery_radius_km?: number;
  min_order_value?: number;
  base_delivery_fee?: number;
  per_km_fee?: number;
  platform_fee: number;
  vendor_commission_pct: number;
  cancel_window_seconds: number;
  delivery_tiers?: DeliveryTier[];
}

export interface AdminVendorStorePin {
  id: string;
  shop_name: string;
  owner_name?: string;
  latitude: number;
  longitude: number;
  village?: string;
  district?: string;
  state?: string;
  is_online?: boolean;
  is_approved?: boolean;
  delivery_radius_km?: number;
  is_pilot?: boolean;
  pilot_tag?: string | null;
}

export interface CustomerItem {
  id: string;
  phone: string;
  name: string;
  preferred_language: string;
  is_active: boolean;
  addresses_count: number;
  orders_count: number;
  delivered_orders_count?: number;
  cancelled_orders_count?: number;
  consecutive_abusive_cancels?: number;
  cod_disabled?: boolean;
  cod_disabled_reason?: string | null;
  cod_disabled_at?: string | null;
  ordering_restricted?: boolean;
  ordering_restriction_type?: string;
  ordering_restriction_reason?: string | null;
  ordering_restricted_until?: string | null;
  warnings_count?: number;
  created_at: string;
}

export interface CustomerFraudProfile {
  user: {
    id: string;
    phone: string;
    name: string;
    is_active: boolean;
    consecutive_abusive_cancels: number;
    warnings_count: number;
    last_cancel_warning_at?: string | null;
    cod_disabled: boolean;
    cod_disabled_reason?: string | null;
    cod_disabled_at?: string | null;
    ordering_restricted: boolean;
    ordering_restriction_type: string;
    ordering_restriction_reason?: string | null;
    ordering_restricted_until?: string | null;
  };
  logs: Array<{
    id: string;
    order_id?: string | null;
    event_type: string;
    reason_code?: string | null;
    is_abusive: boolean;
    genuine_exemption_reason?: string | null;
    consecutive_count_after: number;
    offence_tier: number;
    actor_id?: string | null;
    actor_role?: string | null;
    notes?: string | null;
    expires_at?: string | null;
    created_at?: string | null;
  }>;
  cancelled_orders: Array<{
    id: string;
    status: string;
    total_amount: number;
    payment_method: string;
    payment_status: string;
    cancellation_reason?: string | null;
    cancel_reason_code?: string | null;
    is_abusive_cancel?: boolean;
    responsibility?: string | null;
    placed_at?: string | null;
  }>;
  returns_summary: Array<{
    id: string;
    order_id: string;
    complaint_subtype?: string | null;
    status: string;
    refund_amount: number;
    responsibility?: string | null;
    reason: string;
    created_at?: string | null;
  }>;
}

export interface TicketMessageItem {
  id: string;
  sender_id: string;
  sender_role: string;
  message: string;
  attachment_url?: string;
  created_at: string;
}

export interface SupportTicketItem {
  id: string;
  user_id: string;
  user_name?: string;
  user_phone?: string;
  user_role?: string;
  order_id?: string;
  category?: string;
  affected_product_id?: string;
  subject: string;
  message: string;
  attachment_url?: string;
  status: 'OPEN' | 'RESOLVED' | 'CLOSED';
  resolution_notes?: string;
  resolved_at?: string;
  created_at: string;
  reply_count?: number;
  messages?: TicketMessageItem[];
}

export interface AuditLogItem {
  id: string;
  actor_id?: string;
  actor_role?: string;
  action: string;
  target_type: string;
  target_id: string;
  details?: string;
  ip_address?: string;
  created_at?: string;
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
  landmark?: string;
  block: string;
  district: string;
  is_online: boolean;
  is_approved: boolean;
  rating: number;
  payout_upi_id?: string;
  digilocker_verified?: boolean;
  require_full_product_review?: boolean;
}

export interface RunnerItem {
  id: string;
  user_id: string;
  full_name: string;
  phone_number?: string;
  vehicle_type: string;
  vehicle_number: string;
  driving_license_number: string;
  is_online: boolean;
  is_approved: boolean;
  rating: number;
  payout_upi_id?: string;
  digilocker_verified?: boolean;
  require_full_product_review?: boolean;
}
