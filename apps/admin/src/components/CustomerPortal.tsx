import React, { Suspense, useEffect } from 'react';
import { Loader2 } from 'lucide-react';
import type { CustomerAppProps } from '../portals/customer/CustomerApp';

const LazyCustomerApp = React.lazy(() => import('../portals/customer/CustomerApp'));

const CustomerLoadingFallback: React.FC = () => (
  <div className="min-h-screen bg-slate-50 flex flex-col items-center justify-center gap-3 p-6 text-center">
    <div className="w-14 h-14 rounded-2xl bg-emerald-600 text-white flex items-center justify-center shadow-lg">
      <Loader2 className="w-7 h-7 animate-spin" />
    </div>
    <p className="text-sm font-extrabold text-slate-900">Apna GaonBazaar</p>
    <p className="text-xs text-slate-500">गाँव बाज़ार लोड हो रहा है...</p>
  </div>
);

export function CustomerPortal({ initialStage = 'auto' }: CustomerAppProps) {
  useEffect(() => {
    document.title = 'Apna GaonBazaar | गाँव बाज़ार - ग्रामीण त्वरित डिलीवरी';
  }, []);

  return (
    <Suspense fallback={<CustomerLoadingFallback />}>
      <LazyCustomerApp initialStage={initialStage} />
    </Suspense>
  );
}

export default CustomerPortal;
