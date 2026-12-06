import React, { Suspense, useEffect } from 'react';
import { Loader2 } from 'lucide-react';

const LazyRunnerApp = React.lazy(() => import('../portals/runner/RunnerApp'));

const RunnerLoadingFallback: React.FC = () => (
  <div className="min-h-screen bg-slate-50 flex flex-col items-center justify-center gap-3 p-6 text-center">
    <div className="w-14 h-14 rounded-2xl bg-blue-600 text-white flex items-center justify-center shadow-lg">
      <Loader2 className="w-7 h-7 animate-spin" />
    </div>
    <p className="text-sm font-extrabold text-slate-900">Gaon Mitra</p>
    <p className="text-xs text-slate-500">गाँव मित्र डिलीवरी पार्टनर पोर्टल लोड हो रहा है...</p>
  </div>
);

export function RunnerPortal() {
  useEffect(() => {
    document.title = 'Gaon Mitra | गाँव मित्र - डिलीवरी पार्टनर पोर्टल';
  }, []);

  return (
    <Suspense fallback={<RunnerLoadingFallback />}>
      <LazyRunnerApp />
    </Suspense>
  );
}

export default RunnerPortal;
