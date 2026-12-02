if ('serviceWorker' in navigator) {
      window.addEventListener('load', () => {
        const swPath = window.location.pathname.startsWith('/customer')
          ? '/customer/service-worker.js'
          : '/service-worker.js';
        navigator.serviceWorker.register(swPath)
          .then(reg => console.log('GaonBazaar SW active:', reg.scope))
          .catch(err => console.warn('SW registration notice:', err));
      });
    }
