import React, { Suspense, useEffect } from 'react';
import { Loader2 } from 'lucide-react';

const LazyVendorApp = React.lazy(() => import('../portals/vendor/VendorApp'));

const VendorLoadingFallback: React.FC = () => (
  <div className="min-h-screen bg-[#F8F9FA] flex flex-col items-center justify-center gap-3 p-6 text-center">
    <div className="w-14 h-14 rounded-full bg-[#B45309] text-white flex items-center justify-center shadow-lg">
      <Loader2 className="w-7 h-7 animate-spin" />
    </div>
    <p className="text-sm font-extrabold text-[#111827]">Gaon Dukaan</p>
    <p className="text-xs text-[#4B5563]">गाँव दुकान पोर्टल लोड हो रहा है...</p>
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
