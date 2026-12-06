import React, { useEffect, useState } from 'react';
import {
  Crosshair,
  Loader2,
  MapPin,
  Plus,
  Search,
  Trash2,
  X,
} from 'lucide-react';
import {
  apiFetch,
  reverseGeocodeCoords,
  searchGeoPlaces,
  type AddressItem,
  type GeoSearchPlace,
  type PortalLang,
} from '../shared/apiClient';
import LeafletMap from '../shared/LeafletMap';

export interface ActiveLocation {
  lat: number;
  lng: number;
  label: string;
  addressId?: string;
  village?: string;
  block?: string;
  district?: string;
  state?: string;
  pin_code?: string;
}

interface Props {
  open: boolean;
  lang: PortalLang;
  isLoggedIn: boolean;
  userName?: string | null;
  userPhone?: string | null;
  activeLocation: ActiveLocation;
  addresses: AddressItem[];
  onClose: () => void;
  onSelectLocation: (loc: ActiveLocation) => void;
  onAddressesUpdated: (next: AddressItem[]) => void;
  onRequireLogin: () => void;
}

export const CustomerLocationModal: React.FC<Props> = ({
  open,
  lang,
  isLoggedIn,
  userName,
  userPhone,
  activeLocation,
  addresses,
  onClose,
  onSelectLocation,
  onAddressesUpdated,
  onRequireLogin,
}) => {
  const isHi = lang === 'hi';
  const [view, setView] = useState<'list' | 'add'>('list');
  const [searchQ, setSearchQ] = useState('');
  const [results, setResults] = useState<GeoSearchPlace[]>([]);
  const [searching, setSearching] = useState(false);
  const [detecting, setDetecting] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const [pinCoords, setPinCoords] = useState<[number, number]>([activeLocation.lat, activeLocation.lng]);
  const [form, setForm] = useState({
    title: 'Home',
    recipient_name: userName || '',
    phone: (userPhone || '').replace(/\D/g, '').slice(-10),
    village: activeLocation.village || '',
    tola: '',
    panchayat: '',
    landmark: '',
    block: activeLocation.block || '',
    district: activeLocation.district || '',
    state: activeLocation.state || 'Bihar',
    pin_code: activeLocation.pin_code || '',
    is_default: true,
  });

  useEffect(() => {
    if (open) {
      setPinCoords([activeLocation.lat, activeLocation.lng]);
      setError(null);
      setView('list');
      if (activeLocation.lat && activeLocation.lng && !form.village) {
        void fillFromCoords(activeLocation.lat, activeLocation.lng);
      }
    }
  }, [open, activeLocation.lat, activeLocation.lng]);

  if (!open) return null;

  const fillFromCoords = async (lat: number, lng: number) => {
    setPinCoords([lat, lng]);
    try {
      const geo = await reverseGeocodeCoords('customer', lat, lng);
      setForm((prev) => ({
        ...prev,
        village: geo.village || prev.village || 'Chaturshi',
        tola: geo.tola || prev.tola,
        panchayat: geo.panchayat || prev.panchayat,
        landmark: geo.landmark || prev.landmark,
        block: geo.block || prev.block,
        district: geo.district || prev.district,
        state: geo.state || prev.state || 'Bihar',
        pin_code: geo.pin_code || prev.pin_code,
      }));
      return geo;
    } catch {
      return null;
    }
  };

  const handleUseGps = () => {
    setError(null);
    if (!navigator.geolocation) {
      setError(isHi ? 'इस ब्राउज़र में GPS उपलब्ध नहीं है।' : 'Geolocation is not supported in this browser.');
      return;
    }
    setDetecting(true);
    navigator.geolocation.getCurrentPosition(
      async (pos) => {
        const lat = Number(pos.coords.latitude.toFixed(6));
        const lng = Number(pos.coords.longitude.toFixed(6));
        const geo = await fillFromCoords(lat, lng);
        setDetecting(false);
        if (view === 'list') {
          const label = [geo?.village, geo?.block, geo?.district].filter(Boolean).join(', ') || `${lat.toFixed(4)}, ${lng.toFixed(4)}`;
          onSelectLocation({
            lat,
            lng,
            label,
            village: geo?.village,
            block: geo?.block,
            district: geo?.district,
            state: geo?.state,
            pin_code: geo?.pin_code,
          });
          onClose();
        }
      },
      () => {
        setDetecting(false);
        setError(isHi ? 'GPS स्थान प्राप्त नहीं हो सका। कृपया गाँव या पिनकोड खोजें।' : 'Unable to detect GPS. Search your village or PIN code below.');
      },
      { enableHighAccuracy: true, timeout: 10000 }
    );
  };

  const handleSearch = async (e: React.FormEvent) => {
    e.preventDefault();
    const q = searchQ.trim();
    if (q.length < 2) return;
    setSearching(true);
    setError(null);
    try {
      const places = await searchGeoPlaces('customer', q, pinCoords[0], pinCoords[1]);
      setResults(places);
      if (places.length === 0) {
        setError(isHi ? 'कोई स्थान नहीं मिला। नक्शे पर पिन चुनें।' : 'No matching location found. Tap the map to pin your spot.');
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Search failed');
    } finally {
      setSearching(false);
    }
  };

  const choosePlace = async (p: GeoSearchPlace) => {
    const lat = Number((p.latitude ?? p.lat ?? pinCoords[0]).toFixed(6));
    const lng = Number((p.longitude ?? p.lng ?? pinCoords[1]).toFixed(6));
    const village = p.village || p.town || p.city || p.name || '';
    const block = p.block || '';
    const district = p.district || '';
    const state = p.state || '';
    const pin = p.pin_code || p.postcode || '';
    if (view === 'add') {
      setPinCoords([lat, lng]);
      setForm((prev) => ({
        ...prev,
        village: village || prev.village,
        block: block || prev.block,
        district: district || prev.district,
        state: state || prev.state,
        pin_code: pin || prev.pin_code,
      }));
      setResults([]);
    } else {
      onSelectLocation({
        lat,
        lng,
        label: p.display_name || [village, block, district].filter(Boolean).join(', ') || `${lat}, ${lng}`,
        village,
        block,
        district,
        state,
        pin_code: pin,
      });
      onClose();
    }
  };

  const handleSaveAddress = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    if (!isLoggedIn) {
      onRequireLogin();
      return;
    }
    const cleanPhone = form.phone.replace(/\D/g, '');
    if (!/^[6-9]\d{9}$/.test(cleanPhone)) {
      setError(isHi ? 'मान्य 10-अंकीय प्राप्तकर्ता फोन नंबर दर्ज करें।' : 'Enter a valid 10-digit recipient phone number.');
      return;
    }
    if (!form.recipient_name.trim() || !form.village.trim()) {
      setError(isHi ? 'नाम और गाँव का नाम अनिवार्य है।' : 'Recipient name and village are required.');
      return;
    }

    setSaving(true);
    try {
      const created = await apiFetch<AddressItem>('customer', '/addresses', {
        method: 'POST',
        body: JSON.stringify({
          title: form.title || 'Home',
          recipient_name: form.recipient_name.trim(),
          phone: cleanPhone,
          latitude: pinCoords[0],
          longitude: pinCoords[1],
          village: form.village.trim(),
          tola: form.tola.trim() || undefined,
          panchayat: form.panchayat.trim() || undefined,
          landmark: form.landmark.trim() || undefined,
          block: form.block.trim() || 'Minapur',
          district: form.district.trim() || 'Muzaffarpur',
          state: form.state.trim() || 'Bihar',
          pin_code: form.pin_code.trim() || undefined,
          is_default: form.is_default,
        }),
      });
      const updated = await apiFetch<AddressItem[]>('customer', '/addresses');
      onAddressesUpdated(updated);
      onSelectLocation({
        lat: created.latitude,
        lng: created.longitude,
        addressId: created.id,
        label: `${created.title}: ${created.village}${created.block ? `, ${created.block}` : ''}`,
        village: created.village,
        block: created.block,
        district: created.district,
        state: created.state,
        pin_code: created.pin_code || undefined,
      });
      onClose();
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Could not save address');
    } finally {
      setSaving(false);
    }
  };

  const handleDeleteAddress = async (id: string) => {
    try {
      await apiFetch('customer', `/addresses/${id}`, { method: 'DELETE' });
      const updated = addresses.filter((a) => a.id !== id);
      onAddressesUpdated(updated);
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Failed to delete address');
    }
  };

  return (
    <div className="fixed inset-0 z-50 bg-slate-900/60 backdrop-blur-xs flex items-center justify-center p-3 sm:p-4 overflow-y-auto">
      <div className="bg-white rounded-3xl max-w-2xl w-full p-5 sm:p-6 shadow-2xl border border-slate-200 max-h-[92vh] overflow-y-auto space-y-4">
        <div className="flex items-center justify-between border-b border-slate-100 pb-3">
          <div className="flex items-center gap-2">
            <MapPin className="w-5 h-5 text-emerald-600" />
            <h2 className="text-base sm:text-lg font-extrabold text-slate-900">
              {view === 'list'
                ? isHi
                  ? 'अपना डिलीवरी स्थान चुनें (8 किमी दायरा)'
                  : 'Select Delivery Location (Within 8 km)'
                : isHi
                ? 'नया डिलीवरी पता जोड़ें'
                : 'Add New Delivery Address'}
            </h2>
          </div>
          <button type="button" onClick={onClose} className="p-1.5 rounded-lg text-slate-400 hover:bg-slate-100">
            <X className="w-5 h-5" />
          </button>
        </div>

        {error && <p className="text-xs font-semibold text-red-600 bg-red-50 border border-red-200 rounded-xl p-2.5">{error}</p>}

        <div className="flex flex-wrap gap-2">
          <button
            type="button"
            disabled={detecting}
            onClick={handleUseGps}
            className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-extrabold transition disabled:opacity-50"
          >
            {detecting ? <Loader2 className="w-4 h-4 animate-spin" /> : <Crosshair className="w-4 h-4" />}
            {isHi ? 'वर्तमान GPS लोकेशन उपयोग करें' : 'Use Current GPS Location'}
          </button>
          <button
            type="button"
            onClick={() => {
              if (!isLoggedIn) {
                onRequireLogin();
                return;
              }
              setView(view === 'list' ? 'add' : 'list');
            }}
            className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl border border-slate-200 bg-slate-50 hover:bg-slate-100 text-slate-800 text-xs font-extrabold"
          >
            {view === 'list' ? (
              <>
                <Plus className="w-4 h-4 text-emerald-600" />
                {isHi ? 'नया पता सेव करें' : 'Add Saved Address'}
              </>
            ) : (
              isHi ? 'सहेजे गए पते देखें' : 'Back to Saved Addresses'
            )}
          </button>
        </div>

        <form onSubmit={handleSearch} className="flex gap-2">
          <div className="relative flex-1">
            <Search className="w-4 h-4 text-slate-400 absolute left-3 top-2.5" />
            <input
              type="text"
              value={searchQ}
              onChange={(e) => setSearchQ(e.target.value)}
              placeholder={isHi ? 'गाँव, टोला, बाजार या 6 अंकों का पिनकोड खोजें...' : 'Search village, bazaar, landmark or PIN code...'}
              className="w-full pl-9 pr-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold outline-none focus:ring-2 focus:ring-emerald-500"
            />
          </div>
          <button
            type="submit"
            disabled={searching}
            className="px-4 py-2 rounded-xl bg-slate-900 hover:bg-slate-800 text-white text-xs font-bold flex items-center gap-1.5"
          >
            {searching && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
            {isHi ? 'खोजें' : 'Search'}
          </button>
        </form>

        {results.length > 0 && (
          <div className="max-h-40 overflow-y-auto divide-y divide-slate-100 border border-slate-200 rounded-xl bg-slate-50">
            {results.map((p, idx) => (
              <button
                key={`${p.latitude}_${p.longitude}_${idx}`}
                type="button"
                onClick={() => choosePlace(p)}
                className="w-full text-left px-3 py-2 text-xs hover:bg-emerald-50 flex items-center justify-between gap-2"
              >
                <span className="font-semibold text-slate-800 line-clamp-1">
                  {p.display_name || [p.village || p.name, p.block, p.district].filter(Boolean).join(', ')}
                </span>
                <span className="text-[11px] font-bold text-emerald-700 shrink-0">
                  {isHi ? 'चुनें' : 'Select'}
                </span>
              </button>
            ))}
          </div>
        )}

        {view === 'list' ? (
          <div className="space-y-3">
            {addresses.length > 0 && (
              <div className="space-y-2">
                <h3 className="text-xs font-extrabold uppercase tracking-wider text-slate-500">
                  {isHi ? 'सहेजे गए पते' : 'Saved Addresses'}
                </h3>
                {addresses.map((addr) => {
                  const selected = activeLocation.addressId === addr.id;
                  return (
                    <div
                      key={addr.id}
                      className={`p-3 rounded-2xl border flex items-start justify-between gap-3 ${
                        selected ? 'border-emerald-500 bg-emerald-50/70' : 'border-slate-200 hover:bg-slate-50'
                      }`}
                    >
                      <button
                        type="button"
                        onClick={() => {
                          onSelectLocation({
                            lat: addr.latitude,
                            lng: addr.longitude,
                            addressId: addr.id,
                            label: `${addr.title}: ${addr.village}${addr.block ? `, ${addr.block}` : ''}`,
                            village: addr.village,
                            block: addr.block,
                            district: addr.district,
                            state: addr.state,
                            pin_code: addr.pin_code || undefined,
                          });
                          onClose();
                        }}
                        className="text-left flex-1"
                      >
                        <div className="flex items-center gap-2">
                          <span className="text-xs font-extrabold text-slate-900">{addr.title}</span>
                          {addr.is_default && (
                            <span className="text-[10px] font-bold px-2 py-0.5 rounded-full bg-emerald-100 text-emerald-800">
                              Default
                            </span>
                          )}
                        </div>
                        <p className="text-xs text-slate-700 font-medium mt-0.5">
                          {addr.recipient_name} • {addr.phone}
                        </p>
                        <p className="text-[11px] text-slate-500 mt-0.5">
                          {[addr.village, addr.tola, addr.landmark, addr.block, addr.district, addr.pin_code]
                            .filter(Boolean)
                            .join(', ')}
                        </p>
                      </button>
                      <button
                        type="button"
                        onClick={() => handleDeleteAddress(addr.id)}
                        className="p-1.5 rounded-lg text-slate-400 hover:text-red-600 hover:bg-red-50"
                        title="Delete address"
                      >
                        <Trash2 className="w-4 h-4" />
                      </button>
                    </div>
                  );
                })}
              </div>
            )}

            <div className="space-y-2.5">
              <p className="text-xs font-bold text-[#4B5563]">
                {isHi ? 'या नक्शे पर कहीं भी टैप करके स्थान चुनें:' : 'Or tap the map directly to pick a pin within your village:'}
              </p>
              <LeafletMap
                center={pinCoords}
                zoom={13}
                interactive
                radiusKm={8}
                onSelectPosition={async (lat, lng) => {
                  await fillFromCoords(lat, lng);
                }}
                className="h-56 w-full rounded-xl overflow-hidden border border-[#E5E7EB]"
              />
              <div className="p-3 rounded-xl bg-[#0C8346]/5 border border-[#0C8346]/25 flex flex-wrap items-center justify-between gap-2">
                <div className="text-xs">
                  <div className="font-bold text-[#111827]">
                    {[form.village, form.block, form.district, form.pin_code].filter(Boolean).join(', ') ||
                      `${pinCoords[0].toFixed(4)}, ${pinCoords[1].toFixed(4)}`}
                  </div>
                  <div className="text-[11px] text-[#4B5563]">
                    {isHi ? '8 किमी डिलीवरी दायरा जांच' : '8.0 km radius store serviceability'}
                  </div>
                </div>
                <button
                  type="button"
                  onClick={() => {
                    onSelectLocation({
                      lat: pinCoords[0],
                      lng: pinCoords[1],
                      label:
                        [form.village, form.block, form.district].filter(Boolean).join(', ') ||
                        `${pinCoords[0].toFixed(4)}, ${pinCoords[1].toFixed(4)}`,
                      village: form.village || 'Selected Area',
                      block: form.block,
                      district: form.district,
                      state: form.state,
                      pin_code: form.pin_code,
                    });
                    onClose();
                  }}
                  className="px-4 py-2 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold"
                >
                  {isHi ? 'इस स्थान की पुष्टि करें' : 'Confirm Delivery Location'}
                </button>
              </div>
            </div>
          </div>
        ) : (
          <form onSubmit={handleSaveAddress} className="space-y-3">
            <LeafletMap
              center={pinCoords}
              zoom={14}
              interactive
              onSelectPosition={(lat, lng) => void fillFromCoords(lat, lng)}
              className="h-44 w-full rounded-2xl overflow-hidden border border-slate-200"
            />
            <div className="grid grid-cols-1 sm:grid-cols-3 gap-2.5">
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'लेबल' : 'Label'}</label>
                <select
                  value={form.title}
                  onChange={(e) => setForm({ ...form, title: e.target.value })}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-bold"
                >
                  <option value="Home">Home / घर</option>
                  <option value="Shop">Shop / दुकान</option>
                  <option value="Other">Other / अन्य</option>
                </select>
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'प्राप्तकर्ता का नाम *' : 'Recipient Name *'}</label>
                <input
                  type="text"
                  required
                  value={form.recipient_name}
                  onChange={(e) => setForm({ ...form, recipient_name: e.target.value })}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'मोबाइल नंबर *' : 'Mobile *'}</label>
                <input
                  type="tel"
                  maxLength={10}
                  required
                  value={form.phone}
                  onChange={(e) => setForm({ ...form, phone: e.target.value.replace(/\D/g, '').slice(0, 10) })}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
              </div>
            </div>

            <div className="grid grid-cols-2 sm:grid-cols-3 gap-2.5">
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'गाँव / शहर *' : 'Village / Town *'}</label>
                <input
                  type="text"
                  required
                  value={form.village}
                  onChange={(e) => setForm({ ...form, village: e.target.value })}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'टोला / वार्ड' : 'Tola / Ward'}</label>
                <input
                  type="text"
                  value={form.tola}
                  onChange={(e) => setForm({ ...form, tola: e.target.value })}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'पहचान चिह्न' : 'Landmark'}</label>
                <input
                  type="text"
                  value={form.landmark}
                  onChange={(e) => setForm({ ...form, landmark: e.target.value })}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'प्रखंड / ब्लॉक' : 'Block'}</label>
                <input
                  type="text"
                  value={form.block}
                  onChange={(e) => setForm({ ...form, block: e.target.value })}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'जिला' : 'District'}</label>
                <input
                  type="text"
                  value={form.district}
                  onChange={(e) => setForm({ ...form, district: e.target.value })}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'पिनकोड' : 'PIN Code'}</label>
                <input
                  type="text"
                  maxLength={6}
                  value={form.pin_code}
                  onChange={(e) => setForm({ ...form, pin_code: e.target.value.replace(/\D/g, '').slice(0, 6) })}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
              </div>
            </div>

            <button
              type="submit"
              disabled={saving}
              className="w-full py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-extrabold flex items-center justify-center gap-2 disabled:opacity-50"
            >
              {saving && <Loader2 className="w-4 h-4 animate-spin" />}
              {isHi ? 'पता सहेजें और चुनें' : 'Save & Use Address'}
            </button>
          </form>
        )}
      </div>
    </div>
  );
};

export default CustomerLocationModal;
