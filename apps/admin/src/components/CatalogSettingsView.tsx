import React, { useEffect, useState } from 'react';
import {
  Package,
  Plus,
  Tag,
  Save,
  Trash2,
  Edit,
  X,
  FolderTree,
  Upload,
  AlertTriangle,
  CheckCircle2,
  XCircle,
  Search,
  ImageOff,
  Sparkles,
} from 'lucide-react';
import { adminApi } from '../api';
import { PhotoStudioModal, type PhotoStudioTarget } from './PhotoStudioModal';
import type {
  CatalogItem,
  CategoryRecord,
  PendingVendorProduct,
  CatalogImageIssuesReport,
  PlatformSettings,
  PromoCodeItem,
} from '../types';

interface CatalogSettingsViewProps {
  catalog: CatalogItem[];
  categories: CategoryRecord[];
  pendingVendorProducts: PendingVendorProduct[];
  imageIssues: CatalogImageIssuesReport | null;
  settings: PlatformSettings | null;
  promos: PromoCodeItem[];
  onAddCatalogItem: (item: CatalogItem) => Promise<void>;
  onUpdateCatalogItem?: (id: string, item: Partial<CatalogItem>) => Promise<void>;
  onDeleteCatalogItem?: (id: string) => Promise<void>;
  onCreateCategory?: (cat: Partial<CategoryRecord> & { id: string; name_en: string; name_hi: string }) => Promise<void>;
  onUpdateCategory?: (id: string, cat: Partial<CategoryRecord>) => Promise<void>;
  onDeleteCategory?: (id: string) => Promise<void>;
  onReviewVendorProduct?: (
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
  ) => Promise<void>;
  onUpdateSettings: (settings: Partial<PlatformSettings>) => Promise<void>;
  onCreatePromo: (code: string, discountPct: number, minOrder: number, maxDiscount: number) => Promise<void>;
  onRefreshCatalog?: () => Promise<void>;
}

const DEFAULT_ICON_KEYS = [
  'shopping_basket',
  'eco',
  'apple',
  'water_drop',
  'cookie',
  'wb_sunny',
  'lightbulb',
  'cable',
  'face',
  'cleaning_services',
  'home',
  'kitchen',
  'menu_book',
];

const CategoryPricingRulesCard: React.FC = () => {
  const [rules, setRules] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  const [savingKey, setSavingKey] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [errMsg, setErrMsg] = useState<string | null>(null);

  React.useEffect(() => {
    adminApi
      .getCategoryMarkupRules()
      .then((res) => setRules(Array.isArray(res) ? res : []))
      .catch(() => setRules([]))
      .finally(() => setLoading(false));
  }, []);

  const handleSaveRule = async (r: any) => {
    const key = String(r.category_key || r.id);
    setSavingKey(key);
    setMsg(null);
    setErrMsg(null);
    try {
      const parsedSlabs = JSON.parse(String(r.slabs_json || '[]'));
      if (!Array.isArray(parsedSlabs)) {
        throw new Error('slabs_json must be a JSON array');
      }
      const rawThresh = r.review_price_threshold;
      const updated = await adminApi.updateCategoryMarkupRule(key, {
        mrp_mode: r.mrp_mode === 'required' || r.mrp_mode === 'hidden' ? r.mrp_mode : 'optional',
        allow_below_mrp_markup: Boolean(r.allow_below_mrp_markup),
        min_mrp_gap: Math.max(0, Number(r.min_mrp_gap ?? 20)),
        slabs_json: JSON.stringify(parsedSlabs),
        review_mode: r.review_mode === 'auto' || r.review_mode === 'always' ? r.review_mode : 'flagged',
        review_price_threshold: rawThresh === '' || rawThresh === null || rawThresh === undefined ? null : Math.max(0, Number(rawThresh)),
        display_name: r.display_name,
        is_active: r.is_active !== false,
      });
      setRules((prev) => prev.map((x) => (x.category_key === key ? updated : x)));
      setMsg(`Saved markup rule for ${key} (active immediately — past orders remain unchanged).`);
    } catch (e: any) {
      setErrMsg(`Error saving ${key}: ${e?.message || 'Invalid JSON or server error'}`);
    } finally {
      setSavingKey(null);
    }
  };

  return (
    <div className="bg-white rounded-2xl p-6 border border-slate-200 shadow-xs space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h3 className="text-sm font-extrabold text-slate-900">
            Category Markup Rules (Single Source of Truth)
          </h3>
          <p className="text-xs text-slate-500 mt-0.5">
            Edit MRP mode, below-MRP toggle, minimum MRP gap (₹), and Rupee slabs per category without rebuilding apps.
          </p>
        </div>
        {loading && <span className="text-xs text-slate-400">Loading...</span>}
      </div>
      {msg && (
        <div className="px-3 py-2 rounded-xl bg-emerald-50 border border-emerald-200 text-xs font-bold text-emerald-900">
          {msg}
        </div>
      )}
      {errMsg && (
        <div className="px-3 py-2 rounded-xl bg-rose-50 border border-rose-200 text-xs font-bold text-rose-900">
          {errMsg}
        </div>
      )}
      <div className="overflow-x-auto">
        <table className="w-full text-left text-xs">
          <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold border-b border-slate-200">
            <tr>
              <th className="px-3 py-2">Category Rule</th>
              <th className="px-3 py-2">MRP Mode</th>
              <th className="px-3 py-2">Below MRP?</th>
              <th className="px-3 py-2">Min Gap (₹)</th>
              <th className="px-3 py-2">Slabs JSON (₹)</th>
              <th className="px-3 py-2">Review Mode</th>
              <th className="px-3 py-2">Review ≥ (₹)</th>
              <th className="px-3 py-2">Active</th>
              <th className="px-3 py-2 text-right">Action</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-100">
            {rules.map((r: any) => {
              const key = String(r.category_key || r.id);
              return (
                <tr key={key} className="hover:bg-slate-50/70 align-top">
                  <td className="px-3 py-2 font-bold text-slate-900 whitespace-nowrap">
                    {r.display_name || r.category_id || key}{' '}
                    <span className="text-[10px] text-slate-400 font-mono">({key})</span>
                  </td>
                  <td className="px-3 py-2">
                    <select
                      value={r.mrp_mode || 'optional'}
                      onChange={(e) =>
                        setRules((prev) =>
                          prev.map((x: any) =>
                            x.category_key === key ? { ...x, mrp_mode: e.target.value } : x
                          )
                        )
                      }
                      className="p-1.5 border border-slate-200 rounded-lg text-[11px] font-bold bg-white"
                    >
                      <option value="required">required</option>
                      <option value="optional">optional</option>
                      <option value="hidden">hidden</option>
                    </select>
                  </td>
                  <td className="px-3 py-2">
                    <input
                      type="checkbox"
                      checked={Boolean(r.allow_below_mrp_markup)}
                      onChange={(e) =>
                        setRules((prev) =>
                          prev.map((x: any) =>
                            x.category_key === key
                              ? { ...x, allow_below_mrp_markup: e.target.checked }
                              : x
                          )
                        )
                      }
                    />
                  </td>
                  <td className="px-3 py-2">
                    <input
                      type="number"
                      step="1"
                      min="0"
                      value={r.min_mrp_gap ?? 20}
                      onChange={(e) =>
                        setRules((prev) =>
                          prev.map((x: any) =>
                            x.category_key === key ? { ...x, min_mrp_gap: e.target.value } : x
                          )
                        )
                      }
                      className="w-16 p-1.5 border border-slate-200 rounded-lg text-xs font-bold"
                    />
                  </td>
                  <td className="px-3 py-2 min-w-[260px]">
                    <textarea
                      rows={2}
                      value={r.slabs_json ?? '[]'}
                      onChange={(e) =>
                        setRules((prev) =>
                          prev.map((x: any) =>
                            x.category_key === key ? { ...x, slabs_json: e.target.value } : x
                          )
                        )
                      }
                      className="w-full p-1.5 border border-slate-200 rounded-lg text-[11px] font-mono"
                    />
                  </td>
                  <td className="px-3 py-2">
                    <select
                      value={r.review_mode || 'flagged'}
                      onChange={(e) =>
                        setRules((prev) =>
                          prev.map((x: any) =>
                            x.category_key === key ? { ...x, review_mode: e.target.value } : x
                          )
                        )
                      }
                      className="p-1.5 border border-slate-200 rounded-lg text-[11px] font-bold bg-white"
                    >
                      <option value="auto">auto</option>
                      <option value="flagged">flagged</option>
                      <option value="always">always</option>
                    </select>
                  </td>
                  <td className="px-3 py-2">
                    <input
                      type="number"
                      step="1"
                      min="0"
                      placeholder="—"
                      value={r.review_price_threshold ?? ''}
                      onChange={(e) =>
                        setRules((prev) =>
                          prev.map((x: any) =>
                            x.category_key === key ? { ...x, review_price_threshold: e.target.value } : x
                          )
                        )
                      }
                      className="w-20 p-1.5 border border-slate-200 rounded-lg text-xs font-bold"
                    />
                  </td>
                  <td className="px-3 py-2">
                    <input
                      type="checkbox"
                      checked={r.is_active !== false}
                      onChange={(e) =>
                        setRules((prev) =>
                          prev.map((x: any) =>
                            x.category_key === key ? { ...x, is_active: e.target.checked } : x
                          )
                        )
                      }
                    />
                  </td>
                  <td className="px-3 py-2 text-right">
                    <button
                      type="button"
                      disabled={savingKey === key}
                      onClick={() => void handleSaveRule(r)}
                      className="px-3 py-1 bg-slate-900 text-white rounded-lg text-[11px] font-bold disabled:opacity-50 whitespace-nowrap"
                    >
                      {savingKey === key ? 'Saving...' : 'Save Rule'}
                    </button>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </div>
  );
};

export const CatalogSettingsView: React.FC<CatalogSettingsViewProps> = ({
  catalog,
  categories,
  pendingVendorProducts,
  imageIssues,
  settings,
  promos,
  onAddCatalogItem,
  onUpdateCatalogItem,
  onDeleteCatalogItem,
  onCreateCategory,
  onUpdateCategory,
  onDeleteCategory,
  onReviewVendorProduct,
  onUpdateSettings,
  onCreatePromo,
  onRefreshCatalog,
}) => {
  const [activeTab, setActiveTab] = useState<'catalog' | 'categories' | 'approvals' | 'pendingCatalog' | 'issues' | 'pricing' | 'promos'>('catalog');
  const [pendingCatalogItems, setPendingCatalogItems] = useState<any[]>([]);
  const [pendingCatDrafts, setPendingCatDrafts] = useState<Record<string, Record<string, any>>>({});
  const [pendingCatLoading, setPendingCatLoading] = useState(false);
  const [pendingCatMsg, setPendingCatMsg] = useState<string | null>(null);
  const [showCsvModal, setShowCsvModal] = useState(false);
  const [csvTextInput, setCsvTextInput] = useState('');
  const [csvImporting, setCsvImporting] = useState(false);
  const [csvResultMsg, setCsvResultMsg] = useState<string | null>(null);
  const [searchQuery, setSearchQuery] = useState('');
  const [selectedCategoryFilter, setSelectedCategoryFilter] = useState('All');
  const [photoFilter, setPhotoFilter] = useState<'all' | 'verified' | 'needs_photo'>('all');
  const [studioTarget, setStudioTarget] = useState<PhotoStudioTarget | null>(null);
  const [studioOverrides, setStudioOverrides] = useState<Record<string, { image_url: string; image_verified: boolean; image_source: string }>>({});

  // Add / Edit Catalog Item Modal State
  const [showCatalogModal, setShowCatalogModal] = useState(false);
  const [editingItemId, setEditingItemId] = useState<string | null>(null);
  const [itemNameEn, setItemNameEn] = useState('');
  const [itemNameHi, setItemNameHi] = useState('');
  const [itemCategory, setItemCategory] = useState('Grocery');
  const [itemSubcategory, setItemSubcategory] = useState('');
  const [itemBrand, setItemBrand] = useState('');
  const [itemVariant, setItemVariant] = useState('');
  const [itemPermittedVariants, setItemPermittedVariants] = useState('1 kg');
  const [itemSku, setItemSku] = useState('');
  const [itemUnit, setItemUnit] = useState('1 kg');
  const [itemMrp, setItemMrp] = useState<number>(45);
  const [itemImageUrl, setItemImageUrl] = useState('');
  const [itemAliases, setItemAliases] = useState('');
  const [itemImageVerified, setItemImageVerified] = useState(true);
  const [isUploadingImg, setIsUploadingImg] = useState(false);

  // Category Modal State
  const [showCategoryModal, setShowCategoryModal] = useState(false);
  const [editingCategoryId, setEditingCategoryId] = useState<string | null>(null);
  const [catId, setCatId] = useState('');
  const [catNameEn, setCatNameEn] = useState('');
  const [catNameHi, setCatNameHi] = useState('');
  const [catIconKey, setCatIconKey] = useState('shopping_basket');
  const [catSubcategories, setCatSubcategories] = useState('');
  const [catImageUrl, setCatImageUrl] = useState('');
  const [catSortOrder, setCatSortOrder] = useState(50);

  // Vendor Approval Modal / Inline State
  const [approvalStatusFilter, setApprovalStatusFilter] = useState<'pending_review' | 'ALL' | 'rejected' | 'approved'>('pending_review');
  const [reviewingId, setReviewingId] = useState<string | null>(null);
  const [overrideDrafts, setOverrideDrafts] = useState<Record<string, string>>({});
  const [mrpDrafts, setMrpDrafts] = useState<Record<string, string>>({});

  // Pricing Engine Form State
  const [movInput, setMovInput] = useState<number>(settings?.min_order_value || 99);
  const [baseDeliveryInput, setBaseDeliveryInput] = useState<number>(settings?.base_delivery_fee || 15);
  const [perKmFeeInput, setPerKmFeeInput] = useState<number>(settings?.per_km_fee || 5);
  const [platformFeeInput, setPlatformFeeInput] = useState<number>(settings?.platform_fee || 3);
  const [commissionInput, setCommissionInput] = useState<number>(settings?.vendor_commission_pct || 0);
  const [maxRadiusInput, setMaxRadiusInput] = useState<number>(settings?.max_delivery_radius_km || 8);
  const [isSavingSettings, setIsSavingSettings] = useState(false);

  useEffect(() => {
    if (!settings) return;
    setMovInput(settings.min_order_value ?? 99);
    setBaseDeliveryInput(settings.base_delivery_fee ?? 15);
    setPerKmFeeInput(settings.per_km_fee ?? 5);
    setPlatformFeeInput(settings.platform_fee ?? 3);
    setCommissionInput(settings.vendor_commission_pct ?? 0);
    setMaxRadiusInput(settings.max_delivery_radius_km ?? 8);
  }, [settings]);

  // Promo Code Form State
  const [promoCodeInput, setPromoCodeInput] = useState('');
  const [promoDiscountInput, setPromoDiscountInput] = useState<number>(20);
  const [promoMinOrderInput, setPromoMinOrderInput] = useState<number>(149);
  const [promoMaxDiscountInput, setPromoMaxDiscountInput] = useState<number>(50);
  const [isCreatingPromo, setIsCreatingPromo] = useState(false);

  const normStatus = (st?: string) => {
    const s = String(st || 'approved').toLowerCase();
    if (s === 'pending_approval' || s === 'pending_review') return 'pending_review';
    if (s === 'rejected') return 'rejected';
    return 'approved';
  };
  const pendingApprovalsCount = pendingVendorProducts.filter((p) => normStatus(p.approval_status) === 'pending_review').length;
  const filteredApprovals = pendingVendorProducts.filter((p) =>
    approvalStatusFilter === 'ALL' ? true : normStatus(p.approval_status) === approvalStatusFilter
  );

  useEffect(() => {
    if (activeTab === 'pendingCatalog') {
      setPendingCatLoading(true);
      adminApi
        .getPendingCatalogSubmissions('pending')
        .then((rows) => setPendingCatalogItems(Array.isArray(rows) ? rows : []))
        .catch(() => setPendingCatalogItems([]))
        .finally(() => setPendingCatLoading(false));
    }
  }, [activeTab]);

  const handlePublishCatalogSubmission = async (sub: any) => {
    const draft = pendingCatDrafts[sub.id] || {};
    setPendingCatMsg(null);
    try {
      await adminApi.publishPendingCatalogSubmission(sub.id, {
        name_en: draft.name_en ?? sub.name_en,
        name_hi: draft.name_hi ?? sub.name_hi,
        brand: draft.brand ?? sub.brand,
        category_key: draft.category_key ?? sub.category_key,
        pack_size: draft.pack_size ?? sub.pack_size,
        reference_mrp: draft.reference_mrp !== undefined ? Number(draft.reference_mrp) : (sub.reference_mrp ?? undefined),
        image_url: draft.image_url ?? sub.image_url,
        crop_pad_image: true,
      });
      setPendingCatalogItems((prev) => prev.filter((x) => x.id !== sub.id));
      setPendingCatMsg(`Published barcode ${sub.barcode_normalized} to global_catalog.`);
    } catch (e: any) {
      alert(`Publish error: ${e?.message || 'Error'}`);
    }
  };

  const handleDismissCatalogSubmission = async (sub: any) => {
    try {
      await adminApi.dismissPendingCatalogSubmission(sub.id);
      setPendingCatalogItems((prev) => prev.filter((x) => x.id !== sub.id));
    } catch (e: any) {
      alert(`Dismiss error: ${e?.message || 'Error'}`);
    }
  };

  const handleImportCsvSubmit = async () => {
    if (!csvTextInput.trim()) return;
    setCsvImporting(true);
    setCsvResultMsg(null);
    try {
      const res = await adminApi.importCatalogCsv(csvTextInput);
      setCsvResultMsg(`Imported CSV — total: ${res.total_rows}, inserted: ${res.inserted}, updated: ${res.updated}, skipped: ${res.skipped}`);
    } catch (e: any) {
      setCsvResultMsg(`CSV import error: ${e?.message || 'Failed'}`);
    } finally {
      setCsvImporting(false);
    }
  };

  const openAddCatalogModal = () => {
    setEditingItemId(null);
    setItemNameEn('');
    setItemNameHi('');
    setItemCategory(categories[0]?.id || 'Grocery');
    setItemSubcategory('');
    setItemBrand('');
    setItemVariant('');
    setItemPermittedVariants('1 kg');
    setItemSku('');
    setItemUnit('1 kg');
    setItemMrp(50);
    setItemImageUrl('');
    setItemAliases('');
    setItemImageVerified(false);
    setShowCatalogModal(true);
  };

  const openEditCatalogModal = (item: CatalogItem) => {
    setEditingItemId(item.id || null);
    setItemNameEn(item.name_en || '');
    setItemNameHi(item.name_hi || '');
    setItemCategory(item.category || 'Grocery');
    setItemSubcategory(item.subcategory || '');
    setItemBrand(item.brand || '');
    setItemVariant(item.variant || '');
    setItemPermittedVariants((item.permitted_variants || [item.default_unit || item.standard_unit || '1 kg']).join(', '));
    setItemSku(item.sku_barcode || '');
    setItemUnit(item.default_unit || item.standard_unit || '1 kg');
    setItemMrp(item.suggested_mrp ?? item.suggested_price ?? 50);
    setItemImageUrl(item.image_url || '');
    setItemAliases(item.aliases || '');
    setItemImageVerified(item.image_verified ?? Boolean(item.image_url));
    setShowCatalogModal(true);
  };

  const handleCatalogFileUpload = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    setIsUploadingImg(true);
    try {
      const uploaded = await adminApi.uploadCatalogImage(file);
      setItemImageUrl(uploaded.image_url);
      setItemImageVerified(true);
    } catch (err: any) {
      alert(`Image upload failed: ${err.message}`);
    } finally {
      setIsUploadingImg(false);
    }
  };

  const handleSaveCatalogSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    const variantsList = itemPermittedVariants
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean);
    const payload: CatalogItem = {
      name_en: itemNameEn.trim(),
      name_hi: itemNameHi.trim(),
      category: itemCategory,
      subcategory: itemSubcategory.trim() || null,
      brand: itemBrand.trim() || null,
      variant: itemVariant.trim() || itemUnit.trim(),
      permitted_variants: variantsList.length > 0 ? variantsList : [itemUnit.trim()],
      sku_barcode: itemSku.trim() || null,
      standard_unit: itemUnit.trim() || '1 kg',
      suggested_price: itemMrp,
      image_url: itemImageUrl.trim(),
      aliases: itemAliases.trim() || null,
      image_verified: Boolean(itemImageUrl.trim()) && itemImageVerified,
    };

    try {
      if (editingItemId && onUpdateCatalogItem) {
        await onUpdateCatalogItem(editingItemId, payload);
      } else {
        await onAddCatalogItem(payload);
      }
      setShowCatalogModal(false);
    } catch (err: any) {
      alert(`Failed to save catalog item: ${err.message}`);
    }
  };

  const openAddCategoryModal = () => {
    setEditingCategoryId(null);
    setCatId('');
    setCatNameEn('');
    setCatNameHi('');
    setCatIconKey('shopping_basket');
    setCatSubcategories('');
    setCatImageUrl('');
    setCatSortOrder(categories.length * 10 + 10);
    setShowCategoryModal(true);
  };

  const openEditCategoryModal = (cat: CategoryRecord) => {
    setEditingCategoryId(cat.id);
    setCatId(cat.id);
    setCatNameEn(cat.name_en);
    setCatNameHi(cat.name_hi);
    setCatIconKey(cat.icon_key || 'shopping_basket');
    setCatSubcategories((cat.subcategories || []).join(', '));
    setCatImageUrl(cat.image_url || '');
    setCatSortOrder(cat.sort_order ?? 50);
    setShowCategoryModal(true);
  };

  const handleSaveCategorySubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    const subs = catSubcategories
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean);
    try {
      if (editingCategoryId && onUpdateCategory) {
        await onUpdateCategory(editingCategoryId, {
          name_en: catNameEn.trim(),
          name_hi: catNameHi.trim(),
          icon_key: catIconKey,
          subcategories: subs,
          image_url: catImageUrl.trim() || null,
          sort_order: catSortOrder,
        });
      } else if (onCreateCategory) {
        await onCreateCategory({
          id: catId.trim().replace(/\s+/g, ''),
          name_en: catNameEn.trim(),
          name_hi: catNameHi.trim(),
          icon_key: catIconKey,
          subcategories: subs,
          image_url: catImageUrl.trim() || null,
          sort_order: catSortOrder,
          is_active: true,
        });
      }
      setShowCategoryModal(false);
    } catch (err: any) {
      alert(`Category error: ${err.message}`);
    }
  };

  const handleReviewVendorAction = async (
    product: PendingVendorProduct,
    status: 'approved' | 'rejected',
    promote: boolean = false
  ) => {
    if (!onReviewVendorProduct) return;
    let rejection_reason: string | undefined;
    if (status === 'rejected') {
      const r = window.prompt(`Short rejection reason for "${product.name_en}" (shown to vendor):`, 'MRP or product photo needs correction');
      if (r === null || !r.trim()) return;
      rejection_reason = r.trim();
    }
    const rawOv = overrideDrafts[product.id];
    const parsedOv = rawOv !== undefined && rawOv.trim() !== '' ? Number(rawOv) : undefined;
    const rawMrp = mrpDrafts[product.id];
    const parsedMrp = rawMrp !== undefined && rawMrp.trim() !== '' ? Number(rawMrp) : undefined;
    setReviewingId(product.id);
    try {
      await onReviewVendorProduct(product.id, {
        status,
        promote_to_catalog: promote,
        rejection_reason,
        notes: rejection_reason || (promote ? 'Approved & added to Master Catalog' : 'Verified for store listing'),
        ...(parsedOv !== undefined && !Number.isNaN(parsedOv) ? { admin_markup_override: Math.max(0, parsedOv) } : {}),
        ...(parsedMrp !== undefined && !Number.isNaN(parsedMrp) && parsedMrp > 0 ? { mrp: parsedMrp } : {}),
      });
    } catch (err: any) {
      alert(`Review error: ${err.message}`);
    } finally {
      setReviewingId(null);
    }
  };

  const handleSaveSettings = async () => {
    setIsSavingSettings(true);
    try {
      await onUpdateSettings({
        min_order_value: movInput,
        base_delivery_fee: baseDeliveryInput,
        per_km_fee: perKmFeeInput,
        platform_fee: platformFeeInput,
        vendor_commission_pct: commissionInput,
        max_delivery_radius_km: maxRadiusInput,
      });
      alert('Platform pricing rules updated successfully!');
    } catch (e: any) {
      alert(`Settings update error: ${e.message}`);
    } finally {
      setIsSavingSettings(false);
    }
  };

  const handleCreatePromoSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!promoCodeInput.trim()) return;
    setIsCreatingPromo(true);
    try {
      await onCreatePromo(
        promoCodeInput.trim().toUpperCase(),
        promoDiscountInput,
        promoMinOrderInput,
        promoMaxDiscountInput
      );
      setPromoCodeInput('');
      alert('Promotional code created successfully!');
    } catch (e: any) {
      alert(`Promo creation error: ${e.message}`);
    } finally {
      setIsCreatingPromo(false);
    }
  };

  const effectiveCatalog = catalog.map((item) => {
    const ov = item.id ? studioOverrides[item.id] : undefined;
    return ov ? { ...item, ...ov } : item;
  });

  const photoPriorityRank = (item: CatalogItem): number => {
    const u = (item.image_url || '').trim();
    if (!u) return 0; // blank first
    if (u.startsWith('/product-images/')) return 1; // legacy relative path next
    if (item.image_verified === false) return 2; // unverified / external_needs_review next
    return 3; // verified studio last
  };

  const filteredCatalog = effectiveCatalog
    .filter((item) => {
      if (selectedCategoryFilter !== 'All' && item.category !== selectedCategoryFilter) return false;
      const u = (item.image_url || '').trim();
      const isVerifiedStudio = Boolean(u) && item.image_verified !== false && !u.startsWith('/product-images/');
      if (photoFilter === 'verified' && !isVerifiedStudio) return false;
      if (photoFilter === 'needs_photo' && isVerifiedStudio) return false;
      if (searchQuery.trim()) {
        const q = searchQuery.toLowerCase();
        const hay = `${item.name_en} ${item.name_hi} ${item.brand || ''} ${item.sku_barcode || ''} ${item.aliases || ''} ${item.category}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    })
    .sort((a, b) => (photoFilter === 'needs_photo' ? photoPriorityRank(a) - photoPriorityRank(b) : 0));

  const needsPhotoCount = effectiveCatalog.filter((item) => {
    const u = (item.image_url || '').trim();
    return !u || item.image_verified === false || u.startsWith('/product-images/');
  }).length;
  const verifiedStudioCount = effectiveCatalog.length - needsPhotoCount;

  const allCategorySlugs = Array.from(
    new Set([
      ...categories.map((c) => c.id),
      ...catalog.map((i) => i.category).filter(Boolean),
    ])
  );

  return (
    <div className="space-y-6">
      {/* Navigation Header */}
      <div className="bg-white rounded-2xl p-5 border border-slate-200 shadow-xs flex flex-col lg:flex-row lg:items-center justify-between gap-4">
        <div>
          <div className="flex items-center space-x-2">
            <Package className="w-5 h-5 text-emerald-600" />
            <h2 className="text-sm font-extrabold text-slate-900">
              Master Catalog, Categories, Image Verification & Pricing Engine
            </h2>
          </div>
          <p className="text-xs text-slate-500 mt-0.5">
            Manage verified product images, SKUs, categories, vendor new-product approvals, and pricing rules.
          </p>
        </div>

        {/* Tab Switcher */}
        <div className="flex flex-wrap items-center gap-1 bg-slate-100 p-1 rounded-xl text-xs font-bold">
          <button
            onClick={() => setActiveTab('catalog')}
            className={`px-3 py-1.5 rounded-lg transition ${
              activeTab === 'catalog' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600 hover:text-slate-900'
            }`}
          >
            Master Catalog ({catalog.length})
          </button>
          <button
            onClick={() => setActiveTab('categories')}
            className={`px-3 py-1.5 rounded-lg transition ${
              activeTab === 'categories' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600 hover:text-slate-900'
            }`}
          >
            Categories ({categories.length})
          </button>
          <button
            onClick={() => setActiveTab('approvals')}
            className={`px-3 py-1.5 rounded-lg transition flex items-center space-x-1 ${
              activeTab === 'approvals' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600 hover:text-slate-900'
            }`}
          >
            <span>Vendor Products</span>
            {pendingApprovalsCount > 0 && (
              <span className="px-1.5 py-0.5 text-[10px] rounded-full bg-amber-100 text-amber-800">
                {pendingApprovalsCount}
              </span>
            )}
          </button>
          <button
            onClick={() => setActiveTab('pendingCatalog')}
            className={`px-3 py-1.5 rounded-lg transition flex items-center space-x-1 ${
              activeTab === 'pendingCatalog' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600 hover:text-slate-900'
            }`}
          >
            <span>Pending Catalog</span>
            {pendingCatalogItems.length > 0 && (
              <span className="px-1.5 py-0.5 text-[10px] rounded-full bg-sky-100 text-sky-800">
                {pendingCatalogItems.length}
              </span>
            )}
          </button>
          <button
            onClick={() => setActiveTab('issues')}
            className={`px-3 py-1.5 rounded-lg transition flex items-center space-x-1 ${
              activeTab === 'issues' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600 hover:text-slate-900'
            }`}
          >
            <span>Image Issues</span>
            {(imageIssues?.total_issues || 0) > 0 && (
              <span className="px-1.5 py-0.5 text-[10px] rounded-full bg-rose-100 text-rose-700">
                {imageIssues?.total_issues}
              </span>
            )}
          </button>
          <button
            onClick={() => setActiveTab('pricing')}
            className={`px-3 py-1.5 rounded-lg transition ${
              activeTab === 'pricing' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600 hover:text-slate-900'
            }`}
          >
            Pricing
          </button>
          <button
            onClick={() => setActiveTab('promos')}
            className={`px-3 py-1.5 rounded-lg transition ${
              activeTab === 'promos' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600 hover:text-slate-900'
            }`}
          >
            Promos ({promos.length})
          </button>
        </div>
      </div>

      {/* SECTION 1: Master Global Catalog */}
      {activeTab === 'catalog' && (
        <div className="space-y-4">
          <div className="flex flex-col md:flex-row md:items-center justify-between gap-3 bg-white p-4 rounded-2xl border border-slate-200">
            <div className="flex flex-1 flex-wrap items-center gap-2">
              <div className="relative flex-1 min-w-[220px]">
                <Search className="w-4 h-4 text-slate-400 absolute left-3 top-2.5" />
                <input
                  type="text"
                  value={searchQuery}
                  onChange={(e) => setSearchQuery(e.target.value)}
                  placeholder="Search EN, Hindi, Hinglish, brand, SKU..."
                  className="w-full pl-9 pr-3 py-1.5 text-xs bg-slate-50 border border-slate-200 rounded-xl outline-none"
                />
              </div>
              <select
                value={selectedCategoryFilter}
                onChange={(e) => setSelectedCategoryFilter(e.target.value)}
                className="text-xs px-3 py-1.5 bg-slate-50 border border-slate-200 rounded-xl font-semibold"
              >
                <option value="All">All Categories</option>
                {allCategorySlugs.map((slug) => (
                  <option key={slug} value={slug}>
                    {slug}
                  </option>
                ))}
              </select>
              <div className="flex items-center bg-slate-100 rounded-xl p-0.5 text-[11px] font-bold">
                <button
                  type="button"
                  onClick={() => setPhotoFilter('all')}
                  className={`px-2.5 py-1 rounded-lg transition ${photoFilter === 'all' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600 hover:text-slate-900'}`}
                >
                  All ({effectiveCatalog.length})
                </button>
                <button
                  type="button"
                  onClick={() => setPhotoFilter('verified')}
                  className={`px-2.5 py-1 rounded-lg transition ${photoFilter === 'verified' ? 'bg-white text-emerald-800 shadow-xs' : 'text-slate-600 hover:text-slate-900'}`}
                >
                  Verified Studio ({verifiedStudioCount})
                </button>
                <button
                  type="button"
                  onClick={() => setPhotoFilter('needs_photo')}
                  className={`px-2.5 py-1 rounded-lg transition ${photoFilter === 'needs_photo' ? 'bg-white text-rose-700 shadow-xs' : 'text-slate-600 hover:text-slate-900'}`}
                >
                  Needs Better Photo ({needsPhotoCount})
                </button>
              </div>
            </div>

            <div className="flex items-center gap-2">
              <button
                onClick={() => setShowCsvModal((v) => !v)}
                className="px-3 py-2 bg-slate-900 hover:bg-slate-800 text-white rounded-xl text-xs font-bold shadow-xs flex items-center space-x-1.5 transition"
              >
                <Upload className="w-3.5 h-3.5" />
                <span>Import CSV</span>
              </button>
              <button
                onClick={openAddCatalogModal}
                className="px-3.5 py-2 bg-emerald-600 hover:bg-emerald-700 text-white rounded-xl text-xs font-bold shadow-xs flex items-center space-x-1.5 transition"
              >
                <Plus className="w-3.5 h-3.5" />
                <span>Add Product to Master Catalog</span>
              </button>
            </div>
          </div>

          {showCsvModal && (
            <div className="bg-white rounded-2xl p-4 border border-slate-200 shadow-xs space-y-2 text-xs">
              <div className="flex items-center justify-between">
                <h4 className="font-bold text-slate-900">Bulk Import Indian FMCG CSV into global_catalog</h4>
                <button onClick={() => setShowCsvModal(false)} className="text-slate-400 hover:text-slate-700">
                  <X className="w-4 h-4" />
                </button>
              </div>
              <p className="text-[11px] text-slate-500 font-mono">
                Columns: barcode,name_en,name_hi,brand,category_key,pack_size,reference_mrp,image_url
              </p>
              <textarea
                rows={4}
                value={csvTextInput}
                onChange={(e) => setCsvTextInput(e.target.value)}
                placeholder="barcode,name_en,name_hi,brand,category_key,pack_size,reference_mrp,image_url"
                className="w-full p-2 border border-slate-200 rounded-xl font-mono text-[11px]"
              />
              <div className="flex items-center gap-3">
                <button
                  disabled={csvImporting || !csvTextInput.trim()}
                  onClick={() => void handleImportCsvSubmit()}
                  className="px-3.5 py-1.5 bg-emerald-600 hover:bg-emerald-700 text-white rounded-lg font-bold disabled:opacity-50"
                >
                  {csvImporting ? 'Importing...' : 'Run CSV Import'}
                </button>
                {csvResultMsg && <span className="text-[11px] font-semibold text-emerald-800">{csvResultMsg}</span>}
              </div>
            </div>
          )}

          <div className="grid grid-cols-1 sm:grid-cols-2 md:grid-cols-3 lg:grid-cols-4 gap-4">
            {filteredCatalog.map((item) => {
              const resolvedImg = adminApi.resolveMediaUrl(item.image_url);
              const isVerified = item.image_verified !== false && Boolean(resolvedImg);
              return (
                <div
                  key={item.id}
                  className="bg-white rounded-2xl p-4 border border-slate-200 shadow-xs hover:border-emerald-500 hover:shadow-md transition flex flex-col justify-between"
                >
                  <div>
                    <div className="relative w-full h-36 rounded-xl mb-3 bg-slate-50 border border-slate-100 flex items-center justify-center overflow-hidden">
                      {resolvedImg ? (
                        <img
                          src={resolvedImg}
                          alt={item.name_en}
                          className="w-full h-full object-contain p-2 bg-white"
                        />
                      ) : (
                        <div className="flex flex-col items-center text-slate-400 text-[11px]">
                          <ImageOff className="w-6 h-6 mb-1" />
                          <span>No Verified Photo</span>
                        </div>
                      )}
                      <span
                        className={`absolute top-2 right-2 text-[9px] font-bold px-2 py-0.5 rounded-full ${
                          isVerified ? 'bg-emerald-100 text-emerald-800' : 'bg-rose-100 text-rose-700'
                        }`}
                      >
                        {isVerified ? 'Verified' : 'Needs Photo'}
                      </span>
                    </div>

                    <div className="flex items-center justify-between gap-1">
                      <span className="text-[10px] font-bold uppercase tracking-wider text-emerald-800 bg-emerald-50 px-2 py-0.5 rounded">
                        {item.category}
                      </span>
                      {item.brand && (
                        <span className="text-[10px] font-bold text-slate-500 truncate">{item.brand}</span>
                      )}
                    </div>
                    <h4 className="font-bold text-slate-900 text-xs mt-1.5 leading-snug">{item.name_en}</h4>
                    <div className="text-[11px] text-slate-500">{item.name_hi}</div>
                    {item.sku_barcode && (
                      <div className="text-[10px] text-slate-400 mt-1 font-mono">SKU: {item.sku_barcode}</div>
                    )}
                    {item.permitted_variants && item.permitted_variants.length > 1 && (
                      <div className="text-[10px] text-slate-500 mt-1">
                        Variants: {item.permitted_variants.join(', ')}
                      </div>
                    )}
                  </div>

                  <div className="mt-3 pt-3 border-t border-slate-100 flex items-center justify-between">
                    <div>
                      <span className="text-xs font-black text-slate-900">
                        ₹{item.suggested_price || item.suggested_mrp}
                      </span>
                      <span className="text-[10px] text-slate-400 ml-1">
                        / {item.standard_unit || item.default_unit || '1 kg'}
                      </span>
                    </div>
                    <div className="flex items-center space-x-1">
                      {item.id && (
                        <button
                          type="button"
                          onClick={() =>
                            setStudioTarget({
                              kind: 'catalog',
                              id: item.id!,
                              name: item.name_en,
                              subtitle: `${item.category}${item.sku_barcode ? ` · ${item.sku_barcode}` : ''}`,
                              currentImageUrl: item.image_url,
                            })
                          }
                          className="px-2 py-1 rounded-lg bg-emerald-50 hover:bg-emerald-100 text-emerald-800 text-[10px] font-bold flex items-center gap-1 transition"
                          title="Open Photo Studio (512×512 #FFFFFF WebP)"
                        >
                          <Sparkles className="w-3 h-3" />
                          <span>Photo Studio</span>
                        </button>
                      )}
                      <button
                        onClick={() => openEditCatalogModal(item)}
                        className="text-slate-500 hover:text-emerald-700 p-1"
                        title="Edit Product & Photo"
                      >
                        <Edit className="w-3.5 h-3.5" />
                      </button>
                      {onDeleteCatalogItem && item.id && (
                        <button
                          onClick={() => {
                            if (window.confirm(`Delete '${item.name_en}' from Global Catalog?`)) {
                              onDeleteCatalogItem(item.id!);
                            }
                          }}
                          className="text-slate-400 hover:text-rose-600 p-1"
                          title="Delete Product"
                        >
                          <Trash2 className="w-3.5 h-3.5" />
                        </button>
                      )}
                    </div>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      )}

      {/* SECTION 2: Categories & Subcategories */}
      {activeTab === 'categories' && (
        <div className="space-y-4">
          <div className="flex items-center justify-between bg-white p-4 rounded-2xl border border-slate-200">
            <div className="flex items-center space-x-2">
              <FolderTree className="w-4 h-4 text-emerald-600" />
              <span className="text-xs font-bold text-slate-700">
                Customer App Categories & Subcategories (Ordered by sort priority)
              </span>
            </div>
            <button
              onClick={openAddCategoryModal}
              className="px-3.5 py-2 bg-emerald-600 hover:bg-emerald-700 text-white rounded-xl text-xs font-bold flex items-center space-x-1.5"
            >
              <Plus className="w-3.5 h-3.5" />
              <span>Add Category</span>
            </button>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
            {categories.map((cat) => (
              <div key={cat.id} className="bg-white rounded-2xl p-4 border border-slate-200 shadow-xs space-y-2">
                <div className="flex items-start justify-between">
                  <div>
                    <span className="text-[10px] font-mono text-slate-400">#{cat.sort_order} • {cat.id}</span>
                    <h4 className="text-xs font-extrabold text-slate-900">{cat.name_en}</h4>
                    <div className="text-[11px] text-slate-500">{cat.name_hi}</div>
                  </div>
                  <div className="flex items-center space-x-1">
                    <button
                      onClick={() => openEditCategoryModal(cat)}
                      className="p-1 text-slate-500 hover:text-emerald-700"
                    >
                      <Edit className="w-3.5 h-3.5" />
                    </button>
                    {onDeleteCategory && (
                      <button
                        onClick={() => {
                          if (window.confirm(`Delete category '${cat.name_en}'?`)) {
                            onDeleteCategory(cat.id);
                          }
                        }}
                        className="p-1 text-slate-400 hover:text-rose-600"
                      >
                        <Trash2 className="w-3.5 h-3.5" />
                      </button>
                    )}
                  </div>
                </div>
                {cat.subcategories?.length > 0 && (
                  <div className="flex flex-wrap gap-1 pt-1">
                    {cat.subcategories.map((sub) => (
                      <span
                        key={sub}
                        className="px-2 py-0.5 bg-slate-100 text-slate-600 rounded-md text-[10px] font-semibold"
                      >
                        {sub}
                      </span>
                    ))}
                  </div>
                )}
              </div>
            ))}
          </div>
        </div>
      )}

      {/* SECTION 3: Vendor New-Product Approval Queue */}
      {activeTab === 'approvals' && (
        <div className="space-y-4">
          <div className="flex items-center justify-between bg-white p-4 rounded-2xl border border-slate-200">
            <div className="text-xs font-bold text-slate-700">
              Review Vendor Custom Product Proposals (Approving preserves vendor price & stock)
            </div>
            <select
              value={approvalStatusFilter}
              onChange={(e) => setApprovalStatusFilter(e.target.value as any)}
              className="text-xs px-3 py-1.5 bg-slate-50 border border-slate-200 rounded-xl font-bold"
            >
              <option value="pending_review">Pending Review</option>
              <option value="approved">Approved</option>
              <option value="rejected">Rejected</option>
              <option value="ALL">All Submissions</option>
            </select>
          </div>

          {filteredApprovals.length === 0 ? (
            <div className="bg-white rounded-2xl p-8 border border-slate-200 text-center text-xs text-slate-500">
              No vendor products in "{approvalStatusFilter}" state.
            </div>
          ) : (
            <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
              {filteredApprovals.map((p) => {
                const resolved = adminApi.resolveMediaUrl(p.image_url);
                const st = normStatus(p.approval_status);
                const vp = Number(p.vendor_price ?? p.price ?? 0);
                const effMrpStr = mrpDrafts[p.id] ?? (p.mrp ? String(p.mrp) : '');
                const effMrp = effMrpStr.trim() !== '' ? Number(effMrpStr) : null;
                const ovStr = overrideDrafts[p.id] ?? (p.admin_markup_override !== null && p.admin_markup_override !== undefined ? String(p.admin_markup_override) : '');
                const autoMk = Number(p.platform_markup ?? 0);
                const chosenMk = ovStr.trim() !== '' ? Math.max(0, Number(ovStr) || 0) : autoMk;
                const previewDisplay = vp + chosenMk;
                const exceedsMrp = effMrp !== null && effMrp > 0 && previewDisplay > effMrp;
                return (
                  <div key={p.id} className="bg-white rounded-2xl p-4 border border-slate-200 shadow-xs flex gap-4">
                    <div className="w-24 h-24 rounded-xl bg-slate-50 border border-slate-200 flex items-center justify-center shrink-0 overflow-hidden">
                      {resolved ? (
                        <img src={resolved} alt={p.name_en} className="w-full h-full object-contain p-1 bg-white" />
                      ) : (
                        <div className="flex flex-col items-center text-[10px] text-rose-600 font-bold text-center p-1">
                          <ImageOff className="w-5 h-5 mb-1" />
                          <span>Missing Photo</span>
                        </div>
                      )}
                    </div>
                    <div className="flex-1 min-w-0 space-y-1.5">
                      <div className="flex flex-wrap items-center justify-between gap-1.5">
                        <div className="flex flex-wrap items-center gap-1.5">
                          <span className="text-[10px] font-bold px-2 py-0.5 rounded bg-emerald-50 text-emerald-800">
                            {p.category}
                          </span>
                          {p.review_reason && (
                            <span className="text-[10px] font-mono font-bold px-2 py-0.5 rounded bg-amber-50 text-amber-800 border border-amber-200">
                              {p.review_reason}
                            </span>
                          )}
                        </div>
                        <span
                          className={`text-[10px] font-bold px-2 py-0.5 rounded ${
                            st === 'approved'
                              ? 'bg-emerald-100 text-emerald-800'
                              : st === 'rejected'
                              ? 'bg-rose-100 text-rose-800'
                              : 'bg-amber-100 text-amber-800'
                          }`}
                        >
                          {st}
                        </span>
                      </div>
                      <h4 className="font-bold text-slate-900 text-xs truncate">{p.name_en}</h4>
                      <div className="text-[11px] text-slate-500 truncate">{p.name_hi}</div>
                      <div className="text-[11px] text-slate-600">
                        Store: <span className="font-bold">{p.shop_name || p.store_id}</span> • Vendor Price:{' '}
                        <span className="font-bold">₹{vp}</span> / {p.unit} • Stock: {p.stock_quantity}
                      </div>
                      <div className="text-[11px] text-slate-600 flex flex-wrap gap-3">
                        <span>Entered MRP: <b>{p.mrp ? `₹${p.mrp}` : '—'}</b></span>
                        {p.catalog_mrp ? <span>Catalog Ref MRP: <b>₹{p.catalog_mrp}</b></span> : null}
                        <span>Auto Markup: <b>+₹{autoMk}</b></span>
                      </div>
                      <div className="grid grid-cols-2 gap-2 pt-1 text-[11px]">
                        <label className="space-y-0.5">
                          <span className="text-[10px] font-bold text-slate-500 block">Edit MRP (₹)</span>
                          <input
                            type="number"
                            min="0"
                            step="1"
                            placeholder="Optional"
                            value={effMrpStr}
                            onChange={(e) => setMrpDrafts((prev) => ({ ...prev, [p.id]: e.target.value }))}
                            className="w-full px-2 py-1 border border-slate-200 rounded-lg font-bold"
                          />
                        </label>
                        <label className="space-y-0.5">
                          <span className="text-[10px] font-bold text-slate-500 block">Admin Markup Override (₹)</span>
                          <input
                            type="number"
                            min="0"
                            step="1"
                            placeholder={`Auto (+₹${autoMk})`}
                            value={ovStr}
                            onChange={(e) => setOverrideDrafts((prev) => ({ ...prev, [p.id]: e.target.value }))}
                            className="w-full px-2 py-1 border border-slate-200 rounded-lg font-bold"
                          />
                        </label>
                      </div>
                      <div className={`text-[11px] font-bold ${exceedsMrp ? 'text-rose-700' : 'text-emerald-800'}`}>
                        Admin Preview Display Price: ₹{previewDisplay.toFixed(2)}
                        {exceedsMrp ? ` — Error: exceeds MRP ₹${effMrp}` : ''}
                      </div>
                      {st === 'rejected' && p.rejection_reason && (
                        <div className="text-[10px] text-rose-700 font-semibold">Reason: {p.rejection_reason}</div>
                      )}
                      <div className="flex flex-wrap gap-2 pt-1">
                        <button
                          disabled={reviewingId === p.id || exceedsMrp}
                          onClick={() => handleReviewVendorAction(p, 'approved', false)}
                          className="px-2.5 py-1 bg-emerald-600 hover:bg-emerald-700 text-white rounded-lg text-[11px] font-bold flex items-center space-x-1 disabled:opacity-50"
                        >
                          <CheckCircle2 className="w-3 h-3" />
                          <span>Approve</span>
                        </button>
                        {!p.global_product_id && (
                          <button
                            disabled={reviewingId === p.id || exceedsMrp}
                            onClick={() => handleReviewVendorAction(p, 'approved', true)}
                            className="px-2.5 py-1 bg-slate-900 hover:bg-slate-800 text-white rounded-lg text-[11px] font-bold disabled:opacity-50"
                          >
                            Approve + Add to Master
                          </button>
                        )}
                        <button
                          disabled={reviewingId === p.id}
                          onClick={() => handleReviewVendorAction(p, 'rejected', false)}
                          className="px-2.5 py-1 bg-rose-50 hover:bg-rose-100 text-rose-700 rounded-lg text-[11px] font-bold flex items-center space-x-1"
                        >
                          <XCircle className="w-3 h-3" />
                          <span>Reject</span>
                        </button>
                      </div>
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </div>
      )}

      {/* SECTION 3b: Pending Catalog Queue (Vendor-submitted missing barcodes) */}
      {activeTab === 'pendingCatalog' && (
        <div className="space-y-4">
          <div className="bg-white rounded-2xl p-4 border border-slate-200 flex items-center justify-between text-xs">
            <span className="font-bold text-slate-700">
              Pending Catalog Queue — Publish missing barcodes so every future shop scan hits Tier 1 cache
            </span>
            {pendingCatLoading && <span className="text-slate-400">Loading...</span>}
          </div>
          {pendingCatMsg && (
            <div className="px-3 py-2 rounded-xl bg-emerald-50 border border-emerald-200 text-xs font-bold text-emerald-900">
              {pendingCatMsg}
            </div>
          )}
          {pendingCatalogItems.length === 0 ? (
            <div className="bg-white rounded-2xl p-8 border border-slate-200 text-center text-xs text-slate-500">
              No pending barcode submissions in queue.
            </div>
          ) : (
            <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
              {pendingCatalogItems.map((sub: any) => {
                const draft = pendingCatDrafts[sub.id] || {};
                const imgResolved = adminApi.resolveMediaUrl(draft.image_url ?? sub.image_url ?? '');
                const upd = (k: string, v: any) =>
                  setPendingCatDrafts((prev) => ({ ...prev, [sub.id]: { ...(prev[sub.id] || {}), [k]: v } }));
                return (
                  <div key={sub.id} className="bg-white rounded-2xl p-4 border border-slate-200 shadow-xs flex gap-4 text-xs">
                    <div className="w-20 h-20 rounded-xl bg-slate-50 border border-slate-200 flex items-center justify-center shrink-0 overflow-hidden">
                      {imgResolved ? (
                        <img src={imgResolved} alt={sub.name_en} className="w-full h-full object-contain p-1 bg-white" />
                      ) : (
                        <ImageOff className="w-5 h-5 text-slate-400" />
                      )}
                    </div>
                    <div className="flex-1 space-y-1.5 min-w-0">
                      <div className="flex items-center justify-between gap-2">
                        <span className="font-mono font-bold text-[11px] px-2 py-0.5 rounded bg-slate-100 text-slate-800">
                          {sub.barcode_normalized}
                        </span>
                        <span className="text-[10px] text-slate-500 truncate">{sub.shop_name || sub.submitted_by_store_id || ''}</span>
                      </div>
                      <div className="grid grid-cols-2 gap-1.5 text-[11px]">
                        <input value={draft.name_en ?? sub.name_en ?? ''} onChange={(e) => upd('name_en', e.target.value)} placeholder="Name EN" className="p-1.5 border border-slate-200 rounded-lg font-bold" />
                        <input value={draft.name_hi ?? sub.name_hi ?? ''} onChange={(e) => upd('name_hi', e.target.value)} placeholder="Name HI" className="p-1.5 border border-slate-200 rounded-lg" />
                        <input value={draft.brand ?? sub.brand ?? ''} onChange={(e) => upd('brand', e.target.value)} placeholder="Brand" className="p-1.5 border border-slate-200 rounded-lg" />
                        <input value={draft.category_key ?? sub.category_key ?? ''} onChange={(e) => upd('category_key', e.target.value)} placeholder="Category" className="p-1.5 border border-slate-200 rounded-lg" />
                        <input value={draft.pack_size ?? sub.pack_size ?? ''} onChange={(e) => upd('pack_size', e.target.value)} placeholder="Pack Size" className="p-1.5 border border-slate-200 rounded-lg" />
                        <input type="number" value={draft.reference_mrp ?? sub.reference_mrp ?? ''} onChange={(e) => upd('reference_mrp', e.target.value)} placeholder="Ref MRP ₹" className="p-1.5 border border-slate-200 rounded-lg" />
                      </div>
                      <div className="flex flex-wrap gap-2 pt-1">
                        <button
                          type="button"
                          onClick={() =>
                            setStudioTarget({
                              kind: 'pending',
                              id: sub.id,
                              name: draft.name_en ?? sub.name_en ?? sub.barcode_normalized,
                              subtitle: `Pending Barcode · ${sub.barcode_normalized}`,
                              currentImageUrl: draft.image_url ?? sub.image_url ?? '',
                            })
                          }
                          className="px-2.5 py-1 bg-emerald-50 hover:bg-emerald-100 text-emerald-800 rounded-lg text-[11px] font-bold flex items-center gap-1"
                        >
                          <Sparkles className="w-3 h-3" />
                          <span>Upgrade Photo</span>
                        </button>
                        <button onClick={() => void handlePublishCatalogSubmission(sub)} className="px-2.5 py-1 bg-emerald-600 hover:bg-emerald-700 text-white rounded-lg text-[11px] font-bold">
                          Publish to global_catalog
                        </button>
                        <button onClick={() => void handleDismissCatalogSubmission(sub)} className="px-2.5 py-1 bg-slate-100 hover:bg-slate-200 text-slate-700 rounded-lg text-[11px] font-bold">
                          Dismiss
                        </button>
                      </div>
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </div>
      )}

      {/* SECTION 4: Missing / Unverified Image Audit */}
      {activeTab === 'issues' && (
        <div className="space-y-4">
          <div className="bg-white rounded-2xl p-5 border border-slate-200">
            <div className="flex items-center space-x-2 mb-3">
              <AlertTriangle className="w-4 h-4 text-rose-600" />
              <h3 className="text-sm font-extrabold text-slate-900">
                Missing or Unverified Images ({imageIssues?.total_issues || 0})
              </h3>
            </div>
            {(imageIssues?.total_issues || 0) === 0 ? (
              <p className="text-xs text-emerald-700 font-semibold">
                All master catalog and store items currently have verified photos!
              </p>
            ) : (
              <div className="space-y-4 text-xs">
                {(imageIssues?.master_issues?.length || 0) > 0 && (
                  <div>
                    <h4 className="font-bold text-slate-700 mb-2">
                      Master Catalog Items ({imageIssues?.master_issues.length})
                    </h4>
                    <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
                      {imageIssues?.master_issues.map((m) => (
                        <div key={m.id} className="p-3 rounded-xl border border-rose-200 bg-rose-50/40 flex items-center justify-between">
                          <div>
                            <div className="font-bold text-slate-900">{m.name_en}</div>
                            <div className="text-[11px] text-slate-500">{m.category} • {m.issue_type}</div>
                          </div>
                          <button
                            onClick={() => openEditCatalogModal(m)}
                            className="px-3 py-1 bg-emerald-600 text-white rounded-lg font-bold text-[11px]"
                          >
                            Fix Image
                          </button>
                        </div>
                      ))}
                    </div>
                  </div>
                )}

                {(imageIssues?.store_issues?.length || 0) > 0 && (
                  <div>
                    <h4 className="font-bold text-slate-700 mb-2">
                      Store Product Items ({imageIssues?.store_issues.length})
                    </h4>
                    <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
                      {imageIssues?.store_issues.map((s) => (
                        <div key={s.id} className="p-3 rounded-xl border border-amber-200 bg-amber-50/40 flex items-center justify-between">
                          <div>
                            <div className="font-bold text-slate-900">{s.name_en}</div>
                            <div className="text-[11px] text-slate-500">
                              {s.shop_name} • {s.image_status} ({s.approval_status})
                            </div>
                          </div>
                          <button
                            onClick={() => setActiveTab('approvals')}
                            className="px-3 py-1 bg-slate-900 text-white rounded-lg font-bold text-[11px]"
                          >
                            Review
                          </button>
                        </div>
                      ))}
                    </div>
                  </div>
                )}
              </div>
            )}
          </div>
        </div>
      )}

      {/* SECTION 5: Pricing Engine Rules */}
      {activeTab === 'pricing' && (
        <div className="bg-white rounded-2xl p-6 border border-slate-200 shadow-xs space-y-6">
          <div className="border-b border-slate-100 pb-3">
            <h3 className="text-sm font-extrabold text-slate-900">
              Automated Rural Pricing Engine Configuration
            </h3>
            <p className="text-xs text-slate-500">
              Configure Minimum Order Value (MOV), tiered delivery fee calculations, and platform fee policies.
            </p>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-2 gap-6 text-xs">
            <div className="space-y-1.5">
              <label className="font-bold text-slate-700 block">Minimum Order Value (MOV) in INR:</label>
              <div className="flex items-center space-x-2">
                <span className="font-bold text-slate-500">₹</span>
                <input
                  type="number"
                  value={movInput}
                  onChange={(e) => setMovInput(parseFloat(e.target.value) || 0)}
                  className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl font-bold outline-none"
                />
              </div>
            </div>

            <div className="space-y-1.5">
              <label className="font-bold text-slate-700 block">Base Delivery Fee (First 2 km):</label>
              <div className="flex items-center space-x-2">
                <span className="font-bold text-slate-500">₹</span>
                <input
                  type="number"
                  value={baseDeliveryInput}
                  onChange={(e) => setBaseDeliveryInput(parseFloat(e.target.value) || 0)}
                  className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl font-bold outline-none"
                />
              </div>
            </div>

            <div className="space-y-1.5">
              <label className="font-bold text-slate-700 block">Per KM Distance Surcharge:</label>
              <div className="flex items-center space-x-2">
                <span className="font-bold text-slate-500">₹</span>
                <input
                  type="number"
                  value={perKmFeeInput}
                  onChange={(e) => setPerKmFeeInput(parseFloat(e.target.value) || 0)}
                  className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl font-bold outline-none"
                />
              </div>
            </div>

            <div className="space-y-1.5">
              <label className="font-bold text-slate-700 block">Fixed Platform Convenience Fee (₹):</label>
              <div className="flex items-center space-x-2">
                <span className="font-bold text-slate-500">₹</span>
                <input
                  type="number"
                  value={platformFeeInput}
                  onChange={(e) => setPlatformFeeInput(parseFloat(e.target.value) || 0)}
                  className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl font-bold outline-none"
                />
              </div>
            </div>

            <div className="space-y-1.5">
              <label className="font-bold text-slate-700 block">Vendor Commission %:</label>
              <input
                type="number"
                value={commissionInput}
                onChange={(e) => setCommissionInput(parseFloat(e.target.value) || 0)}
                className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl font-bold outline-none"
              />
            </div>

            <div className="space-y-1.5">
              <label className="font-bold text-slate-700 block">
                Default Service Radius (KM, 0.5–{settings?.max_configurable_delivery_radius_km || 50}):
              </label>
              <input
                type="number"
                step="0.5"
                min={0.5}
                max={settings?.max_configurable_delivery_radius_km || 50}
                value={maxRadiusInput}
                onChange={(e) => setMaxRadiusInput(parseFloat(e.target.value) || 8)}
                className="w-full p-2.5 bg-slate-50 border border-slate-200 rounded-xl font-bold outline-none"
              />
            </div>
          </div>

          <div className="pt-4 border-t border-slate-100 flex justify-end">
            <button
              onClick={handleSaveSettings}
              disabled={isSavingSettings}
              className="px-6 py-2.5 bg-slate-900 hover:bg-slate-800 text-white font-bold text-xs rounded-xl shadow-md transition flex items-center space-x-2"
            >
              <Save className="w-4 h-4 text-emerald-400" />
              <span>Save Pricing Engine Rules</span>
            </button>
          </div>
          <div className="pt-4">
            <CategoryPricingRulesCard />
          </div>
        </div>
      )}

      {/* SECTION 6: Promotional Codes */}
      {activeTab === 'promos' && (
        <div className="space-y-6">
          <div className="bg-white rounded-2xl p-5 border border-slate-200 shadow-xs">
            <h3 className="text-sm font-extrabold text-slate-900 mb-3">
              Create Promotional Discount Promo Code
            </h3>
            <form onSubmit={handleCreatePromoSubmit} className="grid grid-cols-1 sm:grid-cols-2 md:grid-cols-5 gap-3 text-xs">
              <div>
                <label className="font-bold text-slate-700 block mb-1">Promo Code:</label>
                <input
                  type="text"
                  value={promoCodeInput}
                  onChange={(e) => setPromoCodeInput(e.target.value.toUpperCase())}
                  placeholder="GAON30"
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-lg font-mono font-bold uppercase outline-none"
                  required
                />
              </div>
              <div>
                <label className="font-bold text-slate-700 block mb-1">Discount %:</label>
                <input
                  type="number"
                  value={promoDiscountInput}
                  onChange={(e) => setPromoDiscountInput(parseFloat(e.target.value) || 0)}
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-lg font-bold outline-none"
                  required
                />
              </div>
              <div>
                <label className="font-bold text-slate-700 block mb-1">Min Order (₹):</label>
                <input
                  type="number"
                  value={promoMinOrderInput}
                  onChange={(e) => setPromoMinOrderInput(parseFloat(e.target.value) || 0)}
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-lg font-bold outline-none"
                  required
                />
              </div>
              <div>
                <label className="font-bold text-slate-700 block mb-1">Max Discount (₹):</label>
                <input
                  type="number"
                  value={promoMaxDiscountInput}
                  onChange={(e) => setPromoMaxDiscountInput(parseFloat(e.target.value) || 0)}
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-lg font-bold outline-none"
                  required
                />
              </div>
              <div className="flex items-end">
                <button
                  type="submit"
                  disabled={isCreatingPromo}
                  className="w-full py-2 bg-emerald-600 hover:bg-emerald-700 text-white font-bold text-xs rounded-lg shadow-xs transition flex items-center justify-center space-x-1"
                >
                  <Tag className="w-3.5 h-3.5" />
                  <span>Activate Promo</span>
                </button>
              </div>
            </form>
          </div>

          <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
            <table className="w-full text-left text-xs">
              <thead className="bg-slate-50 text-slate-500 uppercase text-[10px] font-bold tracking-wider border-b border-slate-200">
                <tr>
                  <th className="px-6 py-3">Code</th>
                  <th className="px-6 py-3">Discount</th>
                  <th className="px-6 py-3">Min Order Value</th>
                  <th className="px-6 py-3">Max Discount Cap</th>
                  <th className="px-6 py-3">Status</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 font-medium text-slate-700">
                {promos.map((p) => (
                  <tr key={p.id} className="hover:bg-slate-50/80 transition">
                    <td className="px-6 py-3.5 font-mono font-bold text-emerald-800">{p.code}</td>
                    <td className="px-6 py-3.5 font-bold text-slate-900">{p.discount_pct}% OFF</td>
                    <td className="px-6 py-3.5">₹{p.min_order_value}</td>
                    <td className="px-6 py-3.5">₹{p.max_discount}</td>
                    <td className="px-6 py-3.5">
                      <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-emerald-100 text-emerald-800">
                        Active
                      </span>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* Add / Edit Master Catalog Product Modal */}
      {showCatalogModal && (
        <div className="fixed inset-0 bg-slate-950/75 z-50 flex items-center justify-center p-4 backdrop-blur-xs">
          <div className="bg-white rounded-3xl max-w-lg w-full max-h-[92vh] overflow-y-auto p-6 space-y-4 shadow-2xl border border-slate-200">
            <div className="flex items-center justify-between pb-2 border-b border-slate-100">
              <h3 className="text-sm font-black text-slate-900 uppercase">
                {editingItemId ? 'Edit Master Catalog Product' : 'Add Global Catalog Product'}
              </h3>
              <button onClick={() => setShowCatalogModal(false)} className="text-slate-400">
                <X className="w-5 h-5" />
              </button>
            </div>

            <form onSubmit={handleSaveCatalogSubmit} className="space-y-3 text-xs">
              <div className="flex items-center space-x-3 bg-slate-50 p-3 rounded-2xl border border-slate-200">
                <div className="w-20 h-20 rounded-xl bg-white border border-slate-200 flex items-center justify-center overflow-hidden shrink-0">
                  {adminApi.resolveMediaUrl(itemImageUrl) ? (
                    <img
                      src={adminApi.resolveMediaUrl(itemImageUrl)}
                      alt="Preview"
                      className="w-full h-full object-contain p-1"
                    />
                  ) : (
                    <ImageOff className="w-6 h-6 text-slate-400" />
                  )}
                </div>
                <div className="flex-1 space-y-2">
                  <label className="inline-flex items-center space-x-1.5 px-3 py-1.5 bg-slate-900 text-white rounded-lg font-bold cursor-pointer">
                    <Upload className="w-3.5 h-3.5" />
                    <span>{isUploadingImg ? 'Uploading...' : 'Upload Product Photo'}</span>
                    <input type="file" accept="image/*" className="hidden" onChange={handleCatalogFileUpload} />
                  </label>
                  <label className="flex items-center space-x-2 text-[11px] font-semibold text-slate-600">
                    <input
                      type="checkbox"
                      checked={itemImageVerified}
                      onChange={(e) => setItemImageVerified(e.target.checked)}
                    />
                    <span>Mark photo as visually verified</span>
                  </label>
                </div>
              </div>

              <div>
                <label className="font-bold text-slate-700 block mb-1">Image URL (Verified Storage / CDN):</label>
                <input
                  type="text"
                  value={itemImageUrl}
                  onChange={(e) => setItemImageUrl(e.target.value)}
                  placeholder="https://... or upload file above"
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none text-[11px]"
                />
              </div>

              <div className="grid grid-cols-2 gap-2">
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Name (English) *:</label>
                  <input
                    type="text"
                    value={itemNameEn}
                    onChange={(e) => setItemNameEn(e.target.value)}
                    placeholder="Colgate Strong Teeth"
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                    required
                  />
                </div>
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Name (Hindi) *:</label>
                  <input
                    type="text"
                    value={itemNameHi}
                    onChange={(e) => setItemNameHi(e.target.value)}
                    placeholder="कोलगेट टूथपेस्ट"
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                    required
                  />
                </div>
              </div>

              <div className="grid grid-cols-2 gap-2">
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Category *:</label>
                  <select
                    value={itemCategory}
                    onChange={(e) => setItemCategory(e.target.value)}
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                  >
                    {allCategorySlugs.map((slug) => (
                      <option key={slug} value={slug}>
                        {slug}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Subcategory:</label>
                  <input
                    type="text"
                    value={itemSubcategory}
                    onChange={(e) => setItemSubcategory(e.target.value)}
                    placeholder="Oral Care"
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                  />
                </div>
              </div>

              <div className="grid grid-cols-2 gap-2">
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Brand:</label>
                  <input
                    type="text"
                    value={itemBrand}
                    onChange={(e) => setItemBrand(e.target.value)}
                    placeholder="Colgate / Philips"
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                  />
                </div>
                <div>
                  <label className="font-bold text-slate-700 block mb-1">SKU / Barcode:</label>
                  <input
                    type="text"
                    value={itemSku}
                    onChange={(e) => setItemSku(e.target.value)}
                    placeholder="8901314010012"
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                  />
                </div>
              </div>

              <div className="grid grid-cols-3 gap-2">
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Default Unit *:</label>
                  <input
                    type="text"
                    value={itemUnit}
                    onChange={(e) => setItemUnit(e.target.value)}
                    placeholder="100 g"
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                    required
                  />
                </div>
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Primary Variant:</label>
                  <input
                    type="text"
                    value={itemVariant}
                    onChange={(e) => setItemVariant(e.target.value)}
                    placeholder="9W / 100 g"
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                  />
                </div>
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Suggested MRP (₹ - optional):</label>
                  <input
                    type="number"
                    value={itemMrp}
                    onChange={(e) => setItemMrp(parseFloat(e.target.value) || 0)}
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none font-bold"
                  />
                </div>
              </div>

              <div>
                <label className="font-bold text-slate-700 block mb-1">Permitted Variants (comma separated):</label>
                <input
                  type="text"
                  value={itemPermittedVariants}
                  onChange={(e) => setItemPermittedVariants(e.target.value)}
                  placeholder="50 g, 100 g, 200 g"
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                />
              </div>

              <div>
                <label className="font-bold text-slate-700 block mb-1">Hinglish / Search Aliases:</label>
                <input
                  type="text"
                  value={itemAliases}
                  onChange={(e) => setItemAliases(e.target.value)}
                  placeholder="pyaz, kanda, toothpaste, manjan"
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                />
              </div>

              <div className="flex items-center justify-end space-x-2 pt-3 border-t border-slate-100">
                <button
                  type="button"
                  onClick={() => setShowCatalogModal(false)}
                  className="px-4 py-2 text-xs text-slate-600 font-semibold"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-5 py-2 bg-emerald-600 hover:bg-emerald-700 text-white font-bold text-xs rounded-xl shadow-xs"
                >
                  {editingItemId ? 'Update Master Product' : 'Save to Master Catalog'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Add / Edit Category Modal */}
      {showCategoryModal && (
        <div className="fixed inset-0 bg-slate-950/75 z-50 flex items-center justify-center p-4 backdrop-blur-xs">
          <div className="bg-white rounded-3xl max-w-md w-full p-6 space-y-4 shadow-2xl border border-slate-200">
            <div className="flex items-center justify-between pb-2 border-b border-slate-100">
              <h3 className="text-sm font-black text-slate-900 uppercase">
                {editingCategoryId ? 'Edit Category' : 'Add Shopping Category'}
              </h3>
              <button onClick={() => setShowCategoryModal(false)} className="text-slate-400">
                <X className="w-5 h-5" />
              </button>
            </div>
            <form onSubmit={handleSaveCategorySubmit} className="space-y-3 text-xs">
              {!editingCategoryId && (
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Category Slug / ID *:</label>
                  <input
                    type="text"
                    value={catId}
                    onChange={(e) => setCatId(e.target.value)}
                    placeholder="e.g. SeasonalSpecials"
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                    required
                  />
                </div>
              )}
              <div className="grid grid-cols-2 gap-2">
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Display Name (EN) *:</label>
                  <input
                    type="text"
                    value={catNameEn}
                    onChange={(e) => setCatNameEn(e.target.value)}
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                    required
                  />
                </div>
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Display Name (HI) *:</label>
                  <input
                    type="text"
                    value={catNameHi}
                    onChange={(e) => setCatNameHi(e.target.value)}
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                    required
                  />
                </div>
              </div>
              <div className="grid grid-cols-2 gap-2">
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Icon Key:</label>
                  <select
                    value={catIconKey}
                    onChange={(e) => setCatIconKey(e.target.value)}
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                  >
                    {DEFAULT_ICON_KEYS.map((k) => (
                      <option key={k} value={k}>
                        {k}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Sort Priority:</label>
                  <input
                    type="number"
                    value={catSortOrder}
                    onChange={(e) => setCatSortOrder(parseInt(e.target.value, 10) || 100)}
                    className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                  />
                </div>
              </div>
              <div>
                <label className="font-bold text-slate-700 block mb-1">Subcategories (comma separated):</label>
                <input
                  type="text"
                  value={catSubcategories}
                  onChange={(e) => setCatSubcategories(e.target.value)}
                  placeholder="Subcategory A, Subcategory B"
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                />
              </div>
              <div>
                <label className="font-bold text-slate-700 block mb-1">Category Thumbnail URL (optional):</label>
                <input
                  type="text"
                  value={catImageUrl}
                  onChange={(e) => setCatImageUrl(e.target.value)}
                  className="w-full p-2 bg-slate-50 border border-slate-200 rounded-xl outline-none"
                />
              </div>
              <div className="flex justify-end space-x-2 pt-3 border-t border-slate-100">
                <button type="button" onClick={() => setShowCategoryModal(false)} className="px-4 py-2 font-semibold text-slate-600">
                  Cancel
                </button>
                <button type="submit" className="px-5 py-2 bg-emerald-600 hover:bg-emerald-700 text-white font-bold rounded-xl">
                  Save Category
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {studioTarget && (
        <PhotoStudioModal
          target={studioTarget}
          onClose={() => setStudioTarget(null)}
          onSaved={(res) => {
            if (res.kind === 'catalog') {
              setStudioOverrides((prev) => ({
                ...prev,
                [res.id]: {
                  image_url: res.image_url,
                  image_verified: res.image_verified,
                  image_source: res.image_source,
                },
              }));
              if (onRefreshCatalog) void onRefreshCatalog();
            } else {
              setPendingCatalogItems((prev) =>
                prev.map((row) => (row.id === res.id ? { ...row, image_url: res.image_url } : row))
              );
              setPendingCatDrafts((prev) => ({
                ...prev,
                [res.id]: { ...(prev[res.id] || {}), image_url: res.image_url },
              }));
            }
          }}
        />
      )}
    </div>
  );
};
