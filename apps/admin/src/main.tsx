import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import 'leaflet/dist/leaflet.css';
import './index.css';
import App from './App.tsx';
import { ErrorBoundary } from './components/ErrorBoundary.tsx';

// Purge legacy Service Workers & stale HTML caches from v1.x deployments so returning
// visitors never get trapped on blank white screens from mismatched Vite bundle hashes.
if (typeof window !== 'undefined' && 'serviceWorker' in navigator) {
  navigator.serviceWorker
    .getRegistrations()
    .then((regs) => {
      for (const reg of regs) {
        void reg.unregister();
      }
    })
    .catch(() => null);

  if ('caches' in window) {
    caches
      .keys()
      .then((keys) => {
        for (const key of keys) {
          if (key.startsWith('gaonbazaar-')) {
            void caches.delete(key);
          }
        }
      })
      .catch(() => null);
  }
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <ErrorBoundary sectionTitle="Apna GaonBazaar Application">
      <App />
    </ErrorBoundary>
  </StrictMode>
);
