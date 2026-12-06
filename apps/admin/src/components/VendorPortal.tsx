import React, { Suspense, useEffect } from 'react';
import { Loader2 } from 'lucide-react';

const LazyVendorApp = React.lazy(() => import('../portals/vendor/VendorApp'));

const VendorLoadingFallback: React.FC = () => (
  <div className="min-h-screen bg-slate-50 flex flex-col items-center justify-center gap-3 p-6 text-center">
    <div className="w-14 h-14 rounded-2xl bg-orange-600 text-white flex items-center justify-center shadow-lg">
      <Loader2 className="w-7 h-7 animate-spin" />
    </div>
    <p className="text-sm font-extrabold text-slate-900">Gaon Dukaan</p>
    <p className="text-xs text-slate-500">गाँव दुकान पोर्टल लोड हो रहा है...</p>
  </div>
);

export function VendorPortal() {
  useEffect(() => {
    document.title = 'Gaon Dukaan | गाँव दुकान - विक्रेता पोर्टल';
  }, []);

  return (
    <Suspense fallback={<VendorLoadingFallback />}>
      <LazyVendorApp />
    </Suspense>
  );
}

export default VendorPortal;
