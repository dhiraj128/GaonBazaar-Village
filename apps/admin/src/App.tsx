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
    </PullToRefresh>
  );
}

export default App;
