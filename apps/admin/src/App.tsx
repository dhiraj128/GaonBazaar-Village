import React, { Suspense, useState, useEffect } from 'react';
import { Loader2 } from 'lucide-react';
import { resolveAppTarget, isCustomerAuthenticated, type AppTarget } from './utils/subdomain';
import { CustomerPortal } from './components/CustomerPortal';
import { VendorPortal } from './components/VendorPortal';
import { RunnerPortal } from './components/RunnerPortal';
import { PullToRefresh } from './components/PullToRefresh';
import { ErrorBoundary } from './components/ErrorBoundary';

const LazyAdminApp = React.lazy(() =>
  import('./AdminApp').then((mod) => ({ default: mod.AdminApp }))
);

/**
 * Root Subdomain Router for Apna GaonBazaar Multi-App Platform
 *
 * Routing Matrix:
 * - admin.apnagaonbazaar.in  -> Super Admin Command Center (<AdminApp />)
 * - dukaan.apnagaonbazaar.in -> Gaon Dukaan Vendor Portal (<VendorPortal />)
 * - mitra.apnagaonbazaar.in  -> Gaon Mitra Runner Delivery Portal (<RunnerPortal />)
 * - www.apnagaonbazaar.in / apnagaonbazaar.in -> Apna GaonBazaar Customer App (<CustomerPortal />)
 */
export function App() {
  const resolveTargetSafely = (): AppTarget => {
    const rawTarget = resolveAppTarget(
      typeof window !== 'undefined' ? window.location.hostname : '',
      typeof window !== 'undefined' ? window.location.search : '',
      typeof window !== 'undefined' ? window.location.pathname : ''
    );
    if (isCustomerAuthenticated()) {
      if (rawTarget === 'language' || rawTarget === 'login') {
        return 'customer';
      }
    }
    return rawTarget;
  };

  const [target, setTarget] = useState<AppTarget>(resolveTargetSafely);

  useEffect(() => {
    const handleLocationChange = () => {
      setTarget(resolveTargetSafely());
    };
    window.addEventListener('popstate', handleLocationChange);
    return () => window.removeEventListener('popstate', handleLocationChange);
  }, []);

  const isLocalDev =
    typeof window !== 'undefined' &&
    !window.location.search.includes('nodev=1') &&
    (window.location.hostname === 'localhost' ||
      window.location.hostname === '127.0.0.1' ||
      window.location.hostname.endsWith('.local'));

  const switchApp = (app: AppTarget) => {
    const url = new URL(window.location.href);
    url.searchParams.set('app', app);
    window.history.pushState({}, '', url.toString());
    setTarget(app);
  };

  const isCustomerRoute =
    target === 'splash' || target === 'language' || target === 'login' || target === 'customer';

  const customerInitialStage =
    target === 'language'
      ? 'language'
      : target === 'login'
      ? 'login'
      : target === 'customer' && isCustomerAuthenticated()
      ? 'home'
      : 'auto';

  return (
    <PullToRefresh>
      <ErrorBoundary sectionTitle="Apna GaonBazaar Web Platform">
        {target === 'admin' && (
          <Suspense
            fallback={
              <div className="min-h-screen flex items-center justify-center bg-slate-950 text-white">
                <Loader2 className="w-7 h-7 animate-spin text-emerald-400" />
              </div>
            }
          >
            <LazyAdminApp />
          </Suspense>
        )}
        {target === 'dukaan' && <VendorPortal />}
        {target === 'mitra' && <RunnerPortal />}
        {isCustomerRoute && (
          <CustomerPortal key={target} initialStage={customerInitialStage} />
        )}
      </ErrorBoundary>

      {/* Local Development Quick Switcher — only visible on localhost/127.0.0.1 */}
      {isLocalDev && (
        <aside
          aria-label="Local Development Subdomain Switcher"
          className="fixed bottom-16 md:bottom-3 right-3 z-[9999] bg-slate-900/95 border border-slate-700/80 rounded-xl px-3 py-2 text-xs shadow-2xl backdrop-blur-md text-slate-300 flex flex-wrap items-center gap-1.5 max-w-[95vw]"
        >
          <span className="font-mono text-emerald-400 font-semibold uppercase tracking-wider text-[10px]">
            Dev:
          </span>
          {(
            [
              ['splash', 'Auto (/)', 'bg-[#0F9D58]'],
              ['language', 'Language', 'bg-purple-600'],
              ['login', 'Login', 'bg-blue-600'],
              ['customer', 'Customer', 'bg-emerald-600'],
              ['dukaan', 'Vendor', 'bg-amber-600'],
              ['mitra', 'Runner', 'bg-cyan-600'],
              ['admin', 'Admin', 'bg-red-600'],
            ] as const
          ).map(([id, label, activeCls]) => (
            <button
              key={id}
              type="button"
              onClick={() => switchApp(id)}
              className={`px-2 py-1 rounded transition-colors font-medium ${
                target === id ? `${activeCls} text-white font-semibold` : 'bg-slate-800 text-slate-300 hover:bg-slate-700'
              }`}
            >
              {label}
            </button>
          ))}
        </aside>
      )}
    </PullToRefresh>
  );
}

export default App;
