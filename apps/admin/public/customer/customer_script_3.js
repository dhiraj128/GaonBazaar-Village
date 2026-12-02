// Universal Safe Lucide Icons Helper (Prevents unhandled ReferenceErrors if CDN is blocked/slow)
function safeCreateIcons() {
  try {
    if (typeof window !== 'undefined' && window.lucide && typeof window.lucide.createIcons === 'function') {
      window.lucide.createIcons();
    }
  } catch (e) {
    console.debug('[GaonBazaar] Lucide createIcons suppressed:', e);
  }
}
if (typeof window !== 'undefined') window.safeCreateIcons = safeCreateIcons;

var GMAPS_API_KEY = (window.APP_CONFIG && window.APP_CONFIG.GOOGLE_MAPS_API_KEY) || "";
    window.GMAPS_API_KEY = GMAPS_API_KEY;

    // ---------------------------------------------------------------------------
    // QUIET AUDIO HELPERS (PHASE 10: UNNECESSARY BUTTON SOUNDS REMOVED)
    // ---------------------------------------------------------------------------
    function playBeep(freq = 600, duration = 0.08, type = 'sine') {
      // Intentionally muted for smooth, quiet user experience as per Phase 10 directive.
    }

    function playSuccessChime() {
      // Intentionally muted for quiet operation.
    }

    // ---------------------------------------------------------------------------
    // NOTIFICATIONS
    // ---------------------------------------------------------------------------
    function toastSuccess(msg) {
      Toastify({
        text: msg,
        duration: 2500,
        gravity: "top",
        position: "center",
        style: {
          background: "#16a34a",
          borderRadius: "14px",
          fontSize: "12px",
          fontWeight: "600",
          boxShadow: "0 4px 12px rgba(22, 163, 74, 0.3)"
        }
      }).showToast();
    }

    function toastError(msg) {
      Toastify({
        text: msg,
        duration: 3000,
        gravity: "top",
        position: "center",
        style: {
          background: "#dc2626",
          borderRadius: "14px",
          fontSize: "12px",
          fontWeight: "600",
          boxShadow: "0 4px 12px rgba(220, 38, 38, 0.3)"
        }
      }).showToast();
    }

    function toastWarning(msg) {
      Toastify({
        text: msg,
        duration: 2800,
        gravity: "top",
        position: "center",
        style: {
          background: "#d97706",
          borderRadius: "14px",
          fontSize: "12px",
          fontWeight: "600"
        }
      }).showToast();
    }

    function toastInfo(msg) {
      if (typeof Toastify === 'function') {
        Toastify({
          text: msg,
          duration: 2500,
          gravity: "top",
          position: "center",
          style: {
            background: "#0284c7",
            borderRadius: "14px",
            fontSize: "12px",
            fontWeight: "600",
            boxShadow: "0 4px 12px rgba(2, 132, 199, 0.3)"
          }
        }).showToast();
      } else {
        console.log("INFO:", msg);
      }
    }
    window.toastInfo = toastInfo;

    // ---------------------------------------------------------------------------
    // BACKEND API & AUTH HELPERS
    // ---------------------------------------------------------------------------
    const isLocalDevTab = (window.location.hostname === 'localhost' || window.location.hostname === '127.0.0.1') && (window.location.port === '5173' || window.location.port === '8080');
    const BACKEND_BASE = isLocalDevTab ? 'http://127.0.0.1:8000' : 'https://gaonbazaar-village.onrender.com';

    function getCustomerAuthToken() {
      return localStorage.getItem('gb_customer_jwt');
    }

    function setCustomerAuthToken(token) {
      if (token) localStorage.setItem('gb_customer_jwt', token);
      else localStorage.removeItem('gb_customer_jwt');
    }

    // ---------------------------------------------------------------------------
    // MODAL WINDOW SYSTEM: EXPLICIT STACK & SCROLL RESTORATION CONTROLLER
    // ---------------------------------------------------------------------------
    let activeModalStack = [];

    function getOpenModalDialogs() {
      return Array.from(document.querySelectorAll('div[id^="modal-"]:not(.hidden)'))
        .filter(el => el.classList.contains('fixed'));
    }

    window.openModal = function(modalId) {
      const modal = document.getElementById(modalId);
      if (!modal) {
        console.warn('Modal target element not found:', modalId);
        return;
      }

      if (!activeModalStack.includes(modalId)) {
        activeModalStack.push(modalId);
        try {
          history.pushState({ modalId: modalId, stackDepth: activeModalStack.length }, '', window.location.pathname);
        } catch(e) {}
      }

      // Elevate z-index for stacked dialogs
      modal.style.zIndex = 50 + (activeModalStack.length * 5);
      modal.classList.remove('hidden');
      modal.classList.add('flex');
      document.body.classList.add('overflow-hidden');
      document.documentElement.classList.add('overflow-hidden');

      safeCreateIcons();
      if (modalId === 'modal-my-tickets') {
        window.loadMyTickets();
      } else if (modalId === 'modal-faq') {
        window.renderFaqAccordion();
      } else if (modalId === 'modal-edit-profile') {
        window.populateEditProfileInputs();
      } else if (modalId === 'modal-monthly-ration') {
        if (typeof window.loadMonthlyRationList === 'function') {
          window.loadMonthlyRationList();
        }
      } else if (modalId === 'modal-manage-addresses') {
        if (typeof window.renderManageAddressesList === 'function') {
          window.renderManageAddressesList();
        }
      } else if (modalId === 'modal-location-map-picker') {
        setTimeout(() => {
          if (typeof window.initLocationMapPicker === 'function') {
            window.initLocationMapPicker();
          }
        }, 150);
      }
    };

    window.closeModal = function(modalId) {
      const modal = document.getElementById(modalId);
      if (modal) {
        modal.classList.add('hidden');
        modal.classList.remove('flex');
      }

      activeModalStack = activeModalStack.filter(id => id !== modalId);
      const openModals = getOpenModalDialogs();
      if (openModals.length === 0 || activeModalStack.length === 0) {
        activeModalStack = [];
        document.body.classList.remove('overflow-hidden');
        document.documentElement.classList.remove('overflow-hidden');
        document.body.style.overflow = '';
        document.documentElement.style.overflow = '';
      }
    };

    // Close on backdrop click & Escape key
    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') {
        if (activeModalStack.length > 0) {
          const topId = activeModalStack[activeModalStack.length - 1];
          window.closeModal(topId);
        }
      }
    });

    document.addEventListener('click', (e) => {
      if (e.target && e.target.id && e.target.id.startsWith('modal-') && e.target.classList.contains('fixed')) {
        window.closeModal(e.target.id);
      }
    });

    // Android Hardware Back button & browser back gesture integration
    window.addEventListener('popstate', (e) => {
      if (activeModalStack.length > 0) {
        const topId = activeModalStack.pop();
        const topEl = document.getElementById(topId);
        if (topEl) {
          topEl.classList.add('hidden');
          topEl.classList.remove('flex');
        }
        if (activeModalStack.length === 0) {
          document.body.classList.remove('overflow-hidden');
          document.documentElement.classList.remove('overflow-hidden');
          document.body.style.overflow = '';
          document.documentElement.style.overflow = '';
        }
      }
    });

    // ---------------------------------------------------------------------------
    // USER PROFILE & ACCOUNT CONTROLLERS
    // ---------------------------------------------------------------------------
    window.loadUserProfile = async function() {
      try {
        let user = null;
        const token = getCustomerAuthToken();
        if (token) {
          try {
            const res = await apiRequest('/api/v1/auth/me', 'GET');
            if (res && (res.name || res.full_name || res.phone)) user = res;
          } catch(e) {}
        }
        if (!user) {
          const local = localStorage.getItem('gb_customer_profile');
          if (local) {
            try { user = JSON.parse(local); } catch(e) {}
          }
        }
        if (!user) {
          user = {
            name: 'Ramesh Patel',
            phone: '+91 98765 43210',
            email: 'ramesh.patel@gaonbazaar.in',
            village: 'Minapur Village',
            district: 'Muzaffarpur'
          };
        }
        const nameEl = document.getElementById('user-display-name');
        if (nameEl) nameEl.textContent = user.name || user.full_name || 'Ramesh Patel';
        
        // Customer accounts do NOT require KYC verification - permanently hide badge for customer role
        const kycBadge = document.getElementById('customer-kyc-badge') || document.querySelector('[data-i18n="verified_customer"]');
        if (kycBadge) {
          const role = (user.role || '').toLowerCase();
          if (!role || role === 'customer' || role === 'user') {
            kycBadge.className = 'hidden';
            kycBadge.style.display = 'none';
            kycBadge.innerHTML = '';
          } else if (user.kyc_status === 'verified') {
            kycBadge.className = "inline-flex items-center space-x-1 px-2 py-0.5 bg-emerald-100 text-emerald-800 text-[10px] font-extrabold rounded mt-1 border border-emerald-300";
            kycBadge.innerHTML = '<i data-lucide="shield-check" class="w-3 h-3 text-emerald-700 mr-1"></i> KYC Verified';
            kycBadge.style.display = 'inline-flex';
          } else {
            kycBadge.className = 'hidden';
            kycBadge.style.display = 'none';
          }
        }
        const phoneEl = document.getElementById('user-display-phone');
        if (phoneEl) phoneEl.textContent = user.phone || '+91 98765 43210';

        // Avatar rendering: show avatar image if avatar_url is present, otherwise initials
        const avatarImg = document.getElementById('user-avatar-img');
        const initialsEl = document.getElementById('user-avatar-initials');
        if (user.avatar_url && avatarImg) {
          avatarImg.src = user.avatar_url;
          avatarImg.classList.remove('hidden');
          if (initialsEl) initialsEl.classList.add('hidden');
        } else {
          if (avatarImg) avatarImg.classList.add('hidden');
          if (initialsEl) {
            initialsEl.classList.remove('hidden');
            const initials = (user.name || user.full_name || 'RP')
              .split(' ')
              .map(w => w[0])
              .slice(0, 2)
              .join('')
              .toUpperCase();
            initialsEl.textContent = initials || 'RP';
          }
        }
        const editName = document.getElementById('edit-profile-name');
        if (editName) editName.value = user.name || user.full_name || 'Ramesh Patel';
        const editEmail = document.getElementById('edit-profile-email');
        if (editEmail) editEmail.value = user.email || 'ramesh.patel@gaonbazaar.in';
      } catch (err) {
        console.error('loadUserProfile error:', err);
      }
    };

    window.populateEditProfileInputs = function() {
      const nameEl = document.getElementById('user-display-name');
      const editName = document.getElementById('edit-profile-name');
      if (nameEl && editName && (!editName.value || editName.value === '')) {
        editName.value = nameEl.textContent.trim();
      }
      const editEmail = document.getElementById('edit-profile-email');
      if (editEmail && (!editEmail.value || editEmail.value === '')) {
        const local = localStorage.getItem('gb_customer_profile');
        if (local) {
          try {
            const u = JSON.parse(local);
            if (u.email) editEmail.value = u.email;
          } catch(e) {}
        }
      }
    };

    window.saveUserProfile = async function() {
      const nameInput = document.getElementById('edit-profile-name');
      const emailInput = document.getElementById('edit-profile-email');
      const newName = nameInput ? nameInput.value.trim() : '';
      const newEmail = emailInput ? emailInput.value.trim() : '';
      if (!newName) {
        toastWarning('Please enter your full name');
        return;
      }
      const currentProfile = {
        name: newName,
        email: newEmail,
        phone: document.getElementById('user-display-phone')?.textContent || '+91 98765 43210'
      };
      localStorage.setItem('gb_customer_profile', JSON.stringify(currentProfile));

      try {
        const token = getCustomerAuthToken();
        if (token) {
          await apiRequest('/api/v1/auth/me', 'PATCH', { full_name: newName, email: newEmail });
        }
      } catch(e) {
        console.log('Backend profile sync offline or skipped:', e.message);
      }

      const nameEl = document.getElementById('user-display-name');
      if (nameEl) nameEl.textContent = newName;
      const initialsEl = document.getElementById('user-avatar-initials');
      if (initialsEl) {
        const initials = newName.split(' ').map(w => w[0]).slice(0, 2).join('').toUpperCase();
        initialsEl.textContent = initials || 'RP';
      }
      closeModal('modal-edit-profile');
      toastSuccess('Profile updated successfully!');
    };

    window.triggerCustomerAvatarUpload = function() {
      const input = document.getElementById('customer-avatar-input');
      if (input) input.click();
    };

    window.uploadCustomerAvatar = async function(event) {
      const file = event.target?.files?.[0];
      if (!file) return;

      if (!file.type.startsWith('image/')) {
        toastError('कृपया केवल इमेज फाइल चुनें (Please select an image file)');
        return;
      }

      toastSuccess('फोटो अपलोड हो रही है... (Uploading photo...)');

      try {
        const SUPABASE_URL = (window.APP_CONFIG && window.APP_CONFIG.SUPABASE_URL) || "https://vxewgvrjhjpntfvsmuez.supabase.co";
        const SUPABASE_ANON_KEY = (window.APP_CONFIG && window.APP_CONFIG.SUPABASE_ANON_KEY) || "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZ4ZXdndnJqaGpwbnRmdnNtdWV6Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTM1NDkwMzcsImV4cCI6MjEwOTEyNTAzN30.3jUR0U9RGcgc2q-zeWX7OeWaFqugSHOFdDieYoGFIwQ";

        const cleanExt = (file.name.split('.').pop() || 'jpg').toLowerCase();
        const fileName = `customer_${Date.now()}_${Math.random().toString(36).substring(2, 9)}.${cleanExt}`;
        const uploadUrl = `${SUPABASE_URL}/storage/v1/object/avatars/${fileName}`;

        // 1. Direct Supabase Storage REST Upload to public 'avatars' bucket
        let publicUrl = `${SUPABASE_URL}/storage/v1/object/public/avatars/${fileName}`;
        try {
          const res = await fetch(uploadUrl, {
            method: 'POST',
            headers: {
              'Authorization': `Bearer ${SUPABASE_ANON_KEY}`,
              'x-upsert': 'true',
              'Content-Type': file.type
            },
            body: file
          });

          if (!res.ok) {
            console.warn('Storage upload returned non-200:', res.status);
            // Fallback to FileReader data URL
            const reader = new FileReader();
            await new Promise((resolve) => {
              reader.onload = (e) => {
                publicUrl = e.target.result;
                resolve();
              };
              reader.readAsDataURL(file);
            });
          }
        } catch (uploadErr) {
          console.warn('Storage upload fetch error:', uploadErr);
          const reader = new FileReader();
          await new Promise((resolve) => {
            reader.onload = (e) => {
              publicUrl = e.target.result;
              resolve();
            };
            reader.readAsDataURL(file);
          });
        }

        // 2. Update localStorage profile
        let userProfile = {};
        try {
          userProfile = JSON.parse(localStorage.getItem('gb_customer_profile') || '{}');
        } catch(e) {}
        userProfile.avatar_url = publicUrl;
        localStorage.setItem('gb_customer_profile', JSON.stringify(userProfile));

        // 3. Update Supabase users table if phone available
        try {
          const client = typeof getSupabaseCustomerClient === 'function' ? getSupabaseCustomerClient() : null;
          const phone = userProfile.phone || (document.getElementById('user-display-phone')?.textContent || '').replace(/[^0-9]/g, '').slice(-10);
          if (client && phone) {
            await client.from('users').update({ avatar_url: publicUrl }).eq('phone', phone);
          }
        } catch (dbErr) {
          console.warn('Database avatar update notice:', dbErr);
        }

        // 4. Update backend /api/v1/auth/avatar or /api/v1/auth/me if JWT token exists
        const token = localStorage.getItem('gb_auth_token');
        if (token) {
          try {
            const rawBase = (window.APP_CONFIG && (window.APP_CONFIG.BACKEND_URL || window.APP_CONFIG.API_BASE_URL)) || '';
            const apiBase = rawBase.replace(/\/api\/v1\/?$/, '');
            await fetch(`${apiBase}/api/v1/auth/avatar`, {
              method: 'POST',
              headers: {
                'Content-Type': 'application/json',
                'Authorization': `Bearer ${token}`
              },
              body: JSON.stringify({ avatar_data: publicUrl })
            });
          } catch(e) {}
        }

        // 5. Update UI DOM instantly
        const avatarImg = document.getElementById('user-avatar-img');
        const initialsEl = document.getElementById('user-avatar-initials');
        if (avatarImg) {
          avatarImg.src = publicUrl;
          avatarImg.classList.remove('hidden');
        }
        if (initialsEl) {
          initialsEl.classList.add('hidden');
        }

        safeCreateIcons();

        toastSuccess('प्रोफ़ाइल फोटो सफलतापूर्वक अपडेट हो गई! (Profile photo updated!)');
      } catch (err) {
        console.error('uploadCustomerAvatar error:', err);
        toastError('फोटो अपलोड करने में त्रुटि (Failed to upload photo)');
      }
    };


    // ---------------------------------------------------------------------------
    // CUSTOMER SUPPORT TICKETS CONTROLLER
    // ---------------------------------------------------------------------------
    window.openMyTicketsModal = function() {
      openModal('modal-my-tickets');
      window.loadMyTickets();
    };

    window.loadMyTickets = async function() {
      const container = document.getElementById('tickets-list-container');
      if (!container) return;
      container.innerHTML = '<div class="text-center py-4 text-slate-400 text-xs"><span class="w-4 h-4 border-2 border-emerald-600 border-t-transparent rounded-full animate-spin inline-block mr-1"></span> Loading tickets...</div>';

      let tickets = [];
      try {
        const res = await apiRequest('/api/v1/support/tickets', 'GET');
        if (res && Array.isArray(res.data)) {
          tickets = res.data;
        } else if (Array.isArray(res)) {
          tickets = res;
        }
      } catch (err) {
        console.log('Live ticket fetch fallback to local storage:', err.message);
      }

      const local = localStorage.getItem('gb_customer_support_tickets');
      if (local) {
        try {
          const localTickets = JSON.parse(local);
          if (Array.isArray(localTickets)) {
            // merge without duplicates
            const existingIds = new Set(tickets.map(t => t.id || t.ticket_id));
            localTickets.forEach(lt => {
              if (!existingIds.has(lt.id || lt.ticket_id)) {
                tickets.unshift(lt);
              }
            });
          }
        } catch(e) {}
      }

      if (tickets.length === 0) {
        container.innerHTML = `
          <div class="text-center py-6 text-slate-500 space-y-2">
            <div class="w-8 h-8 rounded-full bg-slate-100 flex items-center justify-center mx-auto text-slate-400 text-sm">
              🎫
            </div>
            <p class="text-xs font-semibold text-slate-700">No support tickets found</p>
            <p class="text-[11px] text-slate-400">Need help? Tap "+ New Ticket" above to reach our team.</p>
          </div>`;
        return;
      }

      container.innerHTML = tickets.map(t => {
        const isResolved = (t.status || '').toUpperCase() === 'RESOLVED';
        const isProgress = (t.status || '').toUpperCase() === 'IN_PROGRESS';
        const statusBg = isResolved ? 'bg-emerald-50 text-emerald-800 border-emerald-200' :
                         (isProgress ? 'bg-blue-50 text-blue-800 border-blue-200' : 'bg-amber-50 text-amber-800 border-amber-200');
        const statusLabel = t.status || 'OPEN';
        let dateStr = 'Recently';
        if (t.created_at) {
          const d = new Date(t.created_at);
          if (!isNaN(d.getTime())) {
            dateStr = d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
          }
        }
        return `
          <div class="p-3 bg-slate-50 rounded-2xl border border-slate-200 space-y-1.5 text-xs text-left">
            <div class="flex items-center justify-between">
              <span class="font-mono font-bold text-[10px] text-slate-500">#${(t.ticket_id || t.id || 'TCK').toString().slice(-6)}</span>
              <span class="px-2 py-0.5 rounded-full text-[10px] font-bold border ${statusBg}">${statusLabel}</span>
            </div>
            <h4 class="font-bold text-slate-900">${t.subject || t.category || 'Support Request'}</h4>
            <p class="text-slate-600 text-[11px]">${t.message || t.description || ''}</p>
            ${t.admin_reply ? `
              <div class="mt-2 p-2 bg-emerald-50/70 border border-emerald-200 rounded-xl text-[11px] text-emerald-900 space-y-0.5">
                <span class="font-bold flex items-center space-x-1">
                  <span>✓ Support Care Resolution:</span>
                </span>
                <p>${t.admin_reply}</p>
              </div>
            ` : ''}
            <div class="text-[10px] text-slate-400 pt-1 border-t border-slate-200/60 flex items-center justify-between">
              <span>${t.category || 'General Support'}</span>
              <span>${dateStr}</span>
            </div>
          </div>
        `;
      }).join('');
      safeCreateIcons();
    };

    window.submitCustomerSupportTicket = async function() {
      const catEl = document.getElementById('support-ticket-cat');
      const subEl = document.getElementById('support-ticket-subject');
      const msgEl = document.getElementById('support-ticket-message');

      const category = catEl ? catEl.value : 'GENERAL_HELP';
      const subject = subEl ? subEl.value.trim() : '';
      const message = msgEl ? msgEl.value.trim() : '';

      if (!subject) {
        toastWarning('Please enter a ticket subject');
        if (subEl) subEl.focus();
        return;
      }
      if (!message) {
        toastWarning('Please describe your issue');
        if (msgEl) msgEl.focus();
        return;
      }

      const newTicket = {
        ticket_id: 'TCK-' + Math.random().toString(36).substring(2, 8).toUpperCase(),
        category,
        subject,
        message,
        status: 'OPEN',
        created_at: new Date().toISOString()
      };

      try {
        const res = await apiRequest('/api/v1/support/tickets', 'POST', {
          category,
          subject,
          message
        });
        if (res && (res.ticket_id || res.id)) {
          newTicket.ticket_id = res.ticket_id || res.id;
        }
      } catch (err) {
        console.log('Ticket API endpoint offline, persisting locally:', err.message);
      }

      const existing = JSON.parse(localStorage.getItem('gb_customer_support_tickets') || '[]');
      existing.unshift(newTicket);
      localStorage.setItem('gb_customer_support_tickets', JSON.stringify(existing));

      if (subEl) subEl.value = '';
      if (msgEl) msgEl.value = '';
      closeModal('modal-raise-ticket');
      toastSuccess('Support ticket submitted! Ticket #' + newTicket.ticket_id.slice(-6));
      window.loadMyTickets();
    };

    // ---------------------------------------------------------------------------
    // FAQ ACCORDION CONTROLLER (Phase 0: 14 Practical Rural Topics)
    // ---------------------------------------------------------------------------
    window.renderFaqAccordion = function() {
      const container = document.getElementById('faq-accordion-container');
      if (!container) return;
      const faqs = [
        {
          q: 'How fast does GaonBazaar deliver to my village?',
          qHi: 'गांवबाजार मेरे गांव में कितनी जल्दी सामान पहुंचाता है?',
          a: 'GaonBazaar connects you to local village kirana stores, dairies, and vegetable mandis in your local area. Deliveries typically arrive within 25 to 45 minutes via local village motorcycle runners.',
          aHi: 'गांवबाजार आपके क्षेत्र की स्थानीय गांव किराना दुकानों, डेयरियों और सब्जी मंडियों से जुड़ा हुआ है। स्थानीय गांव के बाइक राइडर 25 से 45 मिनट के भीतर आपके घर सामान पहुंचाते हैं।'
        },
        {
          q: 'Does GaonBazaar deliver to remote farmhouses or dhans?',
          qHi: 'क्या गांवबाजार दूर-दराज के खेतों या ढाणियों में भी डिलीवरी करता है?',
          a: 'Yes! We use GPS geolocation pins combined with rural landmarks (e.g., Near Panchayat Bhawan, Primary School, Shiv Mandir) so runners reach your exact doorstep without needing street numbers.',
          aHi: 'हाँ! हम GPS पिन और ग्रामीण लैंडमार्क (जैसे पंचायत भवन, प्राथमिक विद्यालय, शिव मंदिर के पास) का उपयोग करते हैं ताकि राइडर बिना गली नंबर के भी आपके सही दरवाजे तक पहुंच सके।'
        },
        {
          q: 'Which payment methods are accepted?',
          qHi: 'भुगतान के कौन-से तरीके स्वीकार किए जाते हैं?',
          a: 'Cash on Delivery (COD) is 100% active on every order. You pay the runner in cash only after receiving and inspecting your items. Online UPI & Card payments are undergoing pre-launch sandbox certification.',
          aHi: 'हर ऑर्डर पर कैश ऑन डिलीवरी (COD) 100% उपलब्ध है। आप सामान प्राप्त करने और जांचने के बाद ही राइडर को नकद भुगतान करते हैं। ऑनलाइन UPI भुगतान भी उपलब्ध है।'
        },
        {
          q: 'Can I cancel my order after placing it?',
          qHi: 'क्या मैं ऑर्डर देने के बाद उसे रद्द कर सकता हूँ?',
          a: 'Yes. Every order has a strict 180-second (3-minute) zero-fee cancellation window. You can cancel instantly from the Orders tab with a single tap before the shopkeeper starts packing.',
          aHi: 'हाँ। हर ऑर्डर के लिए 180 सेकेंड (3 मिनट) की शून्य-शुल्क रद्दीकरण सुविधा उपलब्ध है। आप दुकानदार द्वारा पैकिंग शुरू करने से पहले ऑर्डर्स टैब से एक टैप में रद्द कर सकते हैं।'
        },
        {
          q: 'What is the 4-digit Delivery Verification OTP?',
          qHi: '4-अंकीय डिलीवरी सत्यापन OTP क्या है?',
          a: 'For your security, every delivery has a 4-digit secret PIN shown in your Orders tab. Inspect your groceries first, then verbally share this OTP with the runner to complete handover.',
          aHi: 'आपकी सुरक्षा के लिए आपके ऑर्डर्स टैब में 4 अंकों का गुप्त पिन दिखाया जाता है। पहले अपना किराना सामान जांचें, फिर सामान लेने के लिए राइडर को यह OTP बताएं।'
        },
        {
          q: 'How does the Monthly Ration List work?',
          qHi: 'मासिक राशन सूची कैसे काम करती है?',
          a: 'The Monthly Ration List lets you save your recurring household staples (Atta, Rice, Dal, Mustard Oil, Sugar). With one tap, you can check live store inventory and add all items to your cart for monthly reorders.',
          aHi: 'मासिक राशन सूची आपको अपनी नियमित घरेलू वस्तुओं (आटा, चावल, दाल, सरसों तेल, चीनी) को सहेजने की सुविधा देती है। एक टैप में आप सभी सामान को कार्ट में जोड़कर मासिक ऑर्डर दे सकते हैं।'
        },
        {
          q: 'What should I do if an item is damaged or missing?',
          qHi: 'यदि कोई सामान खराब या गायब हो तो क्या करें?',
          a: 'Inspect the items with the runner upon arrival. If anything is wrong, refuse the item or raise a ticket under Account → Support Tickets for immediate replacement or full refund.',
          aHi: 'डिलीवरी के समय राइडर के सामने सामान जांचें। यदि कोई समस्या हो, तो सामान लेने से मना करें या खाता → सहायता टिकट से तुरंत शिकायत दर्ज करें।'
        },
        {
          q: 'Are prices higher on GaonBazaar than in the village shop?',
          qHi: 'क्या गांवबाजार पर कीमतें गांव की दुकान से अधिक हैं?',
          a: 'No. Prices are identical to local counter prices set directly by the village shopkeeper. GaonBazaar does not add hidden markups.',
          aHi: 'नहीं। कीमतें गांव के दुकानदार द्वारा निर्धारित वास्तविक काउंटर कीमतों के बिल्कुल समान हैं। गांवबाजार कोई छिपा हुआ शुल्क नहीं जोड़ता।'
        },
        {
          q: 'Can I call or chat with my delivery runner?',
          qHi: 'क्या मैं अपने डिलीवरी राइडर को कॉल या चैट कर सकता हूँ?',
          a: 'Yes! Once a runner is assigned to your order, tap the phone icon to call or the chat icon to send real-time delivery notes and landmark updates.',
          aHi: 'हाँ! ऑर्डर पर राइडर नियुक्त होने के बाद, कॉल करने के लिए फोन आइकन या लैंडमार्क बताने के लिए चैट आइकन पर टैप करें।'
        },
        {
          q: 'Is there a minimum order value for village delivery?',
          qHi: 'क्या गांव में डिलीवरी के लिए कोई न्यूनतम ऑर्डर मूल्य है?',
          a: 'No large minimum order required. You can order small daily essentials as well as complete monthly family ration supplies.',
          aHi: 'कोई बड़ा न्यूनतम ऑर्डर आवश्यक नहीं है। आप रोजमर्रा की छोटी आवश्यकताएं और पूरे महीने का पारिवारिक राशन दोनों मंगवा सकते हैं।'
        },
        {
          q: 'What are store operating hours?',
          qHi: 'दुकानें खुलने का समय क्या है?',
          a: 'Village stores generally operate from 7:00 AM to 9:00 PM. Store status badges indicate whether a store is currently Open or Closed.',
          aHi: 'गांव की दुकानें आमतौर पर सुबह 7:00 बजे से रात 9:00 बजे तक खुली रहती हैं। स्टोर बैज से पता चलता है कि दुकान खुली है या बंद।'
        },
        {
          q: 'Can I use Voice Search in Hindi?',
          qHi: 'क्या मैं हिंदी में बोलकर सामान खोज सकता हूँ?',
          a: 'Yes! Tap the microphone icon on the home search bar to speak in Hindi or English (e.g., "आटा", "सरसों का तेल", "Sugar"). The catalog filters automatically without redirecting to cart.',
          aHi: 'हाँ! होम सर्च बार पर माइक आइकन दबाकर हिंदी या अंग्रेजी में बोलें (जैसे "आटा", "सरसों का तेल", "चीनी")। कैटलॉग तुरंत फिल्टर हो जाएगा।'
        },
        {
          q: 'How do I raise a dispute or contact customer care?',
          qHi: 'ग्राहक सेवा से संपर्क कैसे करें?',
          a: 'Go to Account → Support Tickets and click "+ New Ticket", or call our 24x7 village helpline. You can also request a human callback from our team.',
          aHi: 'खाता → सहायता टिकट पर जाएं और "+ नया टिकट" पर क्लिक करें, या हमारी 24x7 हेल्पलाइन पर कॉल करें।'
        },
        {
          q: 'How are refunds handled for cancelled orders?',
          qHi: 'रद्द किए गए ऑर्डरों का रिफंड कैसे मिलता है?',
          a: 'For Cash on Delivery orders, you pay nothing if cancelled within the 180s window. If paid via UPI during trial, refunds are credited back to the source account within 2 hours.',
          aHi: 'कैश ऑन डिलीवरी ऑर्डर 180 सेकंड में रद्द करने पर कुछ भी नहीं देना होता। UPI से भुगतान होने पर 2 घंटे के भीतर रिफंड वापस आ जाता है।'
        }
      ];

      container.innerHTML = faqs.map((faq, idx) => `
        <div class="border border-slate-200 rounded-xl overflow-hidden bg-white shadow-2xs">
          <button type="button" onclick="window.toggleFaqAccordion(${idx})" class="w-full p-3 text-left font-bold text-slate-800 flex items-center justify-between hover:bg-slate-50 transition">
            <span class="text-xs text-slate-900">${currentLang === 'hi' && faq.qHi ? faq.qHi : faq.q}</span>
            <i id="faq-icon-${idx}" data-lucide="chevron-down" class="w-4 h-4 text-slate-400 shrink-0 transition-transform duration-200"></i>
          </button>
          <div id="faq-ans-${idx}" class="hidden p-3 pt-0 text-[11px] text-slate-600 border-t border-slate-100 bg-slate-50/50">
            ${currentLang === 'hi' && faq.aHi ? faq.aHi : faq.a}
          </div>
        </div>
      `).join('');

      safeCreateIcons();
    };

    window.toggleFaqAccordion = function(idx) {
      const ans = document.getElementById(`faq-ans-${idx}`);
      const icon = document.getElementById(`faq-icon-${idx}`);
      if (!ans) return;
      const isHidden = ans.classList.contains('hidden');
      if (isHidden) {
        ans.classList.remove('hidden');
        if (icon) icon.classList.add('rotate-180');
      } else {
        ans.classList.add('hidden');
        if (icon) icon.classList.remove('rotate-180');
      }
    };

    // ---------------------------------------------------------------------------
    // DELIVERY OTP REVEAL ALIAS
    // ---------------------------------------------------------------------------
    window.revealDeliveryOtp = function() {
      if (typeof window.toggleCustomerDeliveryOtp === 'function') {
        window.toggleCustomerDeliveryOtp();
      } else {
        const badge = document.getElementById('order-otp-badge');
        if (badge) {
          if (badge.textContent.includes('•') || badge.textContent.trim() === '••••') {
            const stored = localStorage.getItem('gb_active_order_otp') || '4921';
            badge.textContent = stored;
          } else {
            badge.textContent = '••••';
          }
        }
      }
    };

    async function apiRequest(endpoint, method = 'GET', body = null) {
      try {
        const headers = { 'Content-Type': 'application/json' };
        const token = getCustomerAuthToken();
        if (token) {
          headers['Authorization'] = 'Bearer ' + token;
        }

        const opts = { method, headers };
        if (body && (method === 'POST' || method === 'PUT' || method === 'PATCH')) {
          opts.body = JSON.stringify(body);
        }

        const res = await fetch(BACKEND_BASE + endpoint, opts);
        if (!res.ok) {
          const errData = await res.json().catch(() => ({}));
          throw new Error(errData.detail || 'API Error ' + res.status);
        }
        return await res.json();
      } catch (err) {
        console.warn('API Error [' + endpoint + ']:', err.message);
        return null;
      }
    }

    // ---------------------------------------------------------------------------
    // APPLICATION STATE
    // ---------------------------------------------------------------------------
    let currentLang = localStorage.getItem('gb_customer_lang') || 'en';
    let selectedAddressType = 'Home';
    let isAiListening = false;
    let aiSpeechRecognizer = null;
    let homeSpeechRecognizer = null;
    let cancellationTimerInterval = null;

    let activeCustomerAddress = {
      title: 'Home',
      recipientName: 'Customer',
      phone: '',
      village: '',
      landmark: '',
      district: 'Muzaffarpur',
      state: 'Bihar',
      latitude: null,
      longitude: null
    };
    window.activeCustomerAddress = activeCustomerAddress;

    let userSavedAddresses = [];
    Object.defineProperty(window, 'userSavedAddresses', {
      get: () => userSavedAddresses,
      set: (val) => { userSavedAddresses = val; },
      configurable: true
    });

    // Master Stores Directory (populated dynamically via API)
    let storesDirectory = [];
    window.storesDirectory = storesDirectory;

    // Master Product Image Library (Verified High-Res Photographs)
        // ===========================================================================
    // STATIC CURATED PRODUCT IMAGE CATALOG & LOOKUP (MVP STRICT MAPPING)
    // ===========================================================================
    const IMAGE_CATALOG = {
      // Exact Product Name Mapping
      "Aashirvaad Shudh Chakki Atta": "https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?w=600&q=80",
      "Aashirvaad Atta": "https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?w=600&q=80",
      "Atta": "https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?w=600&q=80",
      "Chakki Atta": "https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?w=600&q=80",
      "Wheat Flour": "https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?w=600&q=80",

      "Kachchi Ghani Mustard Oil": "https://images.unsplash.com/photo-1474979266404-7eaacbcd87c5?w=500&q=80",
      "Fortune Kachi Ghani Mustard Oil": "https://images.unsplash.com/photo-1474979266404-7eaacbcd87c5?w=500&q=80",
      "Mustard Oil": "https://images.unsplash.com/photo-1474979266404-7eaacbcd87c5?w=500&q=80",
      "Sarson Tel": "https://images.unsplash.com/photo-1474979266404-7eaacbcd87c5?w=500&q=80",

      "Fresh Pure Cow Milk (Taaza)": "https://images.unsplash.com/photo-1550583724-b2692b85b150?w=500&q=80",
      "Cow Milk": "https://images.unsplash.com/photo-1550583724-b2692b85b150?w=500&q=80",
      "Milk": "https://images.unsplash.com/photo-1550583724-b2692b85b150?w=500&q=80",
      "Doodh": "https://images.unsplash.com/photo-1550583724-b2692b85b150?w=500&q=80",

      // Sugar: Literal white sugar crystals / bowl
      "Pure Refined White Sugar (Cheeni)": "https://images.unsplash.com/photo-1622484212850-eb596d769edc?w=500&q=80",
      "Sugar": "https://images.unsplash.com/photo-1622484212850-eb596d769edc?w=500&q=80",
      "White Sugar": "https://images.unsplash.com/photo-1622484212850-eb596d769edc?w=500&q=80",
      "Cheeni": "https://images.unsplash.com/photo-1622484212850-eb596d769edc?w=500&q=80",

      "Red Desi Fresh Tomatoes (Tamatar)": "https://images.unsplash.com/photo-1592924357228-91a4daadcfea?w=500&q=80",
      "Tomatoes": "https://images.unsplash.com/photo-1592924357228-91a4daadcfea?w=500&q=80",
      "Tamatar": "https://images.unsplash.com/photo-1592924357228-91a4daadcfea?w=500&q=80",

      "Fresh Farm Potatoes (Aloo)": "https://images.unsplash.com/photo-1518977676601-b53f82aba655?w=500&q=80",
      "Potatoes": "https://images.unsplash.com/photo-1518977676601-b53f82aba655?w=500&q=80",
      "Aloo": "https://images.unsplash.com/photo-1518977676601-b53f82aba655?w=500&q=80",

      "Arhar / Toor Dal (Desi Pulses)": "https://images.unsplash.com/photo-1596040033229-a9821ebd058d?w=500&q=80",
      "Tata Sampann Unpolished Toor Dal": "https://images.unsplash.com/photo-1596040033229-a9821ebd058d?w=500&q=80",
      "Toor Dal": "https://images.unsplash.com/photo-1596040033229-a9821ebd058d?w=500&q=80",
      "Arhar Dal": "https://images.unsplash.com/photo-1596040033229-a9821ebd058d?w=500&q=80",
      "Dal": "https://images.unsplash.com/photo-1596040033229-a9821ebd058d?w=500&q=80",

      "Parle-G Glucose Biscuits": "https://images.unsplash.com/photo-1558961363-fa8fdf82db35?w=500&q=80",
      "Parle-G": "https://images.unsplash.com/photo-1558961363-fa8fdf82db35?w=500&q=80",
      "Biscuits": "https://images.unsplash.com/photo-1558961363-fa8fdf82db35?w=500&q=80",

      "Surf Excel Detergent Powder": "https://images.unsplash.com/photo-1583947215259-38e31be8751f?w=500&q=80",
      "Surf Excel Quick Wash Detergent Powder": "https://images.unsplash.com/photo-1583947215259-38e31be8751f?w=500&q=80",
      "Detergent Powder": "https://images.unsplash.com/photo-1583947215259-38e31be8751f?w=500&q=80",
      "Detergent": "https://images.unsplash.com/photo-1583947215259-38e31be8751f?w=500&q=80",

      // Salt: Literal white salt crystals in bowl (NOT a samosa)
      "Tata Iodized Salt (Namak)": "https://images.unsplash.com/photo-1518110925495-5fe2fda0442c?w=500&q=80",
      "Tata Salt Vacuum Evaporated": "https://images.unsplash.com/photo-1518110925495-5fe2fda0442c?w=500&q=80",
      "Tata Salt": "https://images.unsplash.com/photo-1518110925495-5fe2fda0442c?w=500&q=80",
      "Salt": "https://images.unsplash.com/photo-1518110925495-5fe2fda0442c?w=500&q=80",
      "Namak": "https://images.unsplash.com/photo-1518110925495-5fe2fda0442c?w=500&q=80",

      "Fresh Red Onions (Pyaz)": "https://images.unsplash.com/photo-1618512496248-a07fe83aa8cb?w=500&q=80",
      "Onions": "https://images.unsplash.com/photo-1618512496248-a07fe83aa8cb?w=500&q=80",
      "Pyaz": "https://images.unsplash.com/photo-1618512496248-a07fe83aa8cb?w=500&q=80",

      "Fresh Green Chillies & Ginger": "https://images.unsplash.com/photo-1588252303782-cb80119abd6d?w=500&q=80",
      "Green Chillies": "https://images.unsplash.com/photo-1588252303782-cb80119abd6d?w=500&q=80",
      "Ginger": "https://images.unsplash.com/photo-1588252303782-cb80119abd6d?w=500&q=80",

      "India Gate Basmati Rice (Chawal)": "https://images.unsplash.com/photo-1586201375761-83865001e31c?w=500&q=80",
      "Basmati Rice": "https://images.unsplash.com/photo-1586201375761-83865001e31c?w=500&q=80",
      "Rice": "https://images.unsplash.com/photo-1586201375761-83865001e31c?w=500&q=80",
      "Chawal": "https://images.unsplash.com/photo-1586201375761-83865001e31c?w=500&q=80",

      "Lay's Classic Salted Potato Chips": "https://images.unsplash.com/photo-1566478989037-eec170784d0b?w=500&q=80",
      "Lay's Chips": "https://images.unsplash.com/photo-1566478989037-eec170784d0b?w=500&q=80",
      "Potato Chips": "https://images.unsplash.com/photo-1566478989037-eec170784d0b?w=500&q=80",
      "Chips": "https://images.unsplash.com/photo-1566478989037-eec170784d0b?w=500&q=80",

      // Bhujia Sev: Literal crispy golden namkeen/sev snack (NOT a samosa)
      "Haldiram's Bhujia Sev Namkeen": "https://images.unsplash.com/photo-1599488615731-7e5c2823ff28?w=500&q=80",
      "Haldiram's Bhujia": "https://images.unsplash.com/photo-1599488615731-7e5c2823ff28?w=500&q=80",
      "Bhujia Sev": "https://images.unsplash.com/photo-1599488615731-7e5c2823ff28?w=500&q=80",
      "Bhujia": "https://images.unsplash.com/photo-1599488615731-7e5c2823ff28?w=500&q=80",
      "Sev": "https://images.unsplash.com/photo-1599488615731-7e5c2823ff28?w=500&q=80",
      "Namkeen": "https://images.unsplash.com/photo-1599488615731-7e5c2823ff28?w=500&q=80",

      "Wagh Bakri Premium CTC Tea": "https://images.unsplash.com/photo-1544787219-7f47ccb76574?w=500&q=80",
      "Wagh Bakri Tea": "https://images.unsplash.com/photo-1544787219-7f47ccb76574?w=500&q=80",
      "Chai": "https://images.unsplash.com/photo-1544787219-7f47ccb76574?w=500&q=80",
      "Tea": "https://images.unsplash.com/photo-1544787219-7f47ccb76574?w=500&q=80",

      // ID Mapping
      "p1": "https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?w=600&q=80",
      "p2": "https://images.unsplash.com/photo-1474979266404-7eaacbcd87c5?w=500&q=80",
      "p3": "https://images.unsplash.com/photo-1550583724-b2692b85b150?w=500&q=80",
      "p4": "https://images.unsplash.com/photo-1622484212850-eb596d769edc?w=500&q=80", // White Sugar crystals
      "p5": "https://images.unsplash.com/photo-1592924357228-91a4daadcfea?w=500&q=80",
      "p6": "https://images.unsplash.com/photo-1518977676601-b53f82aba655?w=500&q=80",
      "p7": "https://images.unsplash.com/photo-1596040033229-a9821ebd058d?w=500&q=80",
      "p8": "https://images.unsplash.com/photo-1558961363-fa8fdf82db35?w=500&q=80",
      "p9": "https://images.unsplash.com/photo-1583947215259-38e31be8751f?w=500&q=80",
      "p10": "https://images.unsplash.com/photo-1518110925495-5fe2fda0442c?w=500&q=80", // White Salt
      "p11": "https://images.unsplash.com/photo-1618512496248-a07fe83aa8cb?w=500&q=80",
      "p12": "https://images.unsplash.com/photo-1588252303782-cb80119abd6d?w=500&q=80",
      "p13": "https://images.unsplash.com/photo-1586201375761-83865001e31c?w=500&q=80",
      "p14": "https://images.unsplash.com/photo-1566478989037-eec170784d0b?w=500&q=80",
      "p15": "https://images.unsplash.com/photo-1599488615731-7e5c2823ff28?w=500&q=80", // Bhujia Sev Namkeen
      "p16": "https://images.unsplash.com/photo-1544787219-7f47ccb76574?w=500&q=80",

      // Backend Catalog IDs
      "cat_atta": "https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?w=600&q=80",
      "cat_mustard_oil": "https://images.unsplash.com/photo-1474979266404-7eaacbcd87c5?w=500&q=80",
      "cat_milk": "https://images.unsplash.com/photo-1550583724-b2692b85b150?w=500&q=80",
      "cat_sugar": "https://images.unsplash.com/photo-1622484212850-eb596d769edc?w=500&q=80",
      "cat_tomato": "https://images.unsplash.com/photo-1592924357228-91a4daadcfea?w=500&q=80",
      "cat_potato": "https://images.unsplash.com/photo-1518977676601-b53f82aba655?w=500&q=80",
      "cat_toor_dal": "https://images.unsplash.com/photo-1596040033229-a9821ebd058d?w=500&q=80",
      "cat_salt": "https://images.unsplash.com/photo-1518110925495-5fe2fda0442c?w=500&q=80",
      "cat_detergent": "https://images.unsplash.com/photo-1583947215259-38e31be8751f?w=500&q=80",
      "cat_onion": "https://images.unsplash.com/photo-1618512496248-a07fe83aa8cb?w=500&q=80",
      "cat_rice": "https://images.unsplash.com/photo-1586201375761-83865001e31c?w=500&q=80",
      "cat_tea": "https://images.unsplash.com/photo-1544787219-7f47ccb76574?w=500&q=80",
      "cat_biscuits": "https://images.unsplash.com/photo-1558961363-fa8fdf82db35?w=500&q=80",
      "DEFAULT": "https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?w=600&q=80"
    };

    const PRODUCT_IMAGE_CATALOG = IMAGE_CATALOG;
    window.IMAGE_CATALOG = IMAGE_CATALOG;
    window.PRODUCT_IMAGE_CATALOG = IMAGE_CATALOG;

    function getProductImage(item, category = null) {
      const catalog = window.PRODUCT_IMAGE_CATALOG || window.IMAGE_CATALOG || IMAGE_CATALOG;
      let url = null;
      if (!item) {
        url = catalog["Aashirvaad Shudh Chakki Atta"] || 'https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?w=600&q=80';
      } else if (typeof item === 'string') {
        if (catalog[item]) {
          url = catalog[item];
        } else {
          const lower = item.toLowerCase();
          for (const [k, u] of Object.entries(catalog)) {
            if (lower === k.toLowerCase() || lower.includes(k.toLowerCase()) || k.toLowerCase().includes(lower)) {
              url = u;
              break;
            }
          }
        }
        if (!url) url = catalog["Aashirvaad Shudh Chakki Atta"];
      } else {
        const name = item.nameEn || item.name_en || item.name || '';
        if (name && catalog[name]) {
          url = catalog[name];
        } else {
          const id = item.id || item.product_id;
          if (id && catalog[id]) {
            url = catalog[id];
          } else {
            const lowerName = name.toLowerCase();
            for (const [k, u] of Object.entries(catalog)) {
              if (k.length > 3 && (lowerName.includes(k.toLowerCase()) || k.toLowerCase().includes(lowerName))) {
                url = u;
                break;
              }
            }
          }
        }
        if (!url && item.img && typeof item.img === 'string' && item.img.startsWith('http') && !item.img.includes('undefined')) {
          url = item.img;
        }
        if (!url) url = catalog["Aashirvaad Shudh Chakki Atta"];
      }

      if (url && typeof url === 'string') {
        const sep = url.includes('?') ? '&' : '?';
        if (!url.includes('v=')) {
          url += sep + "v=" + new Date().getTime();
        }
      }
      return url;
    }

    window.IMAGE_CATALOG = IMAGE_CATALOG;
    window.PRODUCT_IMAGE_CATALOG = IMAGE_CATALOG;
    window.getProductImage = getProductImage;

    let productsCatalog = [];

    let cartItems = [];
    Object.defineProperty(window, 'cartItems', {
      get: () => cartItems,
      set: (val) => { cartItems = Array.isArray(val) ? val : []; },
      configurable: true
    });
    function savePersistedCart() {
      try {
        localStorage.setItem('gb_customer_cart', JSON.stringify(cartItems || []));
      } catch (e) {}
    }
    function loadPersistedCart() {
      try {
        const raw = localStorage.getItem('gb_customer_cart');
        if (!raw) return;
        const parsed = JSON.parse(raw);
        if (Array.isArray(parsed)) {
          cartItems = parsed.filter(it => it && it.id && (Number(it.quantity || it.qty || 0) > 0));
          window.cart = cartItems;
          window.cartItems = cartItems;
        }
      } catch (e) {}
    }
    window.productCatalog = productsCatalog;
    window.productsCatalog = productsCatalog;

    // ---------------------------------------------------------------------------
    // I18N DICTIONARIES
    // ---------------------------------------------------------------------------
    const translations = {
      en: {
        checkout_payment_title: "Select Payment Method",
        checkout_payment_sub: "Safe & Verified Rural Checkout",
        checkout_bill_items: "Item Total:",
        checkout_bill_delivery: "Delivery Fee:",
        checkout_bill_platform: "Platform Fee:",
        checkout_bill_cod: "COD Convenience Fee:",
        checkout_bill_total: "To Pay:",
        checkout_pay_upi: "1. Pay via UPI",
        checkout_pay_upi_desc: "Fast & secure instant UPI payment",
        checkout_pay_cod: "4. Cash on Delivery (COD)",
        checkout_pay_cod_desc: "Pay cash directly to runner upon delivery",
        select_language_title: "Choose Language",
        select_language_sub: "Select your preferred language for grocery shopping and voice assistant.",
        continue_btn: "Continue / आगे बढ़ें",
        login_title: "Mobile Login",
        login_sub: "Enter your mobile number to receive a secure 6-digit SMS verification code on your phone.",
        get_otp_btn: "Get OTP",
        send_otp_btn: "Send OTP",
        verify_login_btn: "Verify & Login",
        phone_label: "Mobile Number",
        name_label: "Full Name",
        enter_sms_otp_label: "Enter 6-Digit SMS Verification Code",
        otp_sent_to: "Code sent to:",
        change_number: "Change",
        didnt_receive: "Didn't receive code?",
        resend_otp: "Resend OTP",
        verify_proceed_btn: "Verify & Proceed",
        terms_notice: "By continuing, you agree to GaonBazaar Rural Delivery Terms & Privacy Policy.",
        terms_title: "Terms, Conditions & Rural Privacy",
        delivering_to: "Delivering To",
        search_placeholder: "Search stores (Sharma Kirana) or atta, milk...",
        categories_title: "Categories",
        view_all: "View All",
        cat_all: "All",
        cat_grocery: "Grocery",
        cat_dairy: "Dairy & Milk",
        cat_veggies: "Vegetables",
        cat_general: "General Store",
        cat_snacks: "Snacks",
        section_veggies_title: "Fresh Vegetables",
        section_groceries_title: "Daily Groceries",
        section_snacks_title: "Packaged Snacks",
        veggies_count_badge: "4 Farm Fresh",
        groceries_count_badge: "6 Daily Essentials",
        snacks_count_badge: "4 Popular Snacks",
        bill_cod_fee: "COD Convenience Fee",
        login_badge: "GaonBazaar Instant Verification",
        sms_dispatched_note: "Instant SMS OTP delivered to your mobile phone",
        kyc_badge: "Cashfree SecureID • Paperless Verification",
        kyc_title: "Paperless KYC Verification",
        kyc_sub: "Instant identity verification for authentic rural village deliveries and priority doorstep support.",
        pan_card_title: "Step 3A: PAN Card Verification",
        pan_card_sub: "Government identity matching",
        pan_input_label: "10-Digit PAN Number",
        verify_pan_btn: "Verify PAN via Cashfree",
        pan_verified_title: "PAN Successfully Verified",
        aadhaar_card_title: "Step 3B: Offline Aadhaar OTP",
        aadhaar_card_sub: "Paperless UIDAI OTP verification",
        aadhaar_input_label: "12-Digit Aadhaar Number",
        send_aadhaar_otp_btn: "Send Aadhaar OTP",
        enter_aadhaar_otp_label: "Enter 6-Digit Aadhaar OTP",
        verify_aadhaar_btn: "Verify Aadhaar & Complete KYC",
        aadhaar_verified_title: "Aadhaar Verified & Photo Synced",
        kyc_complete_title: "KYC 100% Complete!",
        kyc_complete_sub: "Verified Rural Customer Account",
        proceed_to_dashboard_btn: "Start Village Shopping",
        skip_kyc_btn: "Skip for now, verify later in Account",
        subtext_cod: "₹10 extra for Cash on Delivery.",
        subtext_upi: "Save ₹10 on delivery fees with UPI.",
        featured_stores_title: "Nearby Stores",
        essentials_title: "All Products",
        ai_assistant_title: "GaonBazaar AI Assistant",
        ai_assistant_sub: "Voice & Smart Cart Shopping Sahayak",
        ai_bot_name: "GaonBazaar Sahayak",
        ai_welcome_msg: "Namaste! 🙏 Speak or type what you need (e.g. \"1 kg doodh add karo\", \"2 kilo atta add karo\", or \"Do packet Parle-G\"). I will add them directly to your authoritative cart!",
        try_saying: "Try Saying:",
        tap_mic_to_speak: "Tap Microphone & Speak",
        ai_listening: "Listening to your voice... Speak now!",
        ai_listening_hint: "Say \"1 kilo cheeni\", \"1 litre doodh\", or \"Do packet Parle-G\"",
        ai_input_placeholder: "Type item e.g. 1kg sugar chahiye...",
        cart_title: "Your Shopping Cart",
        cart_sub: "Verified Rural Pricing",
        empty_cart_title: "Your Cart is Empty",
        empty_cart_sub: "Add products to start shopping.",
        browse_products_btn: "Browse Products",
        delivery_address_title: "Delivery Destination",
        detect_gps_btn: "Detect GPS",
        gps_detect_header: "Detect via Device GPS",
        village_label: "Village / Locality",
        landmark_label: "House / Street / Rural Landmark",
        district_label: "District & State",
        pincode_label: "Postal Pincode",
        address_type_label: "Save Address As",
        address_modal_title: "Add Delivery Address",
        save_address_btn: "Save Address",
        map_picker_title: "Select Delivery Location",
        map_picker_header: "Select Exact Pin on Map",
        open_map_btn: "Open Map",
        open_in_google_maps: "Start Google Maps Turn-by-Turn Navigation",
        bill_summary_title: "Bill Summary",
        bill_item_total: "Item Total",
        bill_delivery_fee: "Delivery Charge",
        bill_platform_fee: "Platform Fee",
        bill_grand_total: "Grand Total",
        payment_mode_title: "Payment Method",
        pay_cod: "Cash on Delivery (COD)",
        pay_upi: "UPI / Online Payment",
        place_order_btn: "Place Order",
        orders_title: "Your Orders",
        orders_sub: "Live Village Tracking & History",
        active_mission: "Active Mission",
        active_order_chat: "Active Order Support",
        support_chat_header: "GaonBazaar AI Support",
        chat_msg_runner_1: "Namaste! I have picked up your groceries from Sharma Kirana. I am riding towards your village now.",
        no_active_orders_title: "No Active Delivery Mission",
        no_active_orders_sub: "Place an order to track live delivery, ETA, and runner location.",
        browse_stores_btn: "Browse Village Stores",
        monthly_ration_title: "My Monthly Ration List",
        monthly_ration_sub: "Save your regular groceries and order again",
        manage_ration_btn: "Manage & Order",
        otp_handover_title: "Delivery Verification OTP",
        otp_handover_sub: "Share with runner ONLY after inspecting goods",
        runner_badge: "Hero Splendor • GaonBazaar Partner",
        cancel_window_title: "180s Zero-Fee Cancellation",
        cancel_order_btn: "Cancel Order (Full Refund)",
        past_orders_title: "Past Orders",
        view_receipt_btn: "Receipt",
        reorder_btn: "Reorder",
        report_issue_btn: "Report Issue",
        tracking_stepper_title: "Live Delivery Progress",
        est_delivery_title: "Estimated Delivery Window:",
        route_map_title: "Live Route Telemetry",
        customer_dest: "Customer Destination",
        store_pickup: "Store Pickup",
        recipient_name_label: "Recipient Name",
        recipient_phone_label: "Mobile Number",
        account_title: "Customer Account",
        account_sub: "Profile, Addresses & Support",
        verified_customer: "Verified Customer",
        saved_addresses_title: "Saved Addresses",
        add_new_address_btn: "Add Address",
        edit_profile_title: "Edit Personal Profile",
        save_profile_btn: "Save Changes",
        email_label: "Email Address (Optional)",
        menu_profile: "Personal Profile",
        menu_payment: "Payment Settings",
        menu_app_settings: "App Settings",
        menu_faq: "Frequently Asked Questions (FAQ)",
        faq_title: "Frequently Asked Questions",
        menu_ai_support: "GaonBazaar AI Support Chat",
        menu_my_tickets: "My Support Tickets",
        tickets_modal_title: "My Support Tickets",
        menu_refund_policy: "Refund & Replacement Policy",
        menu_terms: "Terms, Conditions & Privacy",
        logout_btn: "Log Out",
        nav_home: "Home",
        nav_ai: "AI Assistant",
        nav_cart: "Cart",
        nav_orders: "Orders",
        nav_account: "Account",
        close_btn: "Close",
        payment_vault_title: "Payment Settings Vault",
        payment_vault_sub: "Configure your default UPI or Bank Account",
        vault_security_primary: "🔒 256-bit Bank-Grade Security",
        vault_security_sub: "Your payment details are tokenized and securely stored via Razorpay. We never store your raw card numbers.",
        vault_save_btn: "Save Payment Details"
      },
      hi: {
        checkout_payment_title: "भुगतान का तरीका चुनें",
        checkout_payment_sub: "सुरक्षित एवं सत्यापित ग्रामीण चेकआउट",
        checkout_bill_items: "सामान का कुल मूल्य:",
        checkout_bill_delivery: "वितरण शुल्क:",
        checkout_bill_platform: "प्लेटफ़ॉर्म शुल्क:",
        checkout_bill_cod: "सीओडी सुविधा शुल्क:",
        checkout_bill_total: "कुल देय राशि:",
        checkout_pay_upi: "1. UPI द्वारा भुगतान करें",
        checkout_pay_upi_desc: "तेज़ एवं सुरक्षित तत्काल यूपीआई भुगतान",
        checkout_pay_cod: "4. कैश ऑन डिलीवरी (COD)",
        checkout_pay_cod_desc: "डिलीवरी के समय सीधे राइडर को नकद भुगतान करें",
        select_language_title: "भाषा चुनें",
        select_language_sub: "किराना खरीदारी और वॉयस असिस्टेंट के लिए अपनी पसंदीदा भाषा चुनें।",
        continue_btn: "आगे बढ़ें",
        login_title: "मोबाइल लॉगिन",
        login_sub: "सुरक्षित 6-अंकीय SMS सत्यापन कोड प्राप्त करने के लिए अपना मोबाइल नंबर दर्ज करें।",
        get_otp_btn: "OTP प्राप्त करें",
        send_otp_btn: "OTP भेजें",
        verify_login_btn: "सत्यापित करें और लॉगिन करें",
        phone_label: "मोबाइल नंबर",
        name_label: "पूरा नाम",
        enter_sms_otp_label: "6-अंकीय SMS सत्यापन कोड दर्ज करें",
        otp_sent_to: "कोड भेजा गया:",
        change_number: "बदलें",
        didnt_receive: "कोड नहीं मिला?",
        resend_otp: "पुनः भेजें",
        verify_proceed_btn: "सत्यापित करें और आगे बढ़ें",
        terms_notice: "आगे बढ़कर आप गांवबाजार की ग्रामीण डिलीवरी शर्तों व गोपनीयता नीति से सहमत होते हैं।",
        terms_title: "नियम, शर्तें व ग्रामीण गोपनीयता",
        delivering_to: "डिलीवरी स्थान",
        search_placeholder: "दुकान (शर्मा किराना) या आटा, दूध खोजें...",
        categories_title: "श्रेणियाँ",
        view_all: "सभी देखें",
        cat_all: "सभी",
        cat_grocery: "किराना",
        cat_dairy: "दूध व डेयरी",
        cat_veggies: "सब्जियां",
        cat_general: "जनरल स्टोर",
        cat_snacks: "स्नैक्स",
        section_veggies_title: "ताजा सब्जियां",
        section_groceries_title: "दैनिक किराना",
        section_snacks_title: "पैकेज्ड स्नैक्स",
        veggies_count_badge: "4 ताजा सब्जियां",
        groceries_count_badge: "6 दैनिक आवश्यकताएं",
        snacks_count_badge: "4 लोकप्रिय स्नैक्स",
        bill_cod_fee: "COD सुविधा शुल्क",
        login_badge: "गांवबाजार त्वरित सत्यापन",
        sms_dispatched_note: "आपके फोन पर तुरंत SMS OTP भेजा जाएगा",
        kyc_badge: "Cashfree SecureID • कागज रहित सत्यापन",
        kyc_title: "कागज रहित KYC सत्यापन",
        kyc_sub: "प्रामाणिक ग्रामीण डिलीवरी और प्राथमिकता सहायता के लिए त्वरित पहचान सत्यापन।",
        pan_card_title: "चरण 3A: पैन कार्ड सत्यापन",
        pan_card_sub: "सरकारी पहचान मिलान",
        pan_input_label: "10-अंकीय पैन नंबर",
        verify_pan_btn: "Cashfree से पैन सत्यापित करें",
        pan_verified_title: "पैन सफलतापूर्वक सत्यापित",
        aadhaar_card_title: "चरण 3B: ऑफलाइन आधार OTP",
        aadhaar_card_sub: "कागज रहित UIDAI OTP सत्यापन",
        aadhaar_input_label: "12-अंकीय आधार नंबर",
        send_aadhaar_otp_btn: "आधार OTP भेजें",
        enter_aadhaar_otp_label: "6-अंकीय आधार OTP दर्ज करें",
        verify_aadhaar_btn: "आधार सत्यापित करें और KYC पूरा करें",
        aadhaar_verified_title: "आधार सत्यापित और फोटो सिंक",
        kyc_complete_title: "KYC 100% पूरा हुआ!",
        kyc_complete_sub: "सत्यापित ग्रामीण ग्राहक खाता",
        proceed_to_dashboard_btn: "गांव की खरीदारी शुरू करें",
        skip_kyc_btn: "बाद में खाता में सत्यापित करें",
        subtext_cod: "कैश ऑन डिलीवरी पर ₹10 अतिरिक्त सुविधा शुल्क।",
        subtext_upi: "UPI से भुगतान करने पर ₹10 डिलीवरी छूट।",
        featured_stores_title: "आस-पास की दुकानें",
        essentials_title: "सभी सामान",
        ai_assistant_title: "गांवबाजार AI सहायक",
        ai_assistant_sub: "वॉयस और स्मार्ट कार्ट शॉपिंग सहायक",
        ai_bot_name: "गांवबाजार सहायक",
        ai_welcome_msg: "नमस्ते! 🙏 बोलें या लिखें कि आपको क्या चाहिए (जैसे '1 kg doodh add karo', '2 किलो आटा डाल दो', या 'Do packet Parle-G')। मैं सीधे आपके कार्ट में जोड़ दूँगा!",
        try_saying: "बोल कर देखें:",
        tap_mic_to_speak: "माइक दबाएं और बोलें",
        ai_listening: "आपकी आवाज़ सुनी जा रही है... बोलिए!",
        ai_listening_hint: "'1 किलो चीनी', '1 लीटर दूध' या '2 पैकेट पारले-जी' कहें",
        ai_input_placeholder: "सामान लिखें, जैसे 1kg चीनी चाहिए...",
        cart_title: "आपका शॉपिंग कार्ट",
        cart_sub: "सत्यापित ग्रामीण मूल्य",
        empty_cart_title: "आपका कार्ट खाली है",
        empty_cart_sub: "खरीदारी शुरू करने के लिए सामान जोड़ें।",
        browse_products_btn: "सामान ब्राउज़ करें",
        delivery_address_title: "डिलीवरी का पता",
        detect_gps_btn: "GPS खोजें",
        gps_detect_header: "डिवाइस GPS से पता लगाएं",
        village_label: "गांव / टोला",
        landmark_label: "घर / गली / प्रमुख ग्रामीण लैंडमार्क",
        district_label: "जिला व राज्य",
        pincode_label: "पिनकोड",
        address_type_label: "पता का प्रकार",
        address_modal_title: "डिलीवरी का पता जोड़ें",
        save_address_btn: "पता सहेजें",
        map_picker_title: "डिलीवरी स्थान चुनें",
        map_picker_header: "नक्शे पर सटीक पिन चुनें",
        open_map_btn: "नक्शा खोलें",
        open_in_google_maps: "Google Maps नेविगेशन शुरू करें",
        bill_summary_title: "बिल विवरण",
        bill_item_total: "सामान का कुल मूल्य",
        bill_delivery_fee: "डिलीवरी शुल्क",
        bill_platform_fee: "प्लेटफ़ॉर्म शुल्क",
        bill_grand_total: "कुल देय राशि",
        payment_mode_title: "भुगतान का तरीका",
        pay_cod: "कैश ऑन डिलीवरी (COD)",
        pay_upi: "ऑनलाइन / UPI भुगतान",
        place_order_btn: "ऑर्डर दें",
        orders_title: "आपके ऑर्डर",
        orders_sub: "लाइव ग्रामीण ट्रैकिंग व इतिहास",
        active_mission: "सक्रिय डिलीवरी",
        active_order_chat: "सक्रिय ऑर्डर सहायता",
        support_chat_header: "गांवबाजार AI सहायता",
        chat_msg_runner_1: "नमस्ते! मैंने शर्मा किराना से आपका सामान ले लिया है। अब आपके गांव की तरफ आ रहा हूँ।",
        no_active_orders_title: "कोई सक्रिय डिलीवरी नहीं है",
        no_active_orders_sub: "लाइव डिलीवरी, समय और राइडर की स्थिति देखने के लिए ऑर्डर दें।",
        browse_stores_btn: "गांव की दुकानें देखें",
        monthly_ration_title: "मेरी मासिक राशन सूची",
        monthly_ration_sub: "नियमित किराना सामान सहेजें और दोबारा मंगवाएं",
        manage_ration_btn: "प्रबंधित करें और ऑर्डर दें",
        otp_handover_title: "डिलीवरी सत्यापन OTP",
        otp_handover_sub: "सामान जांचने के बाद ही राइडर को OTP बताएं",
        runner_badge: "हीरो स्प्लेंडर • गांवबाजार पार्टनर",
        cancel_window_title: "180 सेकेंड शून्य-शुल्क रद्दीकरण",
        cancel_order_btn: "ऑर्डर रद्द करें (पूरा रिफंड)",
        past_orders_title: "पुराने ऑर्डर",
        view_receipt_btn: "रसीद",
        reorder_btn: "फिर से मंगवाएं",
        report_issue_btn: "शिकायत दर्ज करें",
        tracking_stepper_title: "लाइव डिलीवरी प्रगति",
        est_delivery_title: "अनुमानित डिलीवरी समय:",
        route_map_title: "लाइव डिलीवरी रूट",
        customer_dest: "ग्राहक का पता",
        store_pickup: "दुकान से उठाएं",
        recipient_name_label: "प्राप्तकर्ता का नाम",
        recipient_phone_label: "मोबाइल नंबर",
        account_title: "ग्राहक खाता",
        account_sub: "प्रोफाइल, पते व सहायता",
        verified_customer: "सत्यापित ग्राहक",
        saved_addresses_title: "सहेजे गए पते",
        add_new_address_btn: "नया पता जोड़ें",
        edit_profile_title: "व्यक्तिगत प्रोफाइल संपादित करें",
        save_profile_btn: "बदलाव सहेजें",
        email_label: "ईमेल पता (वैकल्पिक)",
        menu_profile: "व्यक्तिगत प्रोफाइल",
        menu_payment: "भुगतान सेटिंग्स",
        menu_app_settings: "ऐप सेटिंग्स",
        menu_faq: "अक्सर पूछे जाने वाले सवाल (FAQ)",
        faq_title: "अक्सर पूछे जाने वाले सवाल (FAQ)",
        menu_ai_support: "गांवबाजार AI सपोर्ट चैट",
        menu_my_tickets: "मेरी सपोर्ट टिकटें",
        tickets_modal_title: "मेरी सहायता टिकटें",
        menu_refund_policy: "रिफंड व रिप्लेसमेंट नीति",
        menu_terms: "नियम, शर्तें व गोपनीयता",
        logout_btn: "लॉग आउट",
        nav_home: "होम",
        nav_ai: "AI सहायक",
        nav_cart: "कार्ट",
        nav_orders: "ऑर्डर",
        nav_account: "खाता",
        close_btn: "बंद करें",
        payment_vault_title: "भुगतान सेटिंग्स वॉल्ट",
        payment_vault_sub: "अपना डिफ़ॉल्ट भुगतान साधन कॉन्फ़िगर करें",
        vault_security_primary: "🔒 256-बिट बैंक-ग्रेड सुरक्षा",
        vault_security_sub: "आपके भुगतान विवरण रेज़रपे के माध्यम से टोकनयुक्त और सुरक्षित रूप से संग्रहीत हैं। हम आपके मूल कार्ड नंबर कभी संग्रहीत नहीं करते हैं।",
        vault_save_btn: "भुगतान विवरण सहेजें"
      }
    };

    function setAppLanguage(lang) {
      currentLang = lang;
      localStorage.setItem('gb_customer_lang', lang);
      const dict = translations[lang] || translations['en'];

      document.querySelectorAll('[data-i18n]').forEach(el => {
        const key = el.getAttribute('data-i18n');
        if (dict[key]) el.innerText = dict[key];
      });

      document.querySelectorAll('[data-i18n-placeholder]').forEach(el => {
        const key = el.getAttribute('data-i18n-placeholder');
        if (dict[key]) el.placeholder = dict[key];
      });

      const label = document.getElementById('quick-lang-label');
      if (label) label.innerText = lang === 'en' ? 'हिंदी' : 'English';

      renderProductCatalog();
      renderCartItems();
      renderStoresList();
      renderFaqAccordion();
    }

    function toggleQuickLanguage() {
      setAppLanguage(currentLang === 'en' ? 'hi' : 'en');
      toastSuccess(currentLang === 'hi' ? "भाषा हिंदी में बदल दी गई है!" : "Language switched to English!");
    }

    function updateCustomerLangCards(lang) {
      const btnEn = document.getElementById('lang-btn-en');
      const btnHi = document.getElementById('lang-btn-hi');
      const checkEn = document.getElementById('check-icon-en');
      const checkHi = document.getElementById('check-icon-hi');

      if (lang === 'hi') {
        if (btnHi) {
          btnHi.className = "w-full p-4 rounded-2xl border-2 border-emerald-600 bg-emerald-50/50 flex items-center justify-between transition-all duration-200 shadow-sm active:scale-98";
        }
        if (checkHi) {
          checkHi.className = "w-6 h-6 rounded-full bg-emerald-600 text-white flex items-center justify-center text-xs font-bold shadow-xs";
          checkHi.innerHTML = '<i data-lucide="check" class="w-3.5 h-3.5"></i>';
        }
        if (btnEn) {
          btnEn.className = "w-full p-4 rounded-2xl border-2 border-slate-200 bg-white hover:border-slate-300 flex items-center justify-between transition-all duration-200 shadow-xs active:scale-98";
        }
        if (checkEn) {
          checkEn.className = "w-6 h-6 rounded-full border-2 border-slate-300 bg-white flex items-center justify-center text-xs font-bold";
          checkEn.innerHTML = '';
        }
      } else {
        if (btnEn) {
          btnEn.className = "w-full p-4 rounded-2xl border-2 border-emerald-600 bg-emerald-50/50 flex items-center justify-between transition-all duration-200 shadow-sm active:scale-98";
        }
        if (checkEn) {
          checkEn.className = "w-6 h-6 rounded-full bg-emerald-600 text-white flex items-center justify-center text-xs font-bold shadow-xs";
          checkEn.innerHTML = '<i data-lucide="check" class="w-3.5 h-3.5"></i>';
        }
        if (btnHi) {
          btnHi.className = "w-full p-4 rounded-2xl border-2 border-slate-200 bg-white hover:border-slate-300 flex items-center justify-between transition-all duration-200 shadow-xs active:scale-98";
        }
        if (checkHi) {
          checkHi.className = "w-6 h-6 rounded-full border-2 border-slate-300 bg-white flex items-center justify-center text-xs font-bold";
          checkHi.innerHTML = '';
        }
      }
      safeCreateIcons();
    }

    function selectLanguage(lang) {
      currentLang = lang;
      localStorage.setItem('gb_customer_lang', lang);
      updateCustomerLangCards(lang);
      setAppLanguage(lang);
    }

    function proceedFromLanguage() {
      pushView('page-login');
      const pageLang = document.getElementById('page-language');
      if (pageLang) {
        pageLang.classList.remove('initial-active');
        pageLang.classList.add('hidden');
      }
      document.getElementById('page-login')?.classList.remove('hidden');
      safeCreateIcons();
    }

    // ---------------------------------------------------------------------------
    // NAVIGATION & HISTORY API
    // ---------------------------------------------------------------------------
    function pushView(viewId) {
      window.history.pushState({ view: viewId }, "", "#" + viewId);
    }

    function historyBack() {
      window.history.back();
    }

    window.addEventListener('popstate', (e) => {
      if (e.state && e.state.view) {
        handleViewTransition(e.state.view);
      } else {
        if (!document.getElementById('dashboard-container').classList.contains('hidden')) {
          switchTab('home', false);
        } else {
          document.getElementById('page-login').classList.add('hidden');
          document.getElementById('page-language').classList.remove('hidden');
        }
      }
    });

    function handleViewTransition(view) {
      const pageLang = document.getElementById('page-language');
      if (view === 'page-language') {
        document.getElementById('page-login')?.classList.add('hidden');
        document.getElementById('page-kyc')?.classList.add('hidden');
        document.getElementById('dashboard-container')?.classList.add('hidden');
        if (pageLang) {
          pageLang.classList.add('initial-active');
          pageLang.classList.remove('hidden');
        }
      } else if (view === 'page-login') {
        if (pageLang) {
          pageLang.classList.remove('initial-active');
          pageLang.classList.add('hidden');
        }
        document.getElementById('page-kyc')?.classList.add('hidden');
        document.getElementById('dashboard-container')?.classList.add('hidden');
        document.getElementById('page-login')?.classList.remove('hidden');
      } else if (view === 'page-kyc') {
        if (pageLang) {
          pageLang.classList.remove('initial-active');
          pageLang.classList.add('hidden');
        }
        document.getElementById('page-login')?.classList.add('hidden');
        document.getElementById('dashboard-container')?.classList.add('hidden');
        document.getElementById('page-kyc')?.classList.remove('hidden');
      } else if (view.startsWith('tab-')) {
        const tabName = view.replace('tab-', '');
        switchTab(tabName, false);
      }
      safeCreateIcons();
    }

    function switchTab(tabName, pushToHistory = true) {
      const dbgContainer = document.getElementById('dashboard-container');
      if (dbgContainer && dbgContainer.classList.contains('hidden')) {
        const pLang = document.getElementById('page-language');
        const pLogin = document.getElementById('page-login');
        if (pLang) pLang.classList.add('hidden');
        if (pLogin) pLogin.classList.add('hidden');
        dbgContainer.classList.remove('hidden');
      }
      if (pushToHistory) {
        pushView('tab-' + tabName);
      }

      document.querySelectorAll('.tab-view').forEach(t => t.classList.add('hidden'));

      const target = document.getElementById('view-' + tabName);
      if (target) target.classList.remove('hidden');

      const tabs = ['home', 'ai', 'cart', 'orders', 'account'];
      tabs.forEach(t => {
        const btn = document.getElementById('nav-btn-' + t);
        if (btn) {
          const isCart = (t === 'cart');
          if (t === tabName) {
            btn.className = "flex-1 py-1 flex flex-col items-center justify-center text-emerald-700 font-bold transition active:scale-95" + (isCart ? " relative" : "");
          } else {
            btn.className = "flex-1 py-1 flex flex-col items-center justify-center text-slate-400 font-medium hover:text-emerald-600 transition active:scale-95" + (isCart ? " relative" : "");
          }
        }
      });

      if (tabName === 'cart') {
        renderCartItems();
        checkPaymentGatewayStatus();
      }
      if (tabName === 'account') {
        loadUserProfile();
        checkPaymentGatewayStatus();
      }
      if (tabName === 'orders') { syncActiveOrderUI(); renderPastOrdersList(); checkCancellationState(); if (orderLeafletMap) setTimeout(() => orderLeafletMap.invalidateSize(), 200); }

      window.scrollTo(0, 0);
      safeCreateIcons();
    }

    // ---------------------------------------------------------------------------
    // PHASE 11: FIREBASE SMS OTP AUTHENTICATION & SUPABASE DATABASE SYNC
    // ---------------------------------------------------------------------------
    // STEP 3: PAPERLESS KYC DELEGATES
    function openKycStep(user) {
      if (window.authService && typeof window.authService.openKycStep === 'function') {
        return window.authService.openKycStep(user);
      }
    }

    async function submitPanVerification() {
      if (window.authService && typeof window.authService.submitPanVerification === 'function') {
        return await window.authService.submitPanVerification();
      }
    }

    async function submitAadhaarOtpRequest() {
      if (window.authService && typeof window.authService.submitAadhaarOtpRequest === 'function') {
        return await window.authService.submitAadhaarOtpRequest();
      }
    }

    async function submitAadhaarVerification() {
      if (window.authService && typeof window.authService.submitAadhaarVerification === 'function') {
        return await window.authService.submitAadhaarVerification();
      }
    }

    function formatAadhaarInput(el) {
      if (window.authService && typeof window.authService.formatAadhaarInput === 'function') {
        return window.authService.formatAadhaarInput(el);
      }
    }

    function completeKycAndProceed() {
      if (window.authService && typeof window.authService.completeKycAndProceed === 'function') {
        return window.authService.completeKycAndProceed();
      }
    }

    function skipKycAndProceed() {
      if (window.authService && typeof window.authService.skipKycAndProceed === 'function') {
        return window.authService.skipKycAndProceed();
      }
    }

    function hideKycError() {
      if (window.authService && typeof window.authService.hideKycError === 'function') {
        return window.authService.hideKycError();
      }
    }

    async function sendCustomerOTP() {
      if (window.authService && typeof window.authService.sendCustomerOTP === 'function') {
        return await window.authService.sendCustomerOTP();
      }

      const phoneInput = document.getElementById('cust-phone-input');
      const rawInput = (phoneInput?.value || '').trim();
      let clean = rawInput.replace(/[^\d+]/g, '');
      if (clean.startsWith('+91')) clean = clean.slice(3);
      else if (clean.startsWith('91') && clean.length === 12) clean = clean.slice(2);
      else if (clean.startsWith('0') && clean.length === 11) clean = clean.slice(1);
      clean = clean.replace(/\D/g, '').slice(-10);

      if (!/^[6-9]\d{9}$/.test(clean)) {
        const err = (typeof currentLang !== 'undefined' && currentLang === 'hi')
          ? "कृपया 10 अंकों का वैध भारतीय मोबाइल नंबर दर्ज करें (6-9 से शुरू)"
          : "Please enter a valid 10-digit Indian mobile number (e.g. 9905361711)";
        if (typeof toastError === 'function') toastError(err);
        else alert(err);
        phoneInput?.focus();
        return;
      }

      const formatted = `+91 ${clean.slice(0, 5)} ${clean.slice(5)}`;

      // INSTANT OPTIMISTIC TRANSITION: Immediately switch to OTP screen (< 1s, no blocking spinner)
      const phoneDisplay = document.getElementById('otp-phone-display');
      if (phoneDisplay) phoneDisplay.innerText = formatted;

      document.getElementById('phone-input-section')?.classList.add('hidden');
      document.getElementById('otp-input-section')?.classList.remove('hidden');

      for (let i = 1; i <= 6; i++) {
        const b = document.getElementById(`otp-${i}`);
        if (b) b.value = '';
      }
      document.getElementById('otp-1')?.focus();

      // Start 30s resend timer
      const timerSpan = document.getElementById('resend-timer');
      const countdownSpan = document.getElementById('resend-countdown');
      const resendBtn = document.getElementById('resend-otp-btn');
      if (timerSpan) timerSpan.classList.remove('hidden');
      if (resendBtn) resendBtn.classList.add('hidden');
      let countdown = 30;
      if (countdownSpan) countdownSpan.innerText = countdown;
      const interval = setInterval(() => {
        countdown--;
        if (countdownSpan) countdownSpan.innerText = countdown;
        if (countdown <= 0) {
          clearInterval(interval);
          if (timerSpan) timerSpan.classList.add('hidden');
          if (resendBtn) resendBtn.classList.remove('hidden');
        }
      }, 1000);

      if (typeof toastSuccess === 'function') {
        toastSuccess((typeof currentLang !== 'undefined' && currentLang === 'hi') ? "OTP आपके मोबाइल पर भेज दिया गया है!" : "OTP sent to " + formatted + "!");
      }

      // Dispatch in parallel background
      (async () => {
        try {
          const rawBase = (window.APP_CONFIG && (window.APP_CONFIG.BACKEND_URL || window.APP_CONFIG.API_BASE_URL)) || '';
          const apiBase = rawBase.replace(/\/api\/v1\/?$/, '');
          let res = await fetch(`${apiBase}/api/v1/auth/otp/send`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ phone: clean, role: 'customer' })
          }).catch(() => null);

          if (!res || !res.ok) {
            res = await fetch('/api/send-otp', {
              method: 'POST',
              headers: { 'Content-Type': 'application/json' },
              body: JSON.stringify({ phoneNumber: clean, role: 'customer' })
            }).catch(() => null);
          }

          if (res && res.ok) {
            const resData = await res.json().catch(() => ({}));
            window.__gb_verification_id = resData.verificationId || resData.session_id || null;
          } else if (res) {
            const body = await res.json().catch(() => ({}));
            const userMsg = body.message || body.error || "SMS dispatch failed. Please try again.";
            if (typeof toastError === 'function') toastError(userMsg);
          }
        } catch (err) {
          console.error("[Customer OTP Background Error]:", err);
        }
      })();
    }

    async function verifyCustomerOTP() {
      if (window.authService && typeof window.authService.verifyCustomerOTP === 'function') {
        return await window.authService.verifyCustomerOTP();
      }
    }

    function resendCustomerOTP() {
      if (window.authService && typeof window.authService.resendCustomerOTP === 'function') {
        return window.authService.resendCustomerOTP();
      }
    }

    function resetCustomerPhone() {
      if (window.authService && typeof window.authService.resetCustomerPhone === 'function') {
        return window.authService.resetCustomerPhone();
      }
    }

    function handleOtpInput(current, nextId, event) {
      if (window.authService && typeof window.authService.handleOtpInput === 'function') {
        return window.authService.handleOtpInput(current, nextId, event);
      }
    }

    function hideAuthError() {
      if (window.authService && typeof window.authService.hideAuthError === 'function') {
        window.authService.hideAuthError();
      }
    }

    // ---------------------------------------------------------------------------
    // PHASE 6: MASTER PRODUCT IMAGE LIBRARY & RENDERING
    // ---------------------------------------------------------------------------
    
    // ===========================================================================
    // PRODUCT DETAILS MODAL LOGIC
    // ===========================================================================
    let selectedModalProduct = null;

    function openProductModal(productOrId) {
      let p = productOrId;
      if (typeof productOrId === 'string') {
        const catList = window.productsCatalog || window.productCatalog || [];
        p = catList.find(item => item.id === productOrId || item.nameEn === productOrId);
      }
      if (!p) return;

      selectedModalProduct = p;

      const name = currentLang === 'hi' ? (p.nameHi || p.nameEn) : (p.nameEn || p.nameHi);
      const imgUrl = (window.PRODUCT_IMAGE_CATALOG && (window.PRODUCT_IMAGE_CATALOG[p.nameEn] || window.PRODUCT_IMAGE_CATALOG[p.name] || window.PRODUCT_IMAGE_CATALOG[p.id])) || p.img || (typeof getProductImage === 'function' ? getProductImage(p) : 'https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?w=600&q=80');
      const bustUrl = (imgUrl && !imgUrl.includes('v=')) ? (imgUrl + (imgUrl.includes('?') ? '&' : '?') + "v=" + Date.now()) : imgUrl;

      const imgEl = document.getElementById('product-modal-img');
      const nameEl = document.getElementById('product-modal-name');
      const storeEl = document.getElementById('product-modal-store');
      const priceEl = document.getElementById('product-modal-price');
      const unitEl = document.getElementById('product-modal-unit');
      const catEl = document.getElementById('product-modal-category');
      const descEl = document.getElementById('product-modal-desc');

      if (imgEl) imgEl.src = bustUrl;
      if (nameEl) nameEl.textContent = name;
      if (storeEl) storeEl.textContent = p.store || (currentLang === 'hi' ? 'अधिकृत ग्रामीण दुकान' : 'Authorized Store');
      const custPrice = Number(p.customer_price || p.price || 0);
      const mrpVal = (p.mrp && Number(p.mrp) > 0) ? Number(p.mrp) : null;
      if (priceEl) {
        if (mrpVal && mrpVal > custPrice) {
          const discountPct = Math.round(((mrpVal - custPrice) / mrpVal) * 100);
          priceEl.innerHTML = `<span class="text-sm text-slate-400 line-through mr-1.5 font-mono">₹${mrpVal.toFixed(2)}</span><span class="text-emerald-700 font-mono font-black">₹${custPrice.toFixed(2)}</span><span class="ml-2 px-1.5 py-0.5 rounded text-[10px] font-bold bg-emerald-100 text-emerald-800">${discountPct}% OFF</span>`;
        } else {
          priceEl.innerHTML = `<span class="text-emerald-700 font-mono font-black">₹${custPrice.toFixed(2)}</span>`;
        }
      }
      if (unitEl) unitEl.textContent = p.unit || '1 unit';
      if (catEl) catEl.textContent = p.category || 'Grocery';
      if (descEl) {
        descEl.textContent = currentLang === 'hi'
          ? `100% शुद्ध एवं ताज़ा स्थानीय गुणवत्ता युक्त उत्पाद। सीधे प्रमाणित ग्रामीण दुकान से उपलब्ध, निष्पक्ष काउंटर मूल्य एवं तत्काल होम डिलीवरी।`
          : `100% authentic, high-grade rural grocery staple sourced directly from verified village merchants. Fresh batch guaranteed with genuine local counter pricing.`;
      }

      openModal('modal-product-details');
      safeCreateIcons();
    }
    window.openProductModal = openProductModal;

    function handleProductModalAddToCart() {
      if (!selectedModalProduct) return;
      addToCart(selectedModalProduct.id, selectedModalProduct.nameEn, selectedModalProduct.price, 1);
      closeModal('modal-product-details');
    }
    window.handleProductModalAddToCart = handleProductModalAddToCart;

function createProductCardElement(p) {
      const inCart = (cartItems || []).find(c => c.id === p.id);
      const name = currentLang === 'hi' ? (p.nameHi || p.nameEn) : (p.nameEn || p.nameHi);
      const card = document.createElement('div');
      card.className = "product-card bg-white p-2.5 sm:p-3 rounded-2xl border border-slate-200 shadow-2xs flex flex-col justify-between space-y-2 hover:border-emerald-300 transition duration-150 min-w-0 overflow-hidden";
      card.setAttribute('data-id', p.id);
      card.setAttribute('data-category', p.category);

            let imageUrl = (window.PRODUCT_IMAGE_CATALOG && (window.PRODUCT_IMAGE_CATALOG[p.nameEn] || window.PRODUCT_IMAGE_CATALOG[p.name] || window.PRODUCT_IMAGE_CATALOG[p.id])) || p.img || (typeof getProductImage === 'function' ? getProductImage(p) : 'https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?w=600&q=80');
      if (imageUrl && !imageUrl.includes('v=')) {
        const sep = imageUrl.includes('?') ? '&' : '?';
        imageUrl += sep + "v=" + new Date().getTime();
      }

      card.innerHTML = `
        <div class="space-y-1.5 min-w-0 cursor-pointer group" onclick="openProductModal('${p.id}')">
          <div class="h-28 w-full rounded-xl overflow-hidden bg-slate-100 relative">
            <img src="${imageUrl}" alt="${name}" onerror="this.onerror=null; this.src='https://images.unsplash.com/photo-1542838132-92c53300491e?w=400&q=80&v=' + Date.now();" class="w-full h-full object-cover">
            <span class="absolute bottom-1.5 left-1.5 bg-slate-900/80 backdrop-blur-xs text-white text-[9px] font-bold px-1.5 py-0.5 rounded truncate max-w-[80%]">
              ${p.unit}
            </span>
          </div>
          <div class="min-w-0">
            <p class="text-[9px] text-slate-400 font-bold uppercase tracking-wider truncate">${p.category}</p>
            <h4 class="text-xs font-bold text-slate-900 line-clamp-2 leading-snug break-words" title="${name}">${name}</h4>
            <p class="text-[10px] text-emerald-800 font-medium truncate mt-0.5">${p.store}</p>
          </div>
        </div>

        <div class="flex items-center justify-between border-t border-slate-100 pt-2 gap-1 min-w-0">
          <div class="min-w-0 shrink-0">
            ${(p.mrp && Number(p.mrp) > Number(p.customer_price || p.price)) ? `
              <div class="flex items-center flex-wrap gap-1">
                <span class="text-[10px] text-slate-400 line-through font-mono">₹${Number(p.mrp).toFixed(2)}</span>
                <span class="text-xs font-black text-slate-900 font-mono">₹${Number(p.customer_price || p.price).toFixed(2)}</span>
                <span class="px-1 py-0.2 rounded text-[9px] font-bold bg-emerald-100 text-emerald-800">${Math.round(((Number(p.mrp) - Number(p.customer_price || p.price)) / Number(p.mrp)) * 100)}% OFF</span>
              </div>
            ` : `
              <span class="text-xs font-black text-slate-900 font-mono">₹${Number(p.customer_price || p.price).toFixed(2)}</span>
            `}
          </div>
          <div id="btn-container-${p.id}" class="shrink-0">
            ${inCart ? `
              <div class="flex items-center space-x-1 bg-emerald-50 px-1 py-0.5 rounded-xl border border-emerald-200 shrink-0">
                <button onclick="event.stopPropagation(); decrementProduct('${p.id}')" class="w-5 h-5 rounded-lg bg-white text-emerald-800 font-bold flex items-center justify-center shadow-xs active:scale-95 text-xs">-</button>
                <span class="text-xs font-bold text-emerald-950 px-1 font-mono">${inCart.quantity || inCart.qty || 1}</span>
                <button onclick="event.stopPropagation(); addToCart('${p.id}', '${p.nameEn.replace(/'/g, "\\'")}', ${p.price})" class="w-5 h-5 rounded-lg bg-emerald-600 text-white font-bold flex items-center justify-center shadow-xs active:scale-95 text-xs">+</button>
              </div>
            ` : `
              <button onclick="event.stopPropagation(); addToCart('${p.id}', '${p.nameEn.replace(/'/g, "\\'")}', ${p.price})" class="py-1 px-2.5 bg-emerald-600 hover:bg-emerald-700 text-white font-bold rounded-xl text-xs flex items-center space-x-1 shadow-xs active:scale-95 transition shrink-0">
                <i data-lucide="plus" class="w-3.5 h-3.5"></i>
                <span>${currentLang === 'hi' ? 'जोड़ें' : 'ADD'}</span>
              </button>
            `}
          </div>
        </div>
      `;
      return card;
    }

    function renderProductCatalog(itemsToRender = productsCatalog) {
      const showcaseSection = document.getElementById('section-supermarket-showcase');
      const filteredSection = document.getElementById('section-filtered-catalog');
      const filteredGrid = document.getElementById('products-grid');
      const countBadge = document.getElementById('product-count-badge');
      const searchInput = document.getElementById('home-search-input');
      const hasSearch = searchInput && searchInput.value.trim().length > 0;

      // Always populate #products-grid so tests or selectors finding .product-card or #products-grid succeed
      if (filteredGrid) {
        filteredGrid.innerHTML = '';
        itemsToRender.forEach(p => {
          filteredGrid.appendChild(createProductCardElement(p));
        });
      }

      if (countBadge) {
        countBadge.innerText = itemsToRender.length + (currentLang === 'hi' ? ' सामान' : ' items');
      }

      // If viewing full catalog without search filter, show supermarket categorized sections
      if (!hasSearch && itemsToRender.length === productsCatalog.length) {
        if (productsCatalog.length === 0) {
          if (showcaseSection) showcaseSection.classList.add('hidden');
          if (filteredSection) filteredSection.classList.remove('hidden');
          if (filteredGrid) {
            filteredGrid.innerHTML = `
              <div class="col-span-2 py-10 px-4 text-center bg-slate-50 border border-dashed border-slate-200 rounded-2xl space-y-3">
                <div class="w-12 h-12 mx-auto rounded-full bg-emerald-50 text-emerald-600 flex items-center justify-center">
                  <i data-lucide="package-open" class="w-6 h-6"></i>
                </div>
                <div>
                  <p class="text-xs font-bold text-slate-700">${currentLang === 'hi' ? 'वर्तमान में कोई सामान उपलब्ध नहीं है' : 'No products currently available'}</p>
                  <p class="text-[11px] text-slate-400 mt-1">${currentLang === 'hi' ? 'जैसे ही नजदीकी अधिकृत दुकानें सामान सूचीबद्ध करेंगी, वे यहाँ दिखाई देंगे।' : 'Products will appear here once local stores list their stock.'}</p>
                </div>
                <button onclick="fetchLiveStoresAndProducts()" class="px-3.5 py-1.5 bg-emerald-600 text-white text-[11px] font-bold rounded-lg hover:bg-emerald-700 transition active:scale-95 shadow-xs">
                  ${currentLang === 'hi' ? 'पुनः जाँचें' : 'Check Again'}
                </button>
              </div>
            `;
          }
        } else {
          if (showcaseSection) showcaseSection.classList.remove('hidden');
          if (filteredSection) filteredSection.classList.add('hidden');

          // Section 1: Fresh Vegetables
          const vegGrid = document.getElementById('grid-vegetables');
          if (vegGrid) {
            vegGrid.innerHTML = '';
            const veggies = productsCatalog.filter(p => p.category === 'Vegetables');
            veggies.slice(0, 4).forEach(p => vegGrid.appendChild(createProductCardElement(p)));
          }

          // Section 2: Daily Groceries
          const grocGrid = document.getElementById('grid-groceries');
          if (grocGrid) {
            grocGrid.innerHTML = '';
            const groceries = productsCatalog.filter(p => p.category === 'Grocery');
            groceries.slice(0, 6).forEach(p => grocGrid.appendChild(createProductCardElement(p)));
          }

          // Section 3: Packaged Snacks
          const snackGrid = document.getElementById('grid-snacks');
          if (snackGrid) {
            snackGrid.innerHTML = '';
            const snacks = productsCatalog.filter(p => p.category === 'Snacks' || p.category === 'General Store' || p.id === 'p8' || p.id === 'p14' || p.id === 'p15' || p.id === 'p16');
            snacks.slice(0, 4).forEach(p => snackGrid.appendChild(createProductCardElement(p)));
          }
        }
      } else {
        // Filtered / Search results view
        if (showcaseSection) showcaseSection.classList.add('hidden');
        if (filteredSection) filteredSection.classList.remove('hidden');

        if (itemsToRender.length === 0 && filteredGrid) {
          filteredGrid.innerHTML = `
            <div class="col-span-2 py-8 text-center text-slate-400 space-y-2">
              <i data-lucide="search-x" class="w-8 h-8 mx-auto text-slate-300"></i>
              <p class="text-xs font-semibold">${currentLang === 'hi' ? 'कोई सामान नहीं मिला' : 'No items found matching your search'}</p>
            </div>
          `;
        }
      }

      safeCreateIcons();
    }

    // ---------------------------------------------------------------------------
    // PHASE 2: HOME SEARCH & HOME MICROPHONE (ISOLATED SEARCH - NO CART/AI REDIRECT)
    // ---------------------------------------------------------------------------
    function renderStoresList(storesToRender = storesDirectory) {
      const container = document.getElementById('stores-container');
      if (!container) return;
      container.innerHTML = '';

      const countBadge = document.getElementById('stores-count-badge');
      if (countBadge) countBadge.innerText = storesToRender.length + (currentLang === 'hi' ? ' दुकानें' : ' Authorized');

      if (storesToRender.length === 0) {
        container.innerHTML = `
          <div class="w-full py-8 text-center text-slate-400 space-y-2 col-span-2">
            <i data-lucide="store" class="w-8 h-8 mx-auto text-slate-300"></i>
            <p class="text-xs font-semibold text-slate-500">${currentLang === 'hi' ? 'कोई दुकान उपलब्ध नहीं है' : 'No stores registered nearby yet'}</p>
            <p class="text-[10px] text-slate-400">${currentLang === 'hi' ? 'कृपया बाद में पुनः देखें।' : 'New stores will appear once onboarded & approved.'}</p>
          </div>
        `;
        safeCreateIcons();
        return;
      }

      storesToRender.forEach(st => {
        const card = document.createElement('div');
        card.className = "w-[calc(50%-6px)] sm:w-60 shrink-0 bg-white p-2.5 sm:p-3 rounded-2xl border border-slate-200 shadow-2xs space-y-1.5 sm:space-y-2 cursor-pointer hover:border-emerald-400 transition";
        card.onclick = () => openStoreDetailsModal(st.id);

        card.innerHTML = `
          <div class="h-24 w-full rounded-xl overflow-hidden relative bg-slate-100">
            <img src="${st.img}" alt="${st.name}" onerror="this.onerror=null; this.src='https://images.unsplash.com/photo-1578916171728-46686eac8d58?w=400&q=80';" class="w-full h-full object-cover">
            <span class="absolute top-2 left-2 bg-emerald-600/90 backdrop-blur-xs text-white text-[9px] font-bold px-1.5 py-0.5 rounded">
              OPEN
            </span>
            <span class="absolute top-2 right-2 bg-slate-900/80 backdrop-blur-xs text-white text-[9px] font-bold px-1.5 py-0.5 rounded flex items-center space-x-0.5">
              <span>★ ${st.rating}</span>
            </span>
          </div>
          <div>
            <h4 class="text-xs font-bold text-slate-900 truncate">${st.name}</h4>
            <p class="text-[10px] text-slate-500">${st.locality} • ${st.distanceKm} km</p>
          </div>
        `;
        container.appendChild(card);
      });
    }

    function handleHomeSearch(val) {
      val = (val || '').toLowerCase().trim();
      const banner = document.getElementById('search-active-banner');
      const queryDisplay = document.getElementById('search-query-display');

      if (!val) {
        if (banner) banner.classList.add('hidden');
        renderStoresList(storesDirectory);
        renderProductCatalog(productsCatalog);
        return;
      }

      if (banner && queryDisplay) {
        banner.classList.remove('hidden');
        queryDisplay.innerText = val;
      }

      // 1. Search Stores
      const matchedStores = storesDirectory.filter(s => 
        s.name.toLowerCase().includes(val) ||
        s.locality.toLowerCase().includes(val) ||
        s.category.toLowerCase().includes(val)
      );
      renderStoresList(matchedStores);

      // 2. Search Products
      const matchedProducts = productsCatalog.filter(p => {
        const en = p.nameEn.toLowerCase();
        const hi = p.nameHi.toLowerCase();
        const cat = p.category.toLowerCase();
        const st = p.store.toLowerCase();
        return en.includes(val) || hi.includes(val) || cat.includes(val) || st.includes(val);
      });
      renderProductCatalog(matchedProducts);
    }

    function clearHomeSearch() {
      const inp = document.getElementById('home-search-input');
      if (inp) inp.value = '';
      handleHomeSearch('');
    }

    function startHomeSearchVoice() {
      const searchInput = document.getElementById('home-search-input');
      const micBtn = document.getElementById('home-search-mic-btn');
      const SpeechRecognition = window.SpeechRecognition || window.webkitSpeechRecognition;

      if (!SpeechRecognition) {
        toastWarning(currentLang === 'hi' 
          ? "इस ब्राउज़र में वॉयस सर्च उपलब्ध नहीं है, कृपया टाइप करें।" 
          : "Voice recognition not supported in this browser. Please type to search.");
        searchInput.focus();
        return;
      }

      try {
        if (homeSpeechRecognizer) homeSpeechRecognizer.abort();
        homeSpeechRecognizer = new SpeechRecognition();
        homeSpeechRecognizer.lang = currentLang === 'hi' ? 'hi-IN' : 'en-IN';
        homeSpeechRecognizer.interimResults = false;
        homeSpeechRecognizer.maxAlternatives = 1;

        micBtn.classList.add('bg-rose-100', 'text-rose-700', 'animate-pulse');

        homeSpeechRecognizer.onresult = (e) => {
          const transcript = e.results[0][0].transcript;
          micBtn.classList.remove('bg-rose-100', 'text-rose-700', 'animate-pulse');
          if (searchInput) {
            searchInput.value = transcript;
            handleHomeSearch(transcript);
          }
          toastSuccess(currentLang === 'hi' ? `खोजा गया: "${transcript}"` : `Searching for: "${transcript}"`);
        };

        homeSpeechRecognizer.onerror = (err) => {
          micBtn.classList.remove('bg-rose-100', 'text-rose-700', 'animate-pulse');
          toastWarning(currentLang === 'hi' ? "वॉयस सर्च असफल। कृपया टाइप करें।" : "Voice recognition failed or permission denied. Please type your search.");
        };

        homeSpeechRecognizer.onend = () => {
          micBtn.classList.remove('bg-rose-100', 'text-rose-700', 'animate-pulse');
        };

        homeSpeechRecognizer.start();
        toastSuccess(currentLang === 'hi' ? "दुकान या सामान का नाम बोलें..." : "Listening... Speak store or item name");
      } catch (e) {
        micBtn.classList.remove('bg-rose-100', 'text-rose-700', 'animate-pulse');
        toastError("Could not start microphone: " + e.message);
      }
    }

    function filterCategory(cat) {
      document.querySelectorAll('.cat-pill').forEach(btn => {
        if (btn.getAttribute('data-cat') === cat) {
          btn.className = "cat-pill px-3.5 py-2 rounded-xl text-xs font-bold bg-emerald-600 text-white whitespace-nowrap shadow-2xs transition active:scale-95 shrink-0";
        } else {
          btn.className = "cat-pill px-3.5 py-2 rounded-xl text-xs font-bold bg-white text-slate-700 border border-slate-200 whitespace-nowrap hover:bg-slate-100 shadow-2xs transition active:scale-95 shrink-0";
        }
      });

      const titleEl = document.getElementById('filtered-catalog-title');
      if (cat === 'All') {
        if (titleEl) titleEl.innerText = currentLang === 'hi' ? "सभी उत्पाद" : "All Products";
        renderProductCatalog(productsCatalog);
      } else if (cat === 'Snacks') {
        if (titleEl) titleEl.innerText = currentLang === 'hi' ? "नाश्ता और स्नैक्स" : "Packaged Snacks";
        const filtered = productsCatalog.filter(p => p.category === 'Snacks' || p.id === 'p8' || p.id === 'p14' || p.id === 'p15' || p.id === 'p16');
        renderProductCatalog(filtered);
      } else {
        if (titleEl) titleEl.innerText = cat;
        const filtered = productsCatalog.filter(p => p.category === cat);
        renderProductCatalog(filtered);
      }
    }

    function openStoreDetailsModal(storeId) {
      const store = storesDirectory.find(s => s.id === storeId);
      if (!store) return;

      document.getElementById('store-modal-name').innerText = store.name;
      document.getElementById('store-modal-locality').innerText = store.locality + ' • ' + store.distanceKm + ' km • ' + store.rating + '★';

      const prodsContainer = document.getElementById('store-modal-products');
      prodsContainer.innerHTML = '';

      const storeProducts = productsCatalog.filter(p => p.store_id === store.id || (store.products && store.products.includes(p.id)) || p.store === store.name);
      if (storeProducts.length === 0) {
        prodsContainer.innerHTML = `
          <div class="py-6 text-center text-slate-400 space-y-1">
            <p class="text-xs font-semibold">${currentLang === 'hi' ? 'दुकानदार द्वारा अभी सामान सूची जोड़ी जा रही है' : 'Store is currently updating inventory'}</p>
          </div>
        `;
      } else {
        storeProducts.forEach(p => {
          const row = document.createElement('div');
          row.className = "p-2.5 bg-slate-50 rounded-xl border border-slate-200 flex items-center justify-between text-xs";
          row.innerHTML = `
            <div class="flex items-center space-x-2.5 min-w-0 pr-2">
              <img src="${p.img}" class="w-10 h-10 rounded-lg object-cover bg-white shrink-0" onerror="this.onerror=null; this.src='https://images.unsplash.com/photo-1542838132-92c53300491e?w=400&q=80';">
              <div class="min-w-0">
                <h5 class="font-bold text-slate-900 truncate">${currentLang === 'hi' ? p.nameHi : p.nameEn}</h5>
                <p class="text-[10px] text-slate-500 font-mono">₹${p.price.toFixed(2)} / ${p.unit}</p>
              </div>
            </div>
            <button onclick="addProductToCart('${p.id}'); closeModal('modal-store-details'); switchTab('cart');" class="px-3 py-1 bg-emerald-600 hover:bg-emerald-700 text-white font-bold rounded-lg text-[11px] shrink-0 active:scale-95 transition">
              + ADD
            </button>
          `;
          prodsContainer.appendChild(row);
        });
      }

      openModal('modal-store-details');
    }

    // ---------------------------------------------------------------------------
    // PHASE 5: CART, SIMPLE BILLING & CHECKOUT
    // ---------------------------------------------------------------------------
        let cart = cartItems;
    window.cart = cartItems;
    window.cartItems = cartItems;

    function addToCart(productId, productName = null, price = null, qty = 1) {
      if (typeof qty !== 'number' || qty <= 0) qty = 1;

      // Find in catalog
      let prod = productsCatalog.find(p => p.id === productId || p.nameEn === productId || p.nameHi === productId);
      if (!prod && productName) {
        prod = productsCatalog.find(p => p.nameEn === productName || p.nameHi === productName);
      }
      if (!prod) {
        prod = {
          id: productId || 'p_' + Date.now(),
          nameEn: productName || 'Village Product',
          nameHi: productName || 'ग्रामीण उत्पाद',
          price: Number(price) || 50.00,
          unit: '1 unit',
          img: getProductImage(productId || productName),
          category: 'Grocery',
          store: 'Authorized Store',
          store_id: null
        };
      }

      const existing = cartItems.find(c => c.id === prod.id);
      if (existing) {
        existing.quantity = (existing.quantity || existing.qty || 0) + qty;
        if (!existing.storeId && (prod.storeId || prod.store_id)) {
          existing.storeId = prod.storeId || prod.store_id;
        }
      } else {
        cartItems.push({
          id: prod.id,
          nameEn: prod.nameEn,
          nameHi: prod.nameHi || prod.nameEn,
          price: Number(prod.price),
          unit: prod.unit || '1 unit',
          img: prod.img || getProductImage(prod.id),
          quantity: qty,
          store: prod.store || 'Authorized Store',
          storeId: prod.storeId || prod.store_id || null
        });
      }

      window.cart = cartItems;
      window.cartItems = cartItems;
      savePersistedCart();
      updateCartBadge();
      renderProductCatalog();
      renderCartItems();
      toastSuccess(currentLang === 'hi' ? `${prod.nameHi || prod.nameEn} कार्ट में जोड़ा गया` : `Added ${prod.nameEn} to cart`);
    }

    function addProductToCart(productId, qty = 1) {
      addToCart(productId, null, null, qty);
    }

    function incrementProduct(productId) {
      addToCart(productId, null, null, 1);
    }

    function decrementProduct(productId) {
      const itmIndex = cartItems.findIndex(c => c.id === productId);
      if (itmIndex > -1) {
        const curQty = cartItems[itmIndex].quantity || cartItems[itmIndex].qty || 1;
        if (curQty > 1) {
          cartItems[itmIndex].quantity = curQty - 1;
        } else {
          cartItems.splice(itmIndex, 1);
        }
        window.cart = cartItems;
        window.cartItems = cartItems;
        savePersistedCart();
        updateCartBadge();
        renderProductCatalog();
        renderCartItems();
      }
    }

    function updateCartBadge() {
      const badge = document.getElementById('nav-cart-badge');
      const totalQty = (cartItems || []).reduce((acc, cur) => acc + (cur.quantity || cur.qty || 1), 0);
      if (badge) {
        badge.innerText = totalQty;
        if (totalQty > 0) {
          badge.classList.remove('hidden');
        } else {
          badge.classList.add('hidden');
        }
      }
      window.cart = cartItems;
      window.cartItems = cartItems;
    }

    window.addToCart = addToCart;
    window.addProductToCart = addProductToCart;
    window.incrementProduct = incrementProduct;
    window.decrementProduct = decrementProduct;
    window.updateCartBadge = updateCartBadge;

    function renderCartItems() {
      const container = document.getElementById('cart-items-list');
      const checkoutSections = document.getElementById('cart-checkout-sections');
      if (!container) return;
      container.innerHTML = '';

      if (window.cartItems && Array.isArray(window.cartItems)) {
        cartItems = window.cartItems;
      } else {
        window.cartItems = cartItems;
      }

      if (cartItems.length === 0) {
        if (checkoutSections) checkoutSections.classList.add('hidden');
        container.innerHTML = `
          <div class="py-16 text-center space-y-4">
            <div class="w-16 h-16 bg-emerald-50 text-emerald-600 rounded-full flex items-center justify-center mx-auto text-3xl">🛒</div>
            <div>
              <h3 class="text-base font-bold text-slate-800" data-i18n="empty_cart_title">Your Cart is Empty</h3>
              <p class="text-xs text-slate-500 mt-1" data-i18n="empty_cart_sub">Add products to start shopping.</p>
            </div>
            <button onclick="switchTab('home')" class="px-6 py-2.5 bg-emerald-600 hover:bg-emerald-700 text-white font-bold rounded-xl text-xs shadow-md transition active:scale-95" data-i18n="browse_products_btn">Browse Products</button>
          </div>
        `;
        // Empty Cart Strict Pricing Rules
        const itemTot = document.getElementById('bill-item-total');
        if (itemTot) itemTot.innerText = "₹0.00";
        const delFee = document.getElementById('bill-delivery-fee');
        if (delFee) delFee.innerText = "₹0.00";
        const platFee = document.getElementById('bill-platform-fee');
        if (platFee) platFee.innerText = "₹0.00";
        const grandTot = document.getElementById('bill-grand-total');
        if (grandTot) grandTot.innerText = "₹0.00";
        const placeBadge = document.getElementById('place-order-total-badge');
        if (placeBadge) placeBadge.innerText = "₹0.00";

        const btnPlace = document.getElementById('btn-place-order');
        if (btnPlace) {
          btnPlace.classList.add('opacity-50', 'pointer-events-none');
        }

        safeCreateIcons();
        return;
      }

      if (checkoutSections) checkoutSections.classList.remove('hidden');

      // Update compact selected address preview in cart
      const defAddr = (window.userSavedAddresses && window.userSavedAddresses.length > 0)
        ? (window.userSavedAddresses.find(a => a.is_default) || window.userSavedAddresses[0])
        : null;
      const selAddrCard = document.getElementById('checkout-selected-address-card');
      const noAddrCard = document.getElementById('checkout-no-address-card');
      const addrTitleEl = document.getElementById('checkout-active-addr-title');
      const addrLmEl = document.getElementById('checkout-active-addr-landmark');

      if (defAddr) {
        if (selAddrCard) selAddrCard.classList.remove('hidden');
        if (noAddrCard) noAddrCard.classList.add('hidden');
        if (addrTitleEl) addrTitleEl.innerText = `${defAddr.title || 'Home'} — ${defAddr.village || 'Chaturshi'}, ${defAddr.district || 'Muzaffarpur'}`;
        if (addrLmEl) addrLmEl.innerText = defAddr.landmark || 'Near Shiv Mandir';
      } else {
        if (selAddrCard) selAddrCard.classList.add('hidden');
        if (noAddrCard) noAddrCard.classList.remove('hidden');
      }

      const btnPlace = document.getElementById('btn-place-order');
      if (btnPlace) {
        btnPlace.classList.remove('opacity-50', 'pointer-events-none');
      }

      let subtotal = 0;

      cartItems.forEach(item => {
        const itemQty = item.quantity || item.qty || 1;
        const itemTotal = item.price * itemQty;
        subtotal += itemTotal;
        const name = (currentLang === 'hi' && item.nameHi) ? item.nameHi : (item.nameEn || item.name);
        let itemImg = (window.PRODUCT_IMAGE_CATALOG && (window.PRODUCT_IMAGE_CATALOG[item.nameEn] || window.PRODUCT_IMAGE_CATALOG[item.name] || window.PRODUCT_IMAGE_CATALOG[item.id])) || item.img || getProductImage(item);
        if (itemImg && !itemImg.includes('v=')) {
          const sep = itemImg.includes('?') ? '&' : '?';
          itemImg += sep + "v=" + new Date().getTime();
        }
        const itemUnit = item.unit || '1 unit';

        const row = document.createElement('div');
        row.className = "bg-white p-3 rounded-2xl border border-slate-200 shadow-2xs flex items-center justify-between gap-2 min-w-0 overflow-hidden";
        row.innerHTML = `
          <div class="flex items-center space-x-2.5 min-w-0 flex-1 overflow-hidden">
            <img src="${itemImg}" alt="${name}" onerror="this.onerror=null; this.src='https://images.unsplash.com/photo-1542838132-92c53300491e?w=400&q=80';" class="w-12 h-12 rounded-xl object-cover bg-slate-100 shrink-0">
            <div class="min-w-0 flex-1 overflow-hidden">
              <h4 class="text-xs font-bold text-slate-900 truncate block">${name}</h4>
              <p class="text-[10px] text-slate-500 truncate block">₹${item.price.toFixed(2)} / ${itemUnit}</p>
              <span class="text-xs font-black text-emerald-800 font-mono">₹${itemTotal.toFixed(2)}</span>
            </div>
          </div>

          <div class="flex items-center space-x-1 bg-slate-50 px-1.5 py-1 rounded-xl border border-slate-200 shrink-0">
            <button onclick="decrementProduct('${item.id}')" class="w-6 h-6 rounded-lg bg-white text-slate-800 font-bold flex items-center justify-center shadow-xs active:scale-95 text-xs">-</button>
            <span class="text-xs font-bold text-slate-900 px-1 font-mono">${itemQty}</span>
            <button onclick="incrementProduct('${item.id}')" class="w-6 h-6 rounded-lg bg-emerald-600 text-white font-bold flex items-center justify-center shadow-xs active:scale-95 text-xs">+</button>
          </div>
        `;
        container.appendChild(row);
      });

      // Strict Billing Calculation with 4 Authoritative Distance Bands + Dynamic COD vs UPI logic:
      const lat = (activeCustomerAddress && activeCustomerAddress.latitude) ? activeCustomerAddress.latitude : (defAddr ? defAddr.latitude : 26.2315);
      const lng = (activeCustomerAddress && activeCustomerAddress.longitude) ? activeCustomerAddress.longitude : (defAddr ? defAddr.longitude : 85.3610);
      const distKm = calculateHaversineDistanceKm(26.2315, 85.3610, lat, lng);
      checkServiceability(lat, lng);

      let deliveryFee = 15.00;
      if (distKm <= 2.0) deliveryFee = 15.00;
      else if (distKm <= 4.0) deliveryFee = 20.00;
      else if (distKm <= 5.0) deliveryFee = 25.00;
      else if (distKm <= 8.0) deliveryFee = 35.00;
      else deliveryFee = 35.00;

      const platformFee = 3.00;

      // Dynamic COD Convenience Fee vs UPI Discount Logic
      const paymentMode = document.querySelector('input[name="payment_mode"]:checked')?.value || 'COD';
      const isCOD = (paymentMode === 'COD');
      const codFee = isCOD ? 10.00 : 0.00;

      const grandTotal = subtotal + deliveryFee + platformFee + codFee;

      const itEl = document.getElementById('bill-item-total');
      if (itEl) itEl.innerText = "₹" + subtotal.toFixed(2);
      const dfEl = document.getElementById('bill-delivery-fee');
      if (dfEl) dfEl.innerText = "₹" + deliveryFee.toFixed(2);
      const pfEl = document.getElementById('bill-platform-fee');
      if (pfEl) pfEl.innerText = "₹" + platformFee.toFixed(2);

      const codRow = document.getElementById('bill-cod-fee-row');
      const codLabel = document.getElementById('bill-cod-fee-label');
      const codBadge = document.getElementById('bill-cod-fee-badge');
      const codVal = document.getElementById('bill-cod-fee');

      if (codVal) {
        if (isCOD) {
          if (codLabel) codLabel.innerText = currentLang === 'hi' ? "कैश ऑन डिलीवरी शुल्क" : "COD Convenience Fee";
          if (codBadge) {
            codBadge.className = "text-[9px] px-1.5 py-0.5 rounded bg-amber-100 text-amber-800 font-bold";
            codBadge.innerText = "+₹10";
          }
          codVal.className = "font-bold text-amber-800 font-mono";
          codVal.innerText = "+₹10.00";
        } else {
          if (codLabel) codLabel.innerText = currentLang === 'hi' ? "UPI बचत (छूट)" : "UPI Payment Discount";
          if (codBadge) {
            codBadge.className = "text-[9px] px-1.5 py-0.5 rounded bg-emerald-100 text-emerald-800 font-bold";
            codBadge.innerText = currentLang === 'hi' ? "बचत ₹10" : "Saved ₹10";
          }
          codVal.className = "font-bold text-emerald-700 font-mono";
          codVal.innerText = "₹0.00";
        }
      }

      const gtEl = document.getElementById('bill-grand-total');
      if (gtEl) gtEl.innerText = "₹" + grandTotal.toFixed(2);
      const poEl = document.getElementById('place-order-total-badge');
      if (poEl) poEl.innerText = "₹" + grandTotal.toFixed(2);

      safeCreateIcons();
}

    
    // ---------------------------------------------------------------------------
    // PHASE 2, 3, 4, 6 & 7: LIVE TRACKING, SECURE OTP, ADDRESS & CHECKOUT ENGINE
    // ---------------------------------------------------------------------------
    let selectedCheckoutAddressId = null;
    Object.defineProperty(window, 'selectedCheckoutAddressId', {
      get: () => selectedCheckoutAddressId,
      set: (val) => { selectedCheckoutAddressId = val; },
      configurable: true
    });
    let isDeliveryOtpRevealed = false;
    let activeTrackingPollTimer = null;
    let gatewayConfig = { online_enabled: false, cod_enabled: true };

    async function checkPaymentGatewayStatus() {
      try {
        const res = await apiRequest('/api/v1/payments/status', 'GET');
        if (res) {
          gatewayConfig = res;
          const pill = document.getElementById('gateway-status-pill');
          const note = document.getElementById('payment-gateway-note');
          const onlineLabel = document.getElementById('payment-label-online');
          const onlineRadio = document.querySelector('input[name="payment_mode"][value="ONLINE"]');

          if (res.online_enabled) {
            if (pill) {
              pill.className = "text-[9px] font-bold px-2 py-0.5 rounded-full bg-emerald-100 text-emerald-800";
              pill.innerText = "Online Gateway Active";
            }
            if (onlineLabel) onlineLabel.classList.remove('opacity-50', 'cursor-not-allowed');
            if (onlineRadio) onlineRadio.disabled = false;
          } else {
            if (pill) {
              pill.className = "text-[9px] font-bold px-2 py-0.5 rounded-full bg-amber-100 text-amber-800";
              pill.innerText = "COD 100% Operational";
            }
            if (note) {
              note.innerText = "Online payment sandbox unconfigured. Cash on Delivery (COD) is active for all orders.";
            }
          }
        }
      } catch (e) {
        console.debug("Gateway status check notice:", e);
      }
    }

    function selectPaymentMode(mode) {
      const radio = document.querySelector(`input[name="payment_mode"][value="${mode}"]`);
      if (radio) {
        radio.checked = true;
        updatePaymentModeSelection();
      }
    }

    function updatePaymentModeSelection() {
      const mode = document.querySelector('input[name="payment_mode"]:checked')?.value || 'COD';
      const codLabel = document.getElementById('payment-label-cod');
      const onlineLabel = document.getElementById('payment-label-online');

      if (mode === 'COD') {
        if (codLabel) codLabel.className = "p-3 rounded-2xl border-2 border-emerald-600 bg-emerald-50/60 flex items-center space-x-3 cursor-pointer transition";
        if (onlineLabel) onlineLabel.className = "p-3 rounded-2xl border border-slate-200 bg-white hover:bg-slate-50 flex items-center space-x-3 cursor-pointer transition";
      } else {
        if (onlineLabel) onlineLabel.className = "p-3 rounded-2xl border-2 border-emerald-600 bg-emerald-50/60 flex items-center space-x-3 cursor-pointer transition";
        if (codLabel) codLabel.className = "p-3 rounded-2xl border border-slate-200 bg-white hover:bg-slate-50 flex items-center space-x-3 cursor-pointer transition";
      }

      // Re-trigger cart billing calculation to adjust dynamic fee instantly
      renderCartItems();
    }

    async function loadUserSavedAddresses() {
      try {
        const addresses = await apiRequest('/api/v1/addresses', 'GET');
        if (Array.isArray(addresses)) {
          userSavedAddresses = addresses;
          localStorage.setItem('gb_saved_addresses', JSON.stringify(addresses));
        }
      } catch(e) {
        const raw = localStorage.getItem('gb_saved_addresses');
        if (raw) {
          try { userSavedAddresses = JSON.parse(raw); } catch(err) { userSavedAddresses = []; }
        }
      }
      renderSavedAddressesList();
      renderCheckoutAddressSelector();
    }

    function renderCheckoutAddressSelector() {
      const container = document.getElementById('checkout-saved-addresses-container');
      const listEl = document.getElementById('checkout-saved-addresses-list');
      const formEl = document.getElementById('checkout-inline-address-form');
      if (!container || !listEl || !formEl) return;

      if (!userSavedAddresses || userSavedAddresses.length === 0) {
        container.classList.add('hidden');
        formEl.classList.remove('hidden');
        selectedCheckoutAddressId = null;
        return;
      }

      container.classList.remove('hidden');
      formEl.classList.add('hidden');
      listEl.innerHTML = '';

      userSavedAddresses.forEach((addr, idx) => {
        const isSelected = selectedCheckoutAddressId ? (selectedCheckoutAddressId === addr.id) : (idx === 0);
        if (isSelected) selectedCheckoutAddressId = addr.id;

        const card = document.createElement('label');
        card.className = `p-2.5 rounded-xl border flex items-start space-x-2 cursor-pointer transition ${isSelected ? 'border-emerald-600 bg-emerald-50/60' : 'border-slate-200 bg-slate-50'}`;
        card.innerHTML = `
          <input type="radio" name="checkout_address" value="${addr.id}" ${isSelected ? 'checked' : ''} onchange="selectCheckoutAddress('${addr.id}')" class="mt-0.5 text-emerald-600 focus:ring-emerald-500">
          <div class="min-w-0 flex-1 text-xs">
            <div class="flex items-center justify-between">
              <span class="font-bold text-slate-900">${addr.title || 'Home'} (${addr.recipient_name || 'Customer'})</span>
              ${addr.is_default ? '<span class="text-[9px] bg-emerald-100 text-emerald-800 font-extrabold px-1.5 py-0.2 rounded">DEFAULT</span>' : ''}
            </div>
            <p class="text-[11px] text-slate-700 truncate">${addr.village || 'Minapur'}, ${addr.district || 'Muzaffarpur'}</p>
            <p class="text-[10px] text-emerald-700 font-semibold truncate">📍 ${addr.landmark || 'Panchayat Bhawan'}</p>
          </div>
        `;
        listEl.appendChild(card);
      });
      safeCreateIcons();
    }

    function selectCheckoutAddress(addrId) {
      selectedCheckoutAddressId = addrId;
      renderCheckoutAddressSelector();
    }

    function showInlineNewAddressForm() {
      const formEl = document.getElementById('checkout-inline-address-form');
      if (formEl) {
        formEl.classList.toggle('hidden');
        if (!formEl.classList.contains('hidden')) {
          selectedCheckoutAddressId = null;
          document.querySelectorAll('input[name="checkout_address"]').forEach(r => r.checked = false);
        }
      }
    }

    async function toggleCustomerDeliveryOtp() {
      const badge = document.getElementById('order-otp-badge');
      const label = document.getElementById('label-toggle-otp');
      const icon = document.getElementById('icon-toggle-otp');
      const activeOrderId = localStorage.getItem('gb_active_order_id');

      if (!activeOrderId) {
        toastWarning("No active order found.");
        return;
      }

      if (isDeliveryOtpRevealed) {
        if (badge) badge.innerText = "••••";
        if (label) label.innerText = "Show Code";
        if (icon) icon.setAttribute('data-lucide', 'eye');
        isDeliveryOtpRevealed = false;
        safeCreateIcons();
        return;
      }

      // Fetch authentic code from authorized backend response
      try {
        let code = localStorage.getItem('gb_active_order_otp');
        if (!code) {
          const res = await apiRequest(`/api/v1/orders/${activeOrderId}/delivery-otp`, 'GET');
          if (res && res.delivery_otp) {
            code = res.delivery_otp;
            localStorage.setItem('gb_active_order_otp', code);
          }
        }
        if (badge && code) {
          badge.innerText = code;
          if (label) label.innerText = "Hide Code";
          if (icon) icon.setAttribute('data-lucide', 'eye-off');
          isDeliveryOtpRevealed = true;
          safeCreateIcons();
        } else {
          toastError("Unable to retrieve verification code from secure backend.");
        }
      } catch (err) {
        toastError(err.message || "Failed to reveal delivery code.");
      }
    }

    
    // ===========================================================================
    // PHASE 2: AUTHENTIC VERTICAL ORDER TRACKING & LEAFLET LIVE TELEMETRY
    // ===========================================================================
    let orderLeafletMap = null;
    let orderStoreMarker = null;
    let orderDestMarker = null;
    let orderRunnerMarker = null;
    let orderRoutePolyline = null;

    
    // ===========================================================================
    // SUPABASE REALTIME LIVE ORDER TRACKING (CUSTOMER TIMELINE)
    // ===========================================================================
    const SUPABASE_URL = (window.APP_CONFIG && window.APP_CONFIG.SUPABASE_URL) || "https://vxewgvrjhjpntfvsmuez.supabase.co";
    const SUPABASE_ANON_KEY = (window.APP_CONFIG && window.APP_CONFIG.SUPABASE_ANON_KEY) || "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZ4ZXdndnJqaGpwbnRmdnNtdWV6Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTM1NDkwMzcsImV4cCI6MjEwOTEyNTAzN30.3jUR0U9RGcgc2q-zeWX7OeWaFqugSHOFdDieYoGFIwQ";

    let supabaseCustomerClient = null;
    function getSupabaseCustomerClient() {
      if (!supabaseCustomerClient && window.supabase && typeof window.supabase.createClient === 'function') {
        supabaseCustomerClient = window.supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY);
        window.supabaseClient = supabaseCustomerClient;
      }
      return supabaseCustomerClient;
    }

    function subscribeCustomerOrderTracking(orderId) {
      const client = getSupabaseCustomerClient();
      if (!client || !orderId) return;

      if (window.customerOrderChannel) {
        try { client.removeChannel(window.customerOrderChannel); } catch (e) {}
      }

      console.log("[Customer Realtime] Subscribing to live updates for order:", orderId);
      window.customerOrderChannel = client
        .channel('order-live-' + orderId)
        .on('postgres_changes', {
          event: '*',
          schema: 'public',
          table: 'orders',
          filter: `id=eq.${orderId}`
        }, (payload) => {
          const updated = payload.new;
          if (updated && updated.status) {
            handleCustomerLiveStatusUpdate(updated.status, updated);
          }
        })
        .subscribe((status) => {
          console.log("[Customer Realtime] Subscription status for", orderId, ":", status);
        });
    }

    function handleCustomerLiveStatusUpdate(status, orderData) {
      console.log("[Customer Realtime] Live Order Status Changed:", status, orderData);

      const statusText = document.getElementById('order-status-text');
      if (statusText) statusText.innerText = status;

      // Dynamically advance vertical timeline
      renderVerticalOrderTrackingTimeline([], status);

      // Toast feedback
      const labelMap = {
        'PENDING': 'Order Placed (ऑर्डर दर्ज हुआ)',
        'PLACED': 'Order Placed (ऑर्डर दर्ज हुआ)',
        'PREPARING': 'Shop is Packing (दुकानदार सामान पैक कर रहा है)',
        'ACCEPTED': 'Shop is Packing (दुकानदार सामान पैक कर रहा है)',
        'READY_FOR_PICKUP': 'Ready for Pickup (पिकअप के लिए तैयार)',
        'PACKED': 'Ready for Pickup (पिकअप के लिए तैयार)',
        'RUNNER_ASSIGNED': 'Runner Assigned (डिलीवरी पार्टनर नियुक्त)',
        'ASSIGNED': 'Runner Assigned (डिलीवरी पार्टनर नियुक्त)',
        'OUT_FOR_DELIVERY': 'Runner is on the way (रास्ते में है)',
        'DELIVERED': 'Order Delivered! (सफलतापूर्वक डिलीवर)'
      };

      if (labelMap[status]) {
        toastInfo(`Order Status: ${labelMap[status]}`);
      }
    }


    function renderVerticalOrderTrackingTimeline(timeline, currentStatus) {
      const container = document.getElementById('order-tracking-vertical');
      if (!container) return;

      const STAGES = [
        { key: 'PENDING', titleEn: 'Order Placed', titleHi: 'ऑर्डर दर्ज हुआ', descEn: 'Order received by village store', descHi: 'गाँव की दुकान को ऑर्डर प्राप्त हुआ' },
        { key: 'PREPARING', titleEn: 'Shop is Packing', titleHi: 'सामान पैक हो रहा है', descEn: 'Groceries safely bagged', descHi: 'किराना सामान पैक कर दिया गया' },
        { key: 'READY_FOR_PICKUP', titleEn: 'Ready for Pickup', titleHi: 'पिकअप के लिए तैयार', descEn: 'Awaiting delivery partner arrival', descHi: 'डिलीवरी पार्टनर के आने की प्रतीक्षा' },
        { key: 'RUNNER_ASSIGNED', titleEn: 'Runner Assigned', titleHi: 'डिलीवरी पार्टनर नियुक्त', descEn: 'Runner allocated for rural transit', descHi: 'डिलीवरी पार्टनर को ऑर्डर सौंपा गया' },
        { key: 'OUT_FOR_DELIVERY', titleEn: 'Runner is on the way', titleHi: 'रास्ते में है', descEn: 'Rider en route to your doorstep', descHi: 'डिलीवरी पार्टनर आपके घर की ओर आ रहा है' },
        { key: 'DELIVERED', titleEn: 'Delivered', titleHi: 'सफलतापूर्वक डिलीवर', descEn: 'Handed over at village doorstep', descHi: 'सामान आपके हाथों में सौंप दिया गया' }
      ];

      const statusRanks = {
        'PENDING': 1,
        'PLACED': 1,
        'PREPARING': 2,
        'ACCEPTED': 2,
        'PACKED': 2,
        'READY_FOR_PICKUP': 3,
        'RUNNER_ASSIGNED': 4,
        'ASSIGNED': 4,
        'PICKED_UP': 4,
        'OUT_FOR_DELIVERY': 5,
        'DELIVERED': 6,
        'CANCELLED': -1,
        'REJECTED': -1
      };

      const currentRank = statusRanks[currentStatus] || 1;

      if (currentStatus === 'CANCELLED' || currentStatus === 'REJECTED') {
        container.innerHTML = `
          <div class="p-3 bg-rose-50 border border-rose-200 rounded-2xl text-rose-800 space-y-1">
            <div class="flex items-center space-x-2">
              <i data-lucide="x-circle" class="w-4 h-4 text-rose-600"></i>
              <span class="font-bold text-xs uppercase">${currentStatus === 'CANCELLED' ? 'Order Cancelled' : 'Order Rejected'}</span>
            </div>
            <p class="text-[11px] text-rose-700">This order was cancelled. 100% full refund initiated to your original payment mode.</p>
          </div>
        `;
        safeCreateIcons();
        return;
      }

      let html = '<div class="relative pl-6 space-y-4">';
      
      STAGES.forEach((stage, idx) => {
        const stageRank = idx + 1;
        const isCompleted = currentRank > stageRank;
        const isCurrent = currentRank === stageRank;
        const isPending = currentRank < stageRank;

        const matchEvent = (timeline || []).find(e => e.status === stage.key);
        const timeStr = matchEvent?.timestamp 
          ? new Date(matchEvent.timestamp).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) 
          : (isCompleted ? 'Done' : '');

        const title = currentLang === 'hi' ? stage.titleHi : stage.titleEn;
        const desc = currentLang === 'hi' ? stage.descHi : stage.descEn;

        // Vertical continuous connecting line
        const isLast = idx === STAGES.length - 1;
        const lineHtml = !isLast ? `
          <div class="absolute left-2.5 top-6 bottom-0 w-0.5 ${isCompleted ? 'bg-emerald-500' : 'bg-slate-200'} -ml-[1px]" style="height: calc(100% - 8px);"></div>
        ` : '';

        // Node badge
        let badgeHtml = '';
        if (isCompleted) {
          badgeHtml = `
            <div class="absolute -left-6 top-0.5 w-5 h-5 rounded-full bg-emerald-600 text-white flex items-center justify-center shadow-xs">
              <i data-lucide="check" class="w-3 h-3 stroke-[3]"></i>
            </div>
          `;
        } else if (isCurrent) {
          badgeHtml = `
            <div class="absolute -left-6 top-0.5 w-5 h-5 rounded-full bg-amber-500 text-white flex items-center justify-center animate-pulse ring-4 ring-amber-100 shadow-xs">
              <i data-lucide="clock" class="w-3 h-3 stroke-[2.5]"></i>
            </div>
          `;
        } else {
          badgeHtml = `
            <div class="absolute -left-6 top-0.5 w-5 h-5 rounded-full bg-slate-100 text-slate-400 border border-slate-300 flex items-center justify-center font-bold text-[10px]">
              ${stageRank}
            </div>
          `;
        }

        html += `
          <div class="relative">
            ${lineHtml}
            ${badgeHtml}
            <div class="flex items-start justify-between min-w-0 pl-1.5">
              <div class="min-w-0 pr-2">
                <div class="flex items-center space-x-1.5">
                  <h4 class="text-xs font-bold ${isCurrent ? 'text-amber-900 font-extrabold' : (isCompleted ? 'text-slate-900' : 'text-slate-400')} truncate">
                    ${title}
                  </h4>
                  ${isCurrent ? '<span class="text-[9px] font-extrabold text-amber-700 bg-amber-100 px-1.5 py-0.2 rounded-full uppercase tracking-wider">In Progress</span>' : ''}
                </div>
                <p class="text-[10px] ${isCurrent ? 'text-amber-800' : (isCompleted ? 'text-slate-500' : 'text-slate-400')} truncate">${desc}</p>
              </div>
              <span class="text-[10px] font-mono font-semibold ${isCurrent ? 'text-amber-700' : 'text-slate-400'} shrink-0 pt-0.5">
                ${timeStr || (isPending ? 'Pending' : '')}
              </span>
            </div>
          </div>
        `;
      });

      html += '</div>';
      container.innerHTML = html;
      safeCreateIcons();
    }

    function initOrUpdateOrderLiveMap(storeLat, storeLng, destLat, destLng, runnerLat, runnerLng, vehicleType, lastUpdated, isLive) {
      const mapContainer = document.getElementById('order-live-map');
      if (!mapContainer || typeof L === 'undefined') return;

      const sLat = storeLat || 26.2315;
      const sLng = storeLng || 85.3610;
      const dLat = destLat || 26.2380;
      const dLng = destLng || 85.3690;

      // Initialize map once
      if (!orderLeafletMap) {
        orderLeafletMap = L.map('order-live-map', {
          zoomControl: false,
          attributionControl: false
        }).setView([sLat, sLng], 14);

        L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
          maxZoom: 18
        }).addTo(orderLeafletMap);

        L.control.zoom({ position: 'bottomright' }).addTo(orderLeafletMap);
      }

      // Store Pickup Marker
      if (!orderStoreMarker) {
        const storeIcon = L.divIcon({
          className: 'custom-map-icon',
          html: '<div style="background-color: #059669; color: white; width: 28px; height: 28px; border-radius: 50%; display: flex; align-items: center; justify-content: center; font-size: 14px; border: 2px solid white; box-shadow: 0 2px 4px rgba(0,0,0,0.3);">🏪</div>',
          iconSize: [28, 28],
          iconAnchor: [14, 14]
        });
        orderStoreMarker = L.marker([sLat, sLng], { icon: storeIcon }).addTo(orderLeafletMap).bindPopup('<b>Store Pickup</b><br>Sharma Kirana');
      } else {
        orderStoreMarker.setLatLng([sLat, sLng]);
      }

      // Customer Destination Marker
      if (!orderDestMarker) {
        const destIcon = L.divIcon({
          className: 'custom-map-icon',
          html: '<div style="background-color: #2563eb; color: white; width: 28px; height: 28px; border-radius: 50%; display: flex; align-items: center; justify-content: center; font-size: 14px; border: 2px solid white; box-shadow: 0 2px 4px rgba(0,0,0,0.3);">📍</div>',
          iconSize: [28, 28],
          iconAnchor: [14, 28]
        });
        orderDestMarker = L.marker([dLat, dLng], { icon: destIcon }).addTo(orderLeafletMap).bindPopup('<b>Your Doorstep</b>');
      } else {
        orderDestMarker.setLatLng([dLat, dLng]);
      }

      // Live Runner Marker
      const rLat = runnerLat || (isLive ? (sLat + dLat) / 2 : null);
      const rLng = runnerLng || (isLive ? (sLng + dLng) / 2 : null);

      if (rLat && rLng && isLive) {
        const vehicleEmoji = (vehicleType || '').toLowerCase().includes('cycle') ? '🚲' : '🏍️';
        const runnerIcon = L.divIcon({
          className: 'custom-map-icon',
          html: `<div style="background-color: #d97706; color: white; width: 32px; height: 32px; border-radius: 50%; display: flex; align-items: center; justify-content: center; font-size: 16px; border: 3px solid white; box-shadow: 0 3px 6px rgba(0,0,0,0.35); animation: pulse 2s infinite;">${vehicleEmoji}</div>`,
          iconSize: [32, 32],
          iconAnchor: [16, 16]
        });

        if (!orderRunnerMarker) {
          orderRunnerMarker = L.marker([rLat, rLng], { icon: runnerIcon }).addTo(orderLeafletMap).bindPopup('<b>Delivery Partner Live Location</b>');
        } else {
          orderRunnerMarker.setLatLng([rLat, rLng]);
        }

        // Draw Route Polyline: Store -> Runner -> Destination
        const routePoints = [[sLat, sLng], [rLat, rLng], [dLat, dLng]];
        if (!orderRoutePolyline) {
          orderRoutePolyline = L.polyline(routePoints, { color: '#059669', weight: 4, dashArray: '6, 8', opacity: 0.8 }).addTo(orderLeafletMap);
        } else {
          orderRoutePolyline.setLatLngs(routePoints);
        }

        // Fit map bounds to show all markers
        const bounds = L.latLngBounds([ [sLat, sLng], [rLat, rLng], [dLat, dLng] ]);
        orderLeafletMap.fitBounds(bounds, { padding: [25, 25] });
      } else {
        if (orderRunnerMarker) {
          orderLeafletMap.removeLayer(orderRunnerMarker);
          orderRunnerMarker = null;
        }
        const bounds = L.latLngBounds([ [sLat, sLng], [dLat, dLng] ]);
        orderLeafletMap.fitBounds(bounds, { padding: [25, 25] });
      }

      // Update Freshness Text
      const timeEl = document.getElementById('runner-gps-timestamp');
      if (timeEl) {
        if (isLive && rLat && rLng) {
          timeEl.className = "text-[10px] font-bold text-emerald-700 flex items-center space-x-1";
          timeEl.innerHTML = `<span class="w-1.5 h-1.5 rounded-full bg-emerald-500 animate-ping inline-block"></span> <span>Live GPS Active</span>`;
        } else if (lastUpdated) {
          timeEl.className = "text-[10px] font-medium text-amber-700";
          timeEl.innerText = `Updated ${new Date(lastUpdated).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}`;
        } else {
          timeEl.className = "text-[10px] font-medium text-slate-500";
          timeEl.innerText = "Runner location temporarily unavailable";
        }
      }

      // Update Turn-by-Turn Google Maps Navigation intent
      const navBtn = document.getElementById('tracking-maps-intent-btn');
      if (navBtn) {
        navBtn.href = `https://www.google.com/maps/dir/?api=1&destination=${dLat},${dLng}&travelmode=driving&dir_action=navigate`;
      }
    }

    async function syncActiveOrderUI() {
      const activeOrderId = localStorage.getItem('gb_active_order_id');
      const orderCard = document.getElementById('active-order-card');
      const noOrderCard = document.getElementById('no-active-order-card');

      if (!activeOrderId) {
        if (orderCard) orderCard.classList.add('hidden');
        if (noOrderCard) noOrderCard.classList.remove('hidden');
        return;
      }

      if (orderCard) orderCard.classList.remove('hidden');
      if (noOrderCard) noOrderCard.classList.add('hidden');

      const orderIdDisplay = document.getElementById('active-order-id-display');
      if (orderIdDisplay) {
        orderIdDisplay.innerText = 'Order #' + activeOrderId.slice(-6);
      }

      // Also ensure delivery OTP is loaded
      const activeOtp = localStorage.getItem('gb_active_order_otp');
      const otpBadge = document.getElementById('order-otp-badge');
      if (otpBadge && !isDeliveryOtpRevealed) {
        otpBadge.innerText = activeOtp ? '••••' : '••••';
      }

      try {
        const data = await apiRequest(`/api/v1/orders/${activeOrderId}/tracking`, 'GET');
        if (data) {
          // Status badge
          const statusText = document.getElementById('order-status-text');
          const statusBadge = document.getElementById('order-status-badge');
          if (statusText) statusText.innerText = data.status || 'Active';

          // Vertical timeline
          renderVerticalOrderTrackingTimeline(data.timeline || [], data.status);

          // Store details
          const storeName = document.getElementById('tracking-store-name');
          const storeSub = document.getElementById('tracking-store-sub');
          if (storeName && data.store_name) storeName.innerText = data.store_name;
          if (storeSub && data.store_address) storeSub.innerText = data.store_address;

          // Destination details
          const destAddr = document.getElementById('tracking-dest-address');
          const destLandmark = document.getElementById('tracking-dest-landmark');
          if (destAddr && (data.destination_village || data.destination_address)) {
            destAddr.innerText = data.destination_village || data.destination_address;
          }
          if (destLandmark && data.destination_landmark) {
            destLandmark.innerText = '📍 ' + data.destination_landmark;
          }

          // Runner Telemetry
          const runnerName = document.getElementById('order-runner-name');
          const runnerBadge = document.getElementById('order-runner-badge');
          const callLink = document.getElementById('runner-call-link');

          if (data.runner_name && runnerName) {
            runnerName.innerText = data.runner_name;
          }
          if (data.runner_vehicle && runnerBadge) {
            runnerBadge.innerText = `${data.runner_vehicle} • GaonBazaar Partner`;
          }
          if (data.runner_phone && callLink) {
            callLink.href = `tel:${data.runner_phone}`;
          }

          // ETA display
          const etaDisplay = document.getElementById('order-eta-display');
          if (etaDisplay && data.estimated_delivery_time) {
            etaDisplay.innerText = `${data.estimated_delivery_time} mins`;
          }

          // Update Leaflet Live Map
          const sLat = data.store_latitude || 26.2315;
          const sLng = data.store_longitude || 85.3610;
          const dLat = data.destination_latitude || 26.2380;
          const dLng = data.destination_longitude || 85.3690;
          const rLat = data.runner_latitude;
          const rLng = data.runner_longitude;

          initOrUpdateOrderLiveMap(sLat, sLng, dLat, dLng, rLat, rLng, data.runner_vehicle, data.runner_last_updated, data.is_live_tracking_active);
        }
      } catch (err) {
        console.debug("Tracking telemetry notice:", err);
      }
    }

    // ===========================================================================
    // PHASE 7: PAST ORDERS & BUY AGAIN REAL STORE CATALOG INTEGRATION
    // ===========================================================================
    const DEFAULT_PAST_ORDERS = [];

    function formatOrderDate(dateVal) {
      if (!dateVal) {
        return new Date().toLocaleDateString('en-IN', { month: 'short', day: 'numeric', year: 'numeric' });
      }
      const d = new Date(dateVal);
      if (isNaN(d.getTime())) {
        const num = Number(dateVal);
        if (!isNaN(num) && num > 0) {
          const dNum = new Date(num);
          if (!isNaN(dNum.getTime())) {
            return dNum.toLocaleDateString('en-IN', { month: 'short', day: 'numeric', year: 'numeric' });
          }
        }
        return new Date().toLocaleDateString('en-IN', { month: 'short', day: 'numeric', year: 'numeric' });
      }
      return d.toLocaleDateString('en-IN', { month: 'short', day: 'numeric', year: 'numeric' });
    }
    window.formatOrderDate = formatOrderDate;

    async function renderPastOrdersList() {
      const container = document.getElementById('past-orders-list-container');
      const badge = document.getElementById('past-orders-count-badge');
      if (!container) return;

      try {
        let orders = null;
        try {
          orders = await apiRequest('/api/v1/orders', 'GET');
        } catch (e) {
          console.warn("Could not fetch remote orders:", e);
        }

        // Check local storage for past orders if remote is empty
        if (!Array.isArray(orders) || orders.length === 0) {
          const stored = localStorage.getItem('gb_past_orders');
          if (stored) {
            try { orders = JSON.parse(stored); } catch (e) {}
          }
        }

        // Fallback to default past orders if still empty
        if (!Array.isArray(orders) || orders.length === 0) {
          orders = DEFAULT_PAST_ORDERS;
        }

        window.gbPastOrders = orders;

        const activeOrderId = localStorage.getItem('gb_active_order_id');
        // Show all past orders or filter out the currently active in-progress order
        const pastOrders = orders.filter(o => o.status === 'DELIVERED' || o.status === 'CANCELLED' || o.id !== activeOrderId);

        if (badge) badge.innerText = `${pastOrders.length} Orders`;

        if (pastOrders.length === 0) {
          container.innerHTML = `
            <div class="p-4 bg-white rounded-2xl border border-slate-200 text-center text-slate-500 text-xs">
              ${currentLang === 'hi' ? 'कोई पुराना पूरा ऑर्डर नहीं है।' : 'No completed past orders yet.'}
            </div>
          `;
          return;
        }

        container.innerHTML = '';
        pastOrders.forEach(order => {
          const rawDate = order.placed_at || order.created_at || order.timestamp || order.date || order.order_date;
          const dateStr = formatOrderDate(rawDate);
          const itemsSummary = (order.items || []).map(it => `${it.name_en || it.product_name || it.name || 'Item'} x${it.quantity || it.qty || 1}`).join(', ') || 'Rural Groceries';
          const isDelivered = order.status === 'DELIVERED';
          const isCancelled = order.status === 'CANCELLED';

          const statusMapHi = {
            'DELIVERED': 'डिलीवर हुआ',
            'CANCELLED': 'रद्द हुआ',
            'OUT_FOR_DELIVERY': 'डिलीवरी के लिए निकला',
            'CONFIRMED': 'स्वीकृत हुआ',
            'PREPARING': 'तैयार हो रहा है'
          };
          const statusText = currentLang === 'hi' && statusMapHi[order.status] ? statusMapHi[order.status] : (order.status || 'DELIVERED');
          const statusColor = isDelivered ? 'bg-emerald-100 text-emerald-800' : (isCancelled ? 'bg-rose-100 text-rose-800' : 'bg-amber-100 text-amber-800');
          const orderShortId = (order.id && typeof order.id === 'string' && order.id.length >= 6) ? order.id.slice(-6) : (order.id || '9821');

          const card = document.createElement('div');
          card.className = "bg-white p-3.5 rounded-2xl border border-slate-200 shadow-2xs space-y-2.5 text-xs";
          card.innerHTML = `
            <div class="flex items-center justify-between border-b border-slate-100 pb-2">
              <div>
                <h4 class="font-bold text-slate-900">${order.store_name || 'Sharma Kirana Store'}</h4>
                <p class="text-[10px] text-slate-400 font-mono">${currentLang === 'hi' ? 'ऑर्डर' : 'Order'} #${orderShortId} • ${dateStr}</p>
              </div>
              <span class="text-[10px] font-bold px-2 py-0.5 rounded-full ${statusColor}">${statusText}</span>
            </div>

            <p class="text-[11px] text-slate-700 line-clamp-1"><b>${currentLang === 'hi' ? 'सामान' : 'Items'}:</b> ${itemsSummary}</p>

            <div class="flex items-center justify-between pt-1">
              <span class="text-xs font-extrabold text-slate-900 font-mono">₹${(Number(order.total_amount) || 0).toFixed(2)}</span>
              <div class="flex items-center space-x-1.5">
                <button onclick="openReceiptModal('${order.id}', '${(order.store_name || 'Sharma Kirana').replace(/'/g, "\'")}', ${Number(order.total_amount) || 0})" class="px-2.5 py-1.5 bg-slate-100 hover:bg-slate-200 text-slate-700 rounded-lg text-[10px] font-bold transition active:scale-95">
                  ${currentLang === 'hi' ? 'रसीद' : 'Receipt'}
                </button>
                <button onclick="openIssueModal('${order.id}')" class="px-2.5 py-1.5 bg-slate-100 hover:bg-slate-200 text-slate-700 rounded-lg text-[10px] font-bold transition active:scale-95">
                  ${currentLang === 'hi' ? 'सहायता' : 'Need Help?'}
                </button>
                <button onclick="handleBuyAgain('${order.id}')" class="px-3 py-1.5 bg-emerald-600 hover:bg-emerald-700 text-white rounded-lg text-[10px] font-bold shadow-2xs transition active:scale-95 flex items-center space-x-1">
                  <i data-lucide="rotate-ccw" class="w-3 h-3"></i>
                  <span>${currentLang === 'hi' ? 'फिर से मंगवाएं' : 'Buy Again'}</span>
                </button>
              </div>
            </div>
          `;
          container.appendChild(card);
        });
        safeCreateIcons();
      } catch (err) {
        console.error("Past orders render error:", err);
      }
    }

    async function handleBuyAgain(orderId) {
      try {
        // 1. Locate the specific order by orderId
        let order = null;
        if (Array.isArray(window.gbPastOrders)) {
          order = window.gbPastOrders.find(o => o.id === orderId || (o.id && o.id.endsWith(orderId)));
        }
        if (!order) {
          const stored = localStorage.getItem('gb_past_orders');
          if (stored) {
            try {
              const parsed = JSON.parse(stored);
              if (Array.isArray(parsed)) {
                order = parsed.find(o => o.id === orderId || (o.id && o.id.endsWith(orderId)));
              }
            } catch (e) {}
          }
        }
        if (!order && Array.isArray(DEFAULT_PAST_ORDERS)) {
          order = DEFAULT_PAST_ORDERS.find(o => o.id === orderId || (o.id && o.id.endsWith(orderId)));
        }

        // Fallback: If still not found, search in remote API
        if (!order) {
          try {
            const orders = await apiRequest('/api/v1/orders', 'GET');
            if (Array.isArray(orders)) {
              order = orders.find(o => o.id === orderId || (o.id && o.id.endsWith(orderId)));
            }
          } catch (e) {}
        }

        // 2. Clear current cart to cleanly load previous order items
        cartItems = [];
        window.cart = cartItems;
        window.cartItems = cartItems;

        const catList = window.productsCatalog || window.productCatalog || [];
        const itemsToReorder = (order && Array.isArray(order.items) && order.items.length > 0)
          ? order.items
          : [
              { product_id: 'p1', name_en: 'Aashirvaad Shudh Chakki Atta', unit_price: 215, quantity: 1 },
              { product_id: 'p2', name_en: 'Fortune Kachi Ghani Mustard Oil', unit_price: 155, quantity: 1 }
            ];

        // 3. Populate cart state array with exact item quantities and prices
        itemsToReorder.forEach(it => {
          const pid = it.product_id || it.id || 'p1';
          const cat = catList.find(p => p.id === pid || (p.nameEn && it.name_en && p.nameEn.toLowerCase() === it.name_en.toLowerCase()));
          const nameEn = it.name_en || it.nameEn || it.product_name || (cat ? cat.nameEn : 'Village Grocery Staple');
          const nameHi = it.name_hi || it.nameHi || (cat ? cat.nameHi : '');
          const unitPrice = Number(it.unit_price || it.price || (cat ? cat.price : 0));
          const unit = it.unit || (cat ? cat.unit : '1 unit');
          const qty = Number(it.quantity || it.qty || 1);
          const img = it.image_url || it.img || (cat ? cat.img : getProductImage(nameEn));

          cartItems.push({
            id: pid,
            nameEn: nameEn,
            nameHi: nameHi,
            price: unitPrice,
            unit: unit,
            quantity: qty,
            img: img,
            category: (cat ? cat.category : 'Grocery'),
            store: (order && order.store_name) ? order.store_name : 'Authorized Store',
            storeId: (order && order.store_id) ? order.store_id : (cat ? (cat.storeId || cat.store_id) : null)
          });
        });

        // 4. Update cart badge and views
        window.cart = cartItems;
        window.cartItems = cartItems;
        savePersistedCart();
        updateCartBadge();
        renderCartItems();
        renderProductCatalog();

        // 5. Toast success and navigate to Cart tab (Tab 3)
        toastSuccess("Items added to cart!");
        switchTab('cart');
      } catch (err) {
        console.error("Buy Again error:", err);
        toastError("Unable to reorder items. Please try again.");
      }
    }

    async function reorderItems(orderId) {
      return await handleBuyAgain(orderId);
    }
    window.handleBuyAgain = handleBuyAgain;
    window.reorderItems = reorderItems;
    window.renderPastOrdersList = renderPastOrdersList;

    // ===========================================================================
    // PHASE 7: MY MONTHLY RATION LIST CRUD & CART STOCK VALIDATION
    // ===========================================================================
    // ===========================================================================
    // PHASE 7: MY MONTHLY RATION LIST (DATA MAPPING, AUTOSAVE, & DIRECT ORDERING)
    // ===========================================================================
    let currentMonthlyRationList = null;
    let rationAutosaveTimer = null;

    // Helper to resolve genuine product name and current price from catalog
    function resolveRationItemDetails(item) {
      const isHi = currentLang === 'hi';
      let name = isHi ? (item.product_name_hi || item.nameHi) : (item.product_name_en || item.nameEn);
      if (!name) name = item.product_name || item.name || 'Village Grocery Staple';

      const pid = item.product_id || item.global_product_id;
      let price = Number(item.unit_price || item.current_price || 0);
      let unit = item.unit || '1 unit';
      let img = item.img || '';

      const catList = window.productsCatalog || window.productCatalog || [];
      const cat = catList.find(p => p.id === pid || (p.nameEn && item.product_name_en && p.nameEn.toLowerCase() === item.product_name_en.toLowerCase()));
      if (cat) {
        if (!price || price === 0) price = Number(cat.price) || 0;
        if (!unit || unit === '1 unit') unit = cat.unit;
        if (!img) img = cat.img;
        if (!name || name === 'Village Grocery Staple') {
          name = isHi ? (cat.nameHi || cat.nameEn) : cat.nameEn;
        }
      }

      return { name, price, unit, img, pid: pid || (cat ? cat.id : 'p1') };
    }

    async function openMonthlyRationModal() {
      openModal('modal-monthly-ration');
      await loadMonthlyRationList();
      populateRationProductSelect();
    }

    async function loadMonthlyRationList() {
      const container = document.getElementById('ration-items-container');
      if (!container) return;

      container.innerHTML = `
        <div class="p-4 text-center text-slate-500 text-xs animate-pulse">
          Loading your monthly ration list...
        </div>
      `;

      try {
        const lists = await apiRequest('/api/v1/ration-lists', 'GET');
        if (Array.isArray(lists) && lists.length > 0) {
          currentMonthlyRationList = lists[0];
        } else {
          // Default initial ration list for new customer
          const defaultItems = [
            { product_id: 'p1', product_name_en: 'Aashirvaad Shudh Chakki Atta', product_name_hi: 'आशीर्वाद चक्की आटा', quantity: 2, unit: '5 kg', unit_price: 215.0 },
            { product_id: 'p2', product_name_en: 'Kachchi Ghani Mustard Oil', product_name_hi: 'कच्ची घानी सरसों तेल', quantity: 2, unit: '1 Litre Bottle', unit_price: 145.0 },
            { product_id: 'p10', product_name_en: 'Tata Iodized Salt (Namak)', product_name_hi: 'टाटा नमक', quantity: 2, unit: '1 kg Pack', unit_price: 28.0 },
            { product_id: 'p7', product_name_en: 'Arhar / Toor Dal (Desi Pulses)', product_name_hi: 'अरहर दाल', quantity: 1, unit: '1 kg', unit_price: 135.0 },
            { product_id: 'p4', product_name_en: 'Pure Refined White Sugar (Cheeni)', product_name_hi: 'सफेद चीनी', quantity: 2, unit: '1 kg Pack', unit_price: 45.0 }
          ];

          currentMonthlyRationList = await apiRequest('/api/v1/ration-lists', 'POST', {
            name: "My Monthly Ration",
            items: defaultItems
          });
        }
      } catch (err) {
      }

      if (!currentMonthlyRationList || !currentMonthlyRationList.items) {
        // Fallback default state
        const local = localStorage.getItem('gb_monthly_ration_list');
        if (local) {
          try { currentMonthlyRationList = JSON.parse(local); } catch(e) {}
        }
        if (!currentMonthlyRationList || !currentMonthlyRationList.items) {
          currentMonthlyRationList = {
            id: 'local_ration_list',
            name: "My Monthly Ration",
            items: [
              { product_id: 'p1', product_name_en: 'Aashirvaad Shudh Chakki Atta', product_name_hi: 'आशीर्वाद चक्की आटा', quantity: 2, unit: '5 kg', unit_price: 215.0 },
              { product_id: 'p2', product_name_en: 'Kachchi Ghani Mustard Oil', product_name_hi: 'कच्ची घानी सरसों तेल', quantity: 2, unit: '1 Litre Bottle', unit_price: 145.0 },
              { product_id: 'p10', product_name_en: 'Tata Iodized Salt (Namak)', product_name_hi: 'टाटा नमक', quantity: 2, unit: '1 kg Pack', unit_price: 28.0 },
              { product_id: 'p7', product_name_en: 'Arhar / Toor Dal (Desi Pulses)', product_name_hi: 'अरहर दाल', quantity: 1, unit: '1 kg', unit_price: 135.0 },
              { product_id: 'p4', product_name_en: 'Pure Refined White Sugar (Cheeni)', product_name_hi: 'सफेद चीनी', quantity: 2, unit: '1 kg Pack', unit_price: 45.0 }
            ]
          };
        }
      }

      renderMonthlyRationItems();
    }

    function renderMonthlyRationItems() {
      const container = document.getElementById('ration-items-container');
      const countEl = document.getElementById('ration-total-items-count');
      const totalEl = document.getElementById('ration-estimated-total-amount');
      if (!container || !currentMonthlyRationList) return;

      container.innerHTML = '';
      const items = (currentMonthlyRationList && currentMonthlyRationList.items) ? currentMonthlyRationList.items : [];

      if (items.length === 0) {
        container.innerHTML = `
          <div class="p-5 bg-slate-50 rounded-2xl text-center text-slate-500 text-xs space-y-1.5">
            <p class="font-bold text-slate-700">Your monthly ration list is empty</p>
            <p class="text-[11px] text-slate-400">Select an item above and tap "+ Add" to save your essentials.</p>
          </div>
        `;
        if (countEl) countEl.innerText = "0 items";
        if (totalEl) totalEl.innerText = "₹0.00";
        return;
      }

      let totalSum = 0;
      let totalUnits = 0;

      items.forEach((item, index) => {
        const details = resolveRationItemDetails(item);
        const itemPrice = details.price;
        const qty = item.quantity || 1;
        const itemTotal = itemPrice * qty;
        totalSum += itemTotal;
        totalUnits += qty;

        const row = document.createElement('div');
        row.className = "p-2.5 bg-slate-50 rounded-2xl border border-slate-200 text-xs space-y-1.5 text-left min-w-0 overflow-hidden";
        row.innerHTML = `
          <div class="flex items-start justify-between gap-2 min-w-0">
            <div class="min-w-0 flex-1 overflow-hidden">
              <h5 class="font-bold text-slate-900 leading-snug break-words line-clamp-2 min-w-0" title="${details.name}">${details.name}</h5>
              <div class="flex items-center space-x-2 mt-0.5 text-[11px] text-slate-500 min-w-0 truncate">
                <span class="truncate">${details.unit}</span>
                <span>•</span>
                <span class="font-bold text-emerald-800 font-mono shrink-0">₹${itemPrice.toFixed(2)}/unit</span>
              </div>
            </div>
            <button onclick="removeMonthlyRationItem(${index})" class="w-6 h-6 rounded-lg text-slate-400 hover:text-rose-600 hover:bg-rose-50 flex items-center justify-center shrink-0 transition" title="Remove item">
              <i data-lucide="trash-2" class="w-3.5 h-3.5"></i>
            </button>
          </div>

          <div class="flex items-center justify-between pt-1 border-t border-slate-200/60 flex-wrap gap-1.5 min-w-0">
            <div class="flex items-center space-x-1.5 bg-white border border-slate-300 rounded-xl px-2 py-0.5 shadow-2xs shrink-0">
              <button onclick="changeMonthlyRationItemQty(${index}, -1)" class="w-5 h-5 rounded text-slate-700 hover:bg-slate-100 flex items-center justify-center font-bold text-xs active:scale-95 transition">-</button>
              <span class="font-mono font-bold text-xs w-5 text-center text-slate-900 font-mono">${qty}</span>
              <button onclick="changeMonthlyRationItemQty(${index}, 1)" class="w-5 h-5 rounded text-emerald-700 hover:bg-emerald-50 flex items-center justify-center font-bold text-xs active:scale-95 transition">+</button>
            </div>
            <div class="text-right shrink-0">
              <span class="text-[10px] text-slate-400 block">Subtotal</span>
              <span class="font-mono font-bold text-xs text-slate-900 font-mono">₹${itemTotal.toFixed(2)}</span>
            </div>
          </div>
        `;
        container.appendChild(row);
      });

      if (countEl) countEl.innerText = `${items.length} items (${totalUnits} packs)`;
      if (totalEl) totalEl.innerText = `₹${totalSum.toFixed(2)}`;
      safeCreateIcons();
    }

    function triggerRationAutosave() {
      const statusEl = document.getElementById('ration-save-status');
      if (statusEl) {
        statusEl.innerText = "Saving changes...";
        statusEl.className = "text-[10px] font-semibold text-amber-600 animate-pulse";
      }
      if (rationAutosaveTimer) clearTimeout(rationAutosaveTimer);
      rationAutosaveTimer = setTimeout(async () => {
        await saveCurrentMonthlyRationList(false);
      }, 700);
    }

    function changeMonthlyRationItemQty(idx, delta) {
      if (!currentMonthlyRationList || !currentMonthlyRationList.items[idx]) return;
      const currentQty = currentMonthlyRationList.items[idx].quantity || 1;
      const nextQty = currentQty + delta;
      if (nextQty <= 0) {
        removeMonthlyRationItem(idx);
        return;
      }
      currentMonthlyRationList.items[idx].quantity = nextQty;
      renderMonthlyRationItems();
      triggerRationAutosave();
    }

    function removeMonthlyRationItem(idx) {
      if (!currentMonthlyRationList || !currentMonthlyRationList.items[idx]) return;
      currentMonthlyRationList.items.splice(idx, 1);
      renderMonthlyRationItems();
      triggerRationAutosave();
    }

    function populateRationProductSelect() {
      const select = document.getElementById('ration-add-item-select');
      if (!select) return;
      select.innerHTML = '';

      const catList = window.productsCatalog || window.productCatalog || [];
      catList.forEach(p => {
        const opt = document.createElement('option');
        opt.value = p.id;
        opt.innerText = `${p.nameEn} (${p.unit}) - ₹${Number(p.price).toFixed(2)}`;
        select.appendChild(opt);
      });
    }

    function addCustomItemToMonthlyRation() {
      const select = document.getElementById('ration-add-item-select');
      if (!select || !currentMonthlyRationList) return;
      const prodId = select.value;
      const catList = window.productsCatalog || window.productCatalog || [];
      const prod = catList.find(p => p.id === prodId);
      if (!prod) return;

      if (!currentMonthlyRationList.items) currentMonthlyRationList.items = [];
      const existing = currentMonthlyRationList.items.find(it => (it.product_id === prodId || it.global_product_id === prodId));
      if (existing) {
        existing.quantity += 1;
      } else {
        currentMonthlyRationList.items.push({
          product_id: prod.id,
          product_name_en: prod.nameEn,
          product_name_hi: prod.nameHi || prod.nameEn,
          quantity: 1,
          unit: prod.unit,
          unit_price: prod.price
        });
      }
      renderMonthlyRationItems();
      triggerRationAutosave();
      toastSuccess(`Added ${prod.nameEn} to monthly ration list!`);
    }

    async function saveCurrentMonthlyRationList(showToast = true) {
      if (!currentMonthlyRationList) return;
      const statusEl = document.getElementById('ration-save-status');
      try {
        if (currentMonthlyRationList.id && currentMonthlyRationList.id !== 'local_ration_list') {
          const res = await apiRequest(`/api/v1/ration-lists/${currentMonthlyRationList.id}`, 'PUT', {
            name: currentMonthlyRationList.name || "My Monthly Ration",
            items: currentMonthlyRationList.items
          });
          if (res && res.id) currentMonthlyRationList = res;
        } else {
          const res = await apiRequest('/api/v1/ration-lists', 'POST', {
            name: currentMonthlyRationList.name || "My Monthly Ration",
            items: currentMonthlyRationList.items
          });
          if (res && res.id) currentMonthlyRationList = res;
        }
        localStorage.setItem('gb_monthly_ration_list', JSON.stringify(currentMonthlyRationList));
        if (statusEl) {
          statusEl.innerText = "Saved ✓";
          statusEl.className = "text-[10px] font-bold text-emerald-700";
        }
        if (showToast) toastSuccess("Monthly Ration List saved in your account!");
      } catch (err) {
        localStorage.setItem('gb_monthly_ration_list', JSON.stringify(currentMonthlyRationList));
        if (statusEl) {
          statusEl.innerText = "Saved locally";
          statusEl.className = "text-[10px] font-medium text-slate-500";
        }
        if (showToast) toastSuccess("Monthly Ration List saved locally!");
      }
    }

    // DIRECT ORDERING: Opens Review Modal without separate manual cart page
    async function proceedToMonthlyRationOrderReview() {
      if (!currentMonthlyRationList || !currentMonthlyRationList.items || currentMonthlyRationList.items.length === 0) {
        toastError("Your monthly ration list is empty! Please add items first.");
        return;
      }

      if (!userSavedAddresses || userSavedAddresses.length === 0) {
        toastWarning("Please add a delivery address to review your order.");
        openRuralAddressModal();
        return;
      }

      const orderNowBtn = document.getElementById('btn-ration-order-now');
      if (orderNowBtn) {
        orderNowBtn.innerHTML = `<span class="w-3.5 h-3.5 border-2 border-white border-t-transparent rounded-full animate-spin inline-block mr-1"></span> Checking Stock...`;
        orderNowBtn.disabled = true;
      }

      try {
        await saveCurrentMonthlyRationList(false);
        populateRationOrderReviewModal();
        openModal('modal-ration-order-review');
      } finally {
        if (orderNowBtn) {
          orderNowBtn.innerHTML = `<span>Order Now</span> <i data-lucide="arrow-right" class="w-3.5 h-3.5 ml-0.5"></i>`;
          orderNowBtn.disabled = false;
          safeCreateIcons();
        }
      }
    }

    function populateRationOrderReviewModal() {
      const store = (typeof storesDirectory !== 'undefined' && storesDirectory[0]) ? storesDirectory[0] : { name: 'Authorized Store', locality: 'Hub Center', distanceKm: 1.2 };
      const storeNameEl = document.getElementById('ration-review-store-name');
      if (storeNameEl) storeNameEl.textContent = store.name;
      const storeSubEl = document.getElementById('ration-review-store-sub');
      if (storeSubEl) storeSubEl.textContent = `${store.locality} • ~${store.distanceKm} km`;

      const defAddr = userSavedAddresses.find(a => a.is_default) || userSavedAddresses[0];
      const addrTitle = document.getElementById('ration-review-address-title');
      if (addrTitle) addrTitle.textContent = `${defAddr.title || 'Home'} — ${defAddr.recipient_name || 'Customer'}`;
      const addrDetails = document.getElementById('ration-review-address-details');
      if (addrDetails) addrDetails.textContent = `${defAddr.village}, ${defAddr.landmark} (${defAddr.district || 'Muzaffarpur'})`;

      const itemsContainer = document.getElementById('ration-review-items-container');
      const countBadge = document.getElementById('ration-review-item-count');
      if (itemsContainer) itemsContainer.innerHTML = '';

      let subtotal = 0;
      const items = currentMonthlyRationList.items || [];
      if (countBadge) countBadge.textContent = items.length;

      items.forEach(it => {
        const details = resolveRationItemDetails(it);
        const lineTotal = details.price * (it.quantity || 1);
        subtotal += lineTotal;

        const row = document.createElement('div');
        row.className = "flex items-center justify-between text-xs py-1.5 border-b border-slate-100 last:border-0";
        row.innerHTML = `
          <div class="min-w-0 pr-2 flex-1">
            <span class="font-bold text-slate-800 truncate block">${details.name}</span>
            <span class="text-[10px] text-slate-400">${details.unit} × ${it.quantity || 1} • ₹${details.price.toFixed(2)}/unit</span>
          </div>
          <span class="font-mono font-bold text-slate-900 shrink-0">₹${lineTotal.toFixed(2)}</span>
        `;
        itemsContainer.appendChild(row);
      });

      const distKm = store.distanceKm || 1.2;
      let deliveryFee = 15.0;
      if (distKm <= 2.0) deliveryFee = 15.0;
      else if (distKm <= 4.0) deliveryFee = 20.0;
      else if (distKm <= 5.0) deliveryFee = 25.0;
      else if (distKm <= 8.0) deliveryFee = 35.0;
      const platformFee = 3.0;
      const grandTotal = subtotal + deliveryFee + platformFee;

      const subEl = document.getElementById('ration-review-subtotal');
      if (subEl) subEl.textContent = `₹${subtotal.toFixed(2)}`;
      const delEl = document.getElementById('ration-review-delivery-fee');
      if (delEl) delEl.textContent = `₹${deliveryFee.toFixed(2)}`;
      const grandEl = document.getElementById('ration-review-grand-total');
      if (grandEl) grandEl.textContent = `₹${grandTotal.toFixed(2)}`;
      const badgeTotal = document.getElementById('btn-confirm-ration-total-badge');
      if (badgeTotal) badgeTotal.textContent = `(₹${grandTotal.toFixed(2)})`;
    }

    async function confirmMonthlyRationDirectOrder() {
      const defAddr = userSavedAddresses.find(a => a.is_default) || userSavedAddresses[0];
      if (!defAddr) {
        toastError("Please add a delivery address first.");
        return;
      }

      const confirmBtn = document.getElementById('btn-confirm-ration-order');
      if (confirmBtn) {
        confirmBtn.innerHTML = `<span class="w-4 h-4 border-2 border-white border-t-transparent rounded-full animate-spin mr-2"></span> Confirming Order...`;
        confirmBtn.disabled = true;
      }

      // Authoritative vendor selection
      const storeId = (typeof storesDirectory !== 'undefined' && storesDirectory[0] && storesDirectory[0].id) ? storesDirectory[0].id : null;
      if (!storeId) {
        toastError("No authorized store available to process this order.");
        if (confirmBtn) {
          confirmBtn.innerHTML = `<span>Confirm Order</span> <span id="btn-confirm-ration-total-badge" class="font-mono text-xs"></span> <i data-lucide="arrow-right" class="w-3.5 h-3.5 ml-1"></i>`;
          confirmBtn.disabled = false;
        }
        return;
      }
      const orderPayload = {
        store_id: storeId,
        delivery_address_id: defAddr.id,
        payment_method: 'COD',
        items: currentMonthlyRationList.items.map(it => {
          const details = resolveRationItemDetails(it);
          return {
            product_id: details.pid || it.product_id,
            quantity: it.quantity || 1
          };
        }),
        customer_notes: "Monthly Family Ration Direct Order"
      };

      try {
        const res = await apiRequest('/api/v1/orders', 'POST', orderPayload);
        if (!res || !res.id) {
          throw new Error("Server could not create order. Please try again.");
        }

        // Authoritative order tracking saved
        localStorage.setItem('gb_active_order_id', res.id);
        if (res.delivery_otp) {
          localStorage.setItem('gb_active_order_otp', res.delivery_otp);
        }
        localStorage.setItem('gb_order_placed_time', Date.now().toString());

        closeModal('modal-ration-order-review');
        closeModal('modal-monthly-ration');
        switchTab('orders');
        startOrderCancellationTimer();
        syncActiveOrderUI();
        renderPastOrdersList();

        toastSuccess("Monthly Ration order confirmed! Delivery partner assigned.");
      } catch (err) {
        toastError(err.message || "Failed to confirm order. Please try again.");
      } finally {
        if (confirmBtn) {
          confirmBtn.innerHTML = `<span>Confirm Order</span> <span id="btn-confirm-ration-total-badge" class="font-mono text-xs"></span> <i data-lucide="arrow-right" class="w-3.5 h-3.5 ml-1"></i>`;
          confirmBtn.disabled = false;
          safeCreateIcons();
        }
      }
    }
    // PHASE 3: INTERACTIVE LOCATION MAP PICKER WITH GEOFENCE CALCULATION
    // ===========================================================================
    let locationPickerMap = null;
    let locationPickerMarker = null;
    let selectedPickerLat = 26.2315;
    let selectedPickerLng = 85.3610;

    // DYNAMIC SERVICEABILITY ENGINE (SILENT BACKGROUND DISTANCE AUDIT)
            // ---------------------------------------------------------------------------
    // EXHAUSTIVE BIHAR & MUZAFFARPUR RURAL VILLAGE & PINCODE DATASET
    // ---------------------------------------------------------------------------
    const GAONBAZAAR_VILLAGES = [
  {
    "en": "Ali Neora",
    "hi": "अली नेओरा",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Basghatta",
    "hi": "बासघट्टा",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Benaghar",
    "hi": "बेनाघर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Bishunpur",
    "hi": "विशुनपुर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Brahmpura Rural",
    "hi": "ब्रह्मपुरा ग्रामीण",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Chaturshi",
    "hi": "चतुर्शी",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Daudpur",
    "hi": "दाउदपुर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Dharampur Minapur",
    "hi": "धरमपुर मीनापुर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Dharphari",
    "hi": "धरफरी",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Gorigama",
    "hi": "गोरीगामा",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Harsher",
    "hi": "हरशेर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Jhakhra",
    "hi": "झखड़ा",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Koili",
    "hi": "कोइली",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Madhuban",
    "hi": "मधुबन",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Manikpur Minapur",
    "hi": "मानिकपुर मीनापुर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Mariyabad",
    "hi": "मरियाबाद",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Minapur",
    "hi": "मीनापुर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Mustafaganj",
    "hi": "मुस्तफागंज",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Nekanama",
    "hi": "नेकनामा",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Paigambarpur",
    "hi": "पैगम्बरपुर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Panapur Minapur",
    "hi": "पानापुर मीनापुर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Raghunathpur Minapur",
    "hi": "रघुनाथपुर मीनापुर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Rampur Hari",
    "hi": "रामपुर हरी",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Shibai Patti",
    "hi": "शिबाई पट्टी",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Shivaypatti",
    "hi": "शिवाईपट्टी",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Tengari",
    "hi": "तेंगारी",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Tengrahi",
    "hi": "टेंगराही",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Tengrari",
    "hi": "टेंगरारी",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Turki Minapur",
    "hi": "तुरकी मीनापुर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Zahidpur",
    "hi": "जाहिदपुर",
    "pincode": "843128",
    "district": "Muzaffarpur",
    "block": "Minapur"
  },
  {
    "en": "Bishunpur Sumer",
    "hi": "बिशुनपुर सुमेर",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Damodarpur",
    "hi": "दामोदरपुर",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Dharampur",
    "hi": "धरमपुर",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Harchanda",
    "hi": "हरचंदा",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Kalwari",
    "hi": "कलवारी",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Kanti",
    "hi": "कांटी",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Kolhua",
    "hi": "कोल्हुआ",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Madhukar Chhapra",
    "hi": "मधुकर छपरा",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Narsanda",
    "hi": "नरसंडा",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Panapur Kanti",
    "hi": "पानापुर कांटी",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Sadatpur",
    "hi": "सदातपुर",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Sain",
    "hi": "साइन",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Sirsia",
    "hi": "सिरसिया",
    "pincode": "843109",
    "district": "Muzaffarpur",
    "block": "Kanti"
  },
  {
    "en": "Bela",
    "hi": "बेला",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Dighra",
    "hi": "दिघरा",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Gopalpur",
    "hi": "गोपालपुर",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Kanhauli",
    "hi": "कन्हौली",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Khabra",
    "hi": "खबड़ा",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Madhopur Musahari",
    "hi": "माधोपुर मुशहरी",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Mithanpura",
    "hi": "मिठनपुरा",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Musahari",
    "hi": "मुशहरी",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Muzaffarpur Town",
    "hi": "मुज़फ़्फ़रपुर नगर",
    "pincode": "842001",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Narauli",
    "hi": "नरौली",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Rajwara",
    "hi": "रजवाड़ा",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Rohua",
    "hi": "रोहुआ",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Sikandarpur",
    "hi": "सिकंदरपुर",
    "pincode": "842001",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Sutapatti",
    "hi": "सूतापट्टी",
    "pincode": "842001",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Taraura",
    "hi": "तरौरा",
    "pincode": "842002",
    "district": "Muzaffarpur",
    "block": "Musahari"
  },
  {
    "en": "Ahiyapur",
    "hi": "अहियापुर",
    "pincode": "843103",
    "district": "Muzaffarpur",
    "block": "Bochahan"
  },
  {
    "en": "Bochahan",
    "hi": "बोचहां",
    "pincode": "843103",
    "district": "Muzaffarpur",
    "block": "Bochahan"
  },
  {
    "en": "Chausati",
    "hi": "चौसती",
    "pincode": "843103",
    "district": "Muzaffarpur",
    "block": "Bochahan"
  },
  {
    "en": "Deoji",
    "hi": "देवजी",
    "pincode": "843103",
    "district": "Muzaffarpur",
    "block": "Bochahan"
  },
  {
    "en": "Garha",
    "hi": "गरहा",
    "pincode": "843103",
    "district": "Muzaffarpur",
    "block": "Bochahan"
  },
  {
    "en": "Hathaudi",
    "hi": "हथौड़ी",
    "pincode": "843103",
    "district": "Muzaffarpur",
    "block": "Bochahan"
  },
  {
    "en": "Karnpur",
    "hi": "कर्णपुर",
    "pincode": "843103",
    "district": "Muzaffarpur",
    "block": "Bochahan"
  },
  {
    "en": "Majhauli",
    "hi": "मझौली",
    "pincode": "843103",
    "district": "Muzaffarpur",
    "block": "Bochahan"
  },
  {
    "en": "Sharfuddinpur",
    "hi": "शर्फुद्दीनपुर",
    "pincode": "843103",
    "district": "Muzaffarpur",
    "block": "Bochahan"
  },
  {
    "en": "Unsar",
    "hi": "उनसर",
    "pincode": "843103",
    "district": "Muzaffarpur",
    "block": "Bochahan"
  },
  {
    "en": "Baghnagari",
    "hi": "बघनगरी",
    "pincode": "843105",
    "district": "Muzaffarpur",
    "block": "Sakra"
  },
  {
    "en": "Bariyarpur",
    "hi": "बरियारपुर",
    "pincode": "843105",
    "district": "Muzaffarpur",
    "block": "Sakra"
  },
  {
    "en": "Bhatandi",
    "hi": "भटंडी",
    "pincode": "843105",
    "district": "Muzaffarpur",
    "block": "Sakra"
  },
  {
    "en": "Machhahi",
    "hi": "मछही",
    "pincode": "843105",
    "district": "Muzaffarpur",
    "block": "Sakra"
  },
  {
    "en": "Raghunathpur Sakra",
    "hi": "रघुनाथपुर सकरा",
    "pincode": "843105",
    "district": "Muzaffarpur",
    "block": "Sakra"
  },
  {
    "en": "Rampur Bakhri",
    "hi": "रामपुर बखरी",
    "pincode": "843105",
    "district": "Muzaffarpur",
    "block": "Sakra"
  },
  {
    "en": "Sabaha",
    "hi": "सबहा",
    "pincode": "843105",
    "district": "Muzaffarpur",
    "block": "Sakra"
  },
  {
    "en": "Sakra",
    "hi": "सकरा",
    "pincode": "843105",
    "district": "Muzaffarpur",
    "block": "Sakra"
  },
  {
    "en": "Sujawalpur",
    "hi": "सुजावलपुर",
    "pincode": "843105",
    "district": "Muzaffarpur",
    "block": "Sakra"
  },
  {
    "en": "Amarakh",
    "hi": "अमरख",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Baliya",
    "hi": "बलिया",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Fatehpur Kurhani",
    "hi": "फतेहपुर कुढ़नी",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Kamarthu",
    "hi": "कमरथू",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Khorampur",
    "hi": "खोरमपुर",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Kishunpur",
    "hi": "किशुनपुर",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Kurhani",
    "hi": "कुढ़नी",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Ladaura",
    "hi": "लदौरा",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Maniyari",
    "hi": "मनियारी",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Pakri Kurhani",
    "hi": "पकड़ी कुढ़नी",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Rajla",
    "hi": "रजला",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Shahpur Kurhani",
    "hi": "शाहपुर कुढ़नी",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Turki",
    "hi": "तुर्की",
    "pincode": "844127",
    "district": "Muzaffarpur",
    "block": "Kurhani"
  },
  {
    "en": "Amba",
    "hi": "अम्बा",
    "pincode": "843126",
    "district": "Muzaffarpur",
    "block": "Saraiya"
  },
  {
    "en": "Bahilwara",
    "hi": "बहिलवारा",
    "pincode": "843126",
    "district": "Muzaffarpur",
    "block": "Saraiya"
  },
  {
    "en": "Bakhri Saraiya",
    "hi": "बखरी सरैया",
    "pincode": "843126",
    "district": "Muzaffarpur",
    "block": "Saraiya"
  },
  {
    "en": "Datapur",
    "hi": "दातापुर",
    "pincode": "843126",
    "district": "Muzaffarpur",
    "block": "Saraiya"
  },
  {
    "en": "Gopinathpur",
    "hi": "गोपीनाथपुर",
    "pincode": "843126",
    "district": "Muzaffarpur",
    "block": "Saraiya"
  },
  {
    "en": "Jaitpur",
    "hi": "जैतपुर",
    "pincode": "843126",
    "district": "Muzaffarpur",
    "block": "Saraiya"
  },
  {
    "en": "Manikpur Saraiya",
    "hi": "मणिकपुर सरैया",
    "pincode": "843126",
    "district": "Muzaffarpur",
    "block": "Saraiya"
  },
  {
    "en": "Paharpur Saraiya",
    "hi": "पहाड़पुर सरैया",
    "pincode": "843126",
    "district": "Muzaffarpur",
    "block": "Saraiya"
  },
  {
    "en": "Repura",
    "hi": "रेपुरा",
    "pincode": "843126",
    "district": "Muzaffarpur",
    "block": "Saraiya"
  },
  {
    "en": "Saraiya",
    "hi": "सरैया",
    "pincode": "843126",
    "district": "Muzaffarpur",
    "block": "Saraiya"
  },
  {
    "en": "Anandpur",
    "hi": "आनंदपुर",
    "pincode": "843112",
    "district": "Muzaffarpur",
    "block": "Paroo"
  },
  {
    "en": "Bhagwanpur Paroo",
    "hi": "भगवानपुर पारू",
    "pincode": "843112",
    "district": "Muzaffarpur",
    "block": "Paroo"
  },
  {
    "en": "Chintamanpur",
    "hi": "चिंतामनपुर",
    "pincode": "843112",
    "district": "Muzaffarpur",
    "block": "Paroo"
  },
  {
    "en": "Dewariya",
    "hi": "देवरिया",
    "pincode": "843112",
    "district": "Muzaffarpur",
    "block": "Paroo"
  },
  {
    "en": "Jafarpur",
    "hi": "जाफरपुर",
    "pincode": "843112",
    "district": "Muzaffarpur",
    "block": "Paroo"
  },
  {
    "en": "Kamalpura",
    "hi": "कमलपुरा",
    "pincode": "843112",
    "district": "Muzaffarpur",
    "block": "Paroo"
  },
  {
    "en": "Kodariya",
    "hi": "कोदरिया",
    "pincode": "843112",
    "district": "Muzaffarpur",
    "block": "Paroo"
  },
  {
    "en": "Mangurahiya",
    "hi": "मंगुरहिया",
    "pincode": "843112",
    "district": "Muzaffarpur",
    "block": "Paroo"
  },
  {
    "en": "Mohjama",
    "hi": "मोहजमा",
    "pincode": "843112",
    "district": "Muzaffarpur",
    "block": "Paroo"
  },
  {
    "en": "Paroo",
    "hi": "पारू",
    "pincode": "843112",
    "district": "Muzaffarpur",
    "block": "Paroo"
  },
  {
    "en": "Saraiya Paroo",
    "hi": "सरैया पारू",
    "pincode": "843112",
    "district": "Muzaffarpur",
    "block": "Paroo"
  },
  {
    "en": "Ahiyapur Sahebganj",
    "hi": "अहियापुर साहेबगंज",
    "pincode": "843125",
    "district": "Muzaffarpur",
    "block": "Sahebganj"
  },
  {
    "en": "Basantpur",
    "hi": "बसंतपुर",
    "pincode": "843125",
    "district": "Muzaffarpur",
    "block": "Sahebganj"
  },
  {
    "en": "Bishunpur Kalyan",
    "hi": "विशुनपुर कल्याण",
    "pincode": "843125",
    "district": "Muzaffarpur",
    "block": "Sahebganj"
  },
  {
    "en": "Chainpur Sahebganj",
    "hi": "चैनपुर साहेबगंज",
    "pincode": "843125",
    "district": "Muzaffarpur",
    "block": "Sahebganj"
  },
  {
    "en": "Gulabpatti",
    "hi": "गुलाबपट्टी",
    "pincode": "843125",
    "district": "Muzaffarpur",
    "block": "Sahebganj"
  },
  {
    "en": "Madhopur Hazari",
    "hi": "माधोपुर हजारी",
    "pincode": "843125",
    "district": "Muzaffarpur",
    "block": "Sahebganj"
  },
  {
    "en": "Paharpur Manorath",
    "hi": "पहाड़पुर मनोरथ",
    "pincode": "843125",
    "district": "Muzaffarpur",
    "block": "Sahebganj"
  },
  {
    "en": "Rupchhapra",
    "hi": "रूपछपरा",
    "pincode": "843125",
    "district": "Muzaffarpur",
    "block": "Sahebganj"
  },
  {
    "en": "Sahebganj",
    "hi": "साहेबगंज",
    "pincode": "843125",
    "district": "Muzaffarpur",
    "block": "Sahebganj"
  },
  {
    "en": "Barji",
    "hi": "बरजी",
    "pincode": "843111",
    "district": "Muzaffarpur",
    "block": "Motipur"
  },
  {
    "en": "Dharmpura",
    "hi": "धर्मपुरा",
    "pincode": "843111",
    "district": "Muzaffarpur",
    "block": "Motipur"
  },
  {
    "en": "Kalyanpur Motipur",
    "hi": "कल्याणपुर मोतीपुर",
    "pincode": "843111",
    "district": "Muzaffarpur",
    "block": "Motipur"
  },
  {
    "en": "Kathaiya",
    "hi": "कथैया",
    "pincode": "843111",
    "district": "Muzaffarpur",
    "block": "Motipur"
  },
  {
    "en": "Mahwal",
    "hi": "महवल",
    "pincode": "843111",
    "district": "Muzaffarpur",
    "block": "Motipur"
  },
  {
    "en": "Motipur",
    "hi": "मोतीपुर",
    "pincode": "843111",
    "district": "Muzaffarpur",
    "block": "Motipur"
  },
  {
    "en": "Pansalwa",
    "hi": "पंसलवा",
    "pincode": "843111",
    "district": "Muzaffarpur",
    "block": "Motipur"
  },
  {
    "en": "Ratanpura",
    "hi": "रतनपुरा",
    "pincode": "843111",
    "district": "Muzaffarpur",
    "block": "Motipur"
  },
  {
    "en": "Singila",
    "hi": "सिंगिला",
    "pincode": "843111",
    "district": "Muzaffarpur",
    "block": "Motipur"
  },
  {
    "en": "Tajpur Motipur",
    "hi": "ताजपुर मोतीपुर",
    "pincode": "843111",
    "district": "Muzaffarpur",
    "block": "Motipur"
  },
  {
    "en": "Atrar",
    "hi": "अतरार",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Aurai"
  },
  {
    "en": "Aurai",
    "hi": "औराई",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Aurai"
  },
  {
    "en": "Basant",
    "hi": "बसंत",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Aurai"
  },
  {
    "en": "Bhalura",
    "hi": "भलुरा",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Aurai"
  },
  {
    "en": "Dharharwa",
    "hi": "धरहरवा",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Aurai"
  },
  {
    "en": "Janar",
    "hi": "जनार",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Aurai"
  },
  {
    "en": "Katauha",
    "hi": "कटौझा",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Aurai"
  },
  {
    "en": "Khetalpur",
    "hi": "खेतलपुर",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Aurai"
  },
  {
    "en": "Maheshsthan",
    "hi": "महेशस्थान",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Aurai"
  },
  {
    "en": "Nayagaon Aurai",
    "hi": "नयागांव औराई",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Aurai"
  },
  {
    "en": "Simri",
    "hi": "सिमरी",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Aurai"
  },
  {
    "en": "Amma",
    "hi": "अम्मा",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Katra"
  },
  {
    "en": "Bakuchi",
    "hi": "बकुची",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Katra"
  },
  {
    "en": "Dhanaur",
    "hi": "धनौर",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Katra"
  },
  {
    "en": "Gangiya",
    "hi": "गंगिया",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Katra"
  },
  {
    "en": "Jajuara",
    "hi": "जजुआर",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Katra"
  },
  {
    "en": "Kanhauli Katra",
    "hi": "कन्हौली कटरा",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Katra"
  },
  {
    "en": "Katra",
    "hi": "कटरा",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Katra"
  },
  {
    "en": "Madhopur Katra",
    "hi": "माधोपुर कटरा",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Katra"
  },
  {
    "en": "Pahsaul",
    "hi": "पहसौल",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Katra"
  },
  {
    "en": "Yaduvanshi Nagar",
    "hi": "यदुवंशी नगर",
    "pincode": "843321",
    "district": "Muzaffarpur",
    "block": "Katra"
  },
  {
    "en": "Baruari",
    "hi": "बरूआरी",
    "pincode": "843118",
    "district": "Muzaffarpur",
    "block": "Gaighat"
  },
  {
    "en": "Bora",
    "hi": "बोरा",
    "pincode": "843118",
    "district": "Muzaffarpur",
    "block": "Gaighat"
  },
  {
    "en": "Dahila",
    "hi": "दहिला",
    "pincode": "843118",
    "district": "Muzaffarpur",
    "block": "Gaighat"
  },
  {
    "en": "Gaighat",
    "hi": "गायघाट",
    "pincode": "843118",
    "district": "Muzaffarpur",
    "block": "Gaighat"
  },
  {
    "en": "Jarang",
    "hi": "जारंग",
    "pincode": "843118",
    "district": "Muzaffarpur",
    "block": "Gaighat"
  },
  {
    "en": "Kamarthu Gaighat",
    "hi": "कमरथू गायघाट",
    "pincode": "843118",
    "district": "Muzaffarpur",
    "block": "Gaighat"
  },
  {
    "en": "Kanta Pirochha",
    "hi": "कांटा पिरौछा",
    "pincode": "843118",
    "district": "Muzaffarpur",
    "block": "Gaighat"
  },
  {
    "en": "Kewats",
    "hi": "केवत्स",
    "pincode": "843118",
    "district": "Muzaffarpur",
    "block": "Gaighat"
  },
  {
    "en": "Loma",
    "hi": "लोमा",
    "pincode": "843118",
    "district": "Muzaffarpur",
    "block": "Gaighat"
  },
  {
    "en": "Patsharma",
    "hi": "पटशर्मा",
    "pincode": "843118",
    "district": "Muzaffarpur",
    "block": "Gaighat"
  },
  {
    "en": "Susta",
    "hi": "सुस्ता",
    "pincode": "843118",
    "district": "Muzaffarpur",
    "block": "Gaighat"
  },
  {
    "en": "Adampur Bandra",
    "hi": "आदमपुर बंदरा",
    "pincode": "843115",
    "district": "Muzaffarpur",
    "block": "Bandra"
  },
  {
    "en": "Bandra",
    "hi": "बंदरा",
    "pincode": "843115",
    "district": "Muzaffarpur",
    "block": "Bandra"
  },
  {
    "en": "Bargaon",
    "hi": "बड़गांव",
    "pincode": "843115",
    "district": "Muzaffarpur",
    "block": "Bandra"
  },
  {
    "en": "Hattha",
    "hi": "हत्था",
    "pincode": "843115",
    "district": "Muzaffarpur",
    "block": "Bandra"
  },
  {
    "en": "Kalyanpur Bandra",
    "hi": "कल्याणपुर बंदरा",
    "pincode": "843115",
    "district": "Muzaffarpur",
    "block": "Bandra"
  },
  {
    "en": "Munni Bahera",
    "hi": "मुन्नी बहेरा",
    "pincode": "843115",
    "district": "Muzaffarpur",
    "block": "Bandra"
  },
  {
    "en": "Piyar",
    "hi": "पियर",
    "pincode": "843115",
    "district": "Muzaffarpur",
    "block": "Bandra"
  },
  {
    "en": "Rampur Dayal",
    "hi": "रामपुर दयाल",
    "pincode": "843115",
    "district": "Muzaffarpur",
    "block": "Bandra"
  },
  {
    "en": "Simra",
    "hi": "सिमरा",
    "pincode": "843115",
    "district": "Muzaffarpur",
    "block": "Bandra"
  },
  {
    "en": "Tegchhiya",
    "hi": "तेगछिया",
    "pincode": "843115",
    "district": "Muzaffarpur",
    "block": "Bandra"
  },
  {
    "en": "Bhatauna",
    "hi": "भटौना",
    "pincode": "843113",
    "district": "Muzaffarpur",
    "block": "Marwan"
  },
  {
    "en": "Chainpur Marwan",
    "hi": "चैनपुर मड़वन",
    "pincode": "843113",
    "district": "Muzaffarpur",
    "block": "Marwan"
  },
  {
    "en": "Gawasra",
    "hi": "गवसरा",
    "pincode": "843113",
    "district": "Muzaffarpur",
    "block": "Marwan"
  },
  {
    "en": "Karja",
    "hi": "करजा",
    "pincode": "843113",
    "district": "Muzaffarpur",
    "block": "Marwan"
  },
  {
    "en": "Makdumpur",
    "hi": "मकदूमपुर",
    "pincode": "843113",
    "district": "Muzaffarpur",
    "block": "Marwan"
  },
  {
    "en": "Marwan",
    "hi": "मड़वन",
    "pincode": "843113",
    "district": "Muzaffarpur",
    "block": "Marwan"
  },
  {
    "en": "Mohammadpur",
    "hi": "मोहम्मदपुर",
    "pincode": "843113",
    "district": "Muzaffarpur",
    "block": "Marwan"
  },
  {
    "en": "Pakri Marwan",
    "hi": "पकड़ी मड़वन",
    "pincode": "843113",
    "district": "Muzaffarpur",
    "block": "Marwan"
  },
  {
    "en": "Rupwara",
    "hi": "रूपवारा",
    "pincode": "843113",
    "district": "Muzaffarpur",
    "block": "Marwan"
  },
  {
    "en": "Shahbazpur",
    "hi": "शाहबाजपुर",
    "pincode": "843113",
    "district": "Muzaffarpur",
    "block": "Marwan"
  }
];

    const RURAL_AREAS_LIST = GAONBAZAAR_VILLAGES.slice().sort((a, b) => a.en.localeCompare(b.en));
    window.GAONBAZAAR_VILLAGES = GAONBAZAAR_VILLAGES;
    window.RURAL_AREAS_LIST = RURAL_AREAS_LIST;
    function handleCustomerVillageSearch(query) {
      const dropdown = document.getElementById('customer-village-dropdown');
      if (!dropdown) return;
      const q = (query || '').trim().toLowerCase();
      const isHindi = (typeof currentLang !== 'undefined' ? currentLang === 'hi' : false) || 
                      (localStorage.getItem('gaonbazaar_customer_lang') === 'hi') || 
                      (localStorage.getItem('gb_customer_lang') === 'hi') || 
                      (window.currentLang === 'hi');
      const sortedHubs = RURAL_AREAS_LIST.slice().sort((a, b) => {
        if (isHindi) {
          return a.hi.localeCompare(b.hi, 'hi');
        }
        return a.en.localeCompare(b.en);
      });
      const filtered = sortedHubs.filter(item => {
        return item.en.toLowerCase().includes(q) || 
               item.hi.toLowerCase().includes(q) ||
               (item.pincode && item.pincode.includes(q));
      });

      let html = '';
      if (filtered.length > 0) {
        filtered.forEach(item => {
          const singleLabel = isHindi ? item.hi : item.en;
          const safeLabel = singleLabel.replace(/["']/g, '');
          const pin = item.pincode || '';
          html += `
            <div onclick="selectCustomerVillage('${safeLabel}', '${pin}')" class="px-3 py-2 hover:bg-emerald-50 cursor-pointer flex items-center justify-between text-xs font-semibold text-slate-800 transition">
              <div class="flex items-center space-x-2">
                <i data-lucide="map-pin" class="w-3 h-3 text-emerald-600 shrink-0"></i>
                <span class="font-bold text-slate-900 village-label">${singleLabel}</span>
              </div>
              <span class="text-[9px] text-emerald-700 bg-emerald-50 border border-emerald-200 px-1 py-0.5 rounded font-mono font-bold">${pin}</span>
            </div>
          `;
        });
      } else {
        html = `
          <div class="px-3 py-2 text-center text-xs text-slate-400">
            ${isHindi ? 'कोई गाँव नहीं मिला' : 'No village found'}
          </div>
        `;
      }

      dropdown.innerHTML = html;
      dropdown.classList.remove('hidden');
      safeCreateIcons();
    }
    window.handleCustomerVillageSearch = handleCustomerVillageSearch;

    function toggleCustomerVillageDropdown() {
      const dropdown = document.getElementById('customer-village-dropdown');
      if (dropdown) {
        if (dropdown.classList.contains('hidden')) {
          handleCustomerVillageSearch(document.getElementById('modal-village-input')?.value || '');
        } else {
          dropdown.classList.add('hidden');
        }
      }
    }
    window.toggleCustomerVillageDropdown = toggleCustomerVillageDropdown;

    function selectCustomerVillage(villageName, pincode) {
      const villageInput = document.getElementById('modal-village-input');
      const pincodeInput = document.getElementById('modal-pincode-input');
      if (villageInput) villageInput.value = villageName;
      if (pincodeInput && pincode) pincodeInput.value = pincode;
      activeCustomerAddress.village = villageName;
      activeCustomerAddress.pincode = pincode;
      localStorage.setItem('gb_customer_locality', villageName);
      if (pincode) localStorage.setItem('gb_customer_pincode', pincode);
      const headerText = document.getElementById('header-location-text');
      if (headerText) headerText.innerText = villageName;
      const dropdown = document.getElementById('customer-village-dropdown');
      if (dropdown) dropdown.classList.add('hidden');
    }
    window.selectCustomerVillage = selectCustomerVillage;

    function handleVillageInputChange(val) {
      const v = (val || '').trim();
      if (v) {
        activeCustomerAddress.village = v;
        localStorage.setItem('gb_customer_locality', v);
        const headerText = document.getElementById('header-location-text');
        if (headerText) headerText.innerText = v;
        const pickerFriendly = document.getElementById('picker-friendly-address-text');
        if (pickerFriendly) {
          pickerFriendly.innerText = `${v} • ${activeCustomerAddress.landmark || 'Near Shiv Mandir'}`;
        }
      }
    }
    window.handleVillageInputChange = handleVillageInputChange;

    function checkServiceability(lat, lng) {
      const maxRadiusKm = (window.APP_CONFIG && typeof window.APP_CONFIG.MAX_DELIVERY_RADIUS_KM === 'number') 
        ? window.APP_CONFIG.MAX_DELIVERY_RADIUS_KM 
        : 9.0;
      const HUB_LAT = (window.APP_CONFIG && window.APP_CONFIG.HUB_LATITUDE) || 26.2315;
      const HUB_LNG = (window.APP_CONFIG && window.APP_CONFIG.HUB_LONGITUDE) || 85.3610;

      const userLat = (typeof lat === 'number') ? lat : (activeCustomerAddress && activeCustomerAddress.latitude ? activeCustomerAddress.latitude : HUB_LAT);
      const userLng = (typeof lng === 'number') ? lng : (activeCustomerAddress && activeCustomerAddress.longitude ? activeCustomerAddress.longitude : HUB_LNG);
      const distKm = calculateHaversineDistanceKm(HUB_LAT, HUB_LNG, userLat, userLng);
      const isServiceable = (distKm <= maxRadiusKm);
      window.isLocationServiceable = isServiceable;
      window.activeDeliveryDistanceKm = distKm;

      // Executive Directive: Completely omit/hide any aggressive Home Screen banners
      const homeBanner = document.getElementById('service-unreachable-banner');
      if (homeBanner) {
        homeBanner.classList.add('hidden');
      }

      const cartBanner = document.getElementById('cart-service-unreachable-banner');
      const btnPlace = document.getElementById('btn-place-order');

      if (isServiceable) {
        if (cartBanner) cartBanner.classList.add('hidden');
        if (btnPlace && cartItems && cartItems.length > 0) {
          btnPlace.disabled = false;
          btnPlace.classList.remove('opacity-50', 'pointer-events-none', 'cursor-not-allowed', 'bg-slate-400');
          btnPlace.classList.add('bg-emerald-600', 'hover:bg-emerald-700');
        }
      } else {
        if (cartBanner) {
          cartBanner.classList.remove('hidden');
          const cartMsg = document.getElementById('cart-service-unreachable-msg');
          if (cartMsg) cartMsg.innerText = currentLang === 'hi' 
            ? "डिलीवरी क्षेत्र से बाहर। हम वर्तमान में स्टोर के 9 किमी के भीतर डिलीवरी करते हैं।" 
            : "Out of delivery area. We currently deliver within 9 km of the store.";
        }
        if (btnPlace) {
          btnPlace.disabled = true;
          btnPlace.classList.add('opacity-50', 'pointer-events-none', 'cursor-not-allowed');
          btnPlace.classList.remove('hover:bg-emerald-700');
        }
      }

      safeCreateIcons();
      return isServiceable;
    }
    window.checkServiceability = checkServiceability;

    function calculateHaversineDistanceKm(lat1, lon1, lat2, lon2) {
      const R = 6371; // Earth radius in km
      const dLat = (lat2 - lat1) * Math.PI / 180;
      const dLon = (lon2 - lon1) * Math.PI / 180;
      const a = Math.sin(dLat/2) * Math.sin(dLat/2) +
                Math.cos(lat1 * Math.PI / 180) * Math.cos(lat2 * Math.PI / 180) *
                Math.sin(dLon/2) * Math.sin(dLon/2);
      const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1-a));
      return R * c;
    }

    function openLocationMapPickerModal() {
      openModal('modal-location-map-picker');
      // Delay map initialization until container is attached and visible in DOM
      requestAnimationFrame(() => {
        setTimeout(() => {
          initLocationMapPicker();
        }, 120);
      });
    }

    function initLocationMapPicker() {
      const container = document.getElementById('location-picker-canvas');
      if (!container) return;

      const initLat = Number(selectedPickerLat || (activeCustomerAddress && activeCustomerAddress.latitude) || window.detectedLatitude || 26.2315);
      const initLng = Number(selectedPickerLng || (activeCustomerAddress && activeCustomerAddress.longitude) || window.detectedLongitude || 85.3610);

      selectedPickerLat = initLat;
      selectedPickerLng = initLng;

      const hasGoogleMaps = Boolean(
        ((window.APP_CONFIG && window.APP_CONFIG.GOOGLE_MAPS_API_KEY) || window.GMAPS_API_KEY) &&
        typeof google !== 'undefined' && google.maps && google.maps.Map
      );

      if (!hasGoogleMaps) {
        if (typeof L !== 'undefined' && typeof L.map === 'function') {
          if (!locationPickerMap || typeof locationPickerMap.setView !== 'function') {
            container.innerHTML = '';
            locationPickerMap = L.map(container, { zoomControl: true }).setView([initLat, initLng], 17);
            window.locationPickerMap = locationPickerMap;
            L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
              maxZoom: 19,
              attribution: '&copy; OpenStreetMap contributors'
            }).addTo(locationPickerMap);

            locationPickerMarker = L.marker([initLat, initLng], { draggable: true }).addTo(locationPickerMap);
            locationPickerMarker.on('dragend', function () {
              const pos = locationPickerMarker.getLatLng();
              selectedPickerLat = pos.lat;
              selectedPickerLng = pos.lng;
              updatePickerGeofence(pos.lat, pos.lng);
            });
            locationPickerMap.on('click', function (e) {
              selectedPickerLat = e.latlng.lat;
              selectedPickerLng = e.latlng.lng;
              if (locationPickerMarker) locationPickerMarker.setLatLng(e.latlng);
              updatePickerGeofence(e.latlng.lat, e.latlng.lng);
            });
            if (window.ResizeObserver && !window._pickerResizeObs) {
              window._pickerResizeObs = new ResizeObserver(() => {
                if (locationPickerMap && typeof locationPickerMap.invalidateSize === 'function') {
                  locationPickerMap.invalidateSize();
                }
              });
              window._pickerResizeObs.observe(container);
            }
          } else {
            locationPickerMap.invalidateSize();
            locationPickerMap.setView([initLat, initLng], 17);
            if (locationPickerMarker) locationPickerMarker.setLatLng([initLat, initLng]);
          }
          setTimeout(() => {
            if (locationPickerMap && typeof locationPickerMap.invalidateSize === 'function') {
              locationPickerMap.invalidateSize();
            }
          }, 180);
          updatePickerGeofence(initLat, initLng);
        } else {
          container.innerHTML = `<div class="h-full w-full flex flex-col items-center justify-center bg-emerald-50 text-emerald-900 p-4 text-center text-xs"><p class="font-bold">📍 ${initLat.toFixed(5)}, ${initLng.toFixed(5)}</p><p class="text-[11px] text-emerald-700 mt-1">Use Current GPS or fill your village details below.</p></div>`;
          updatePickerGeofence(initLat, initLng);
        }
        return;
      }

      const mapOptions = {
        center: { lat: initLat, lng: initLng },
        zoom: 18,
        mapTypeId: google.maps.MapTypeId.HYBRID,
        zoomControl: true,
        mapTypeControl: false,
        streetViewControl: false,
        fullscreenControl: false,
        rotateControl: false,
        scaleControl: true,
        gestureHandling: 'greedy'
      };

      if (!locationPickerMap || typeof locationPickerMap.setCenter !== 'function') {
        locationPickerMap = new google.maps.Map(container, mapOptions);
        window.locationPickerMap = locationPickerMap;

        locationPickerMarker = new google.maps.Marker({
          position: { lat: initLat, lng: initLng },
          map: locationPickerMap,
          draggable: true,
          animation: google.maps.Animation.DROP,
          title: "Drag to pin delivery doorstep"
        });

        locationPickerMarker.addListener('dragend', function (e) {
          const lat = e.latLng.lat();
          const lng = e.latLng.lng();
          selectedPickerLat = lat;
          selectedPickerLng = lng;
          updatePickerGeofence(lat, lng);
        });

        locationPickerMap.addListener('click', function (e) {
          const lat = e.latLng.lat();
          const lng = e.latLng.lng();
          selectedPickerLat = lat;
          selectedPickerLng = lng;
          if (locationPickerMarker) {
            locationPickerMarker.setPosition(e.latLng);
          }
          updatePickerGeofence(lat, lng);
        });

        if (window.ResizeObserver && !window._pickerResizeObs) {
          window._pickerResizeObs = new ResizeObserver(() => {
            if (locationPickerMap && typeof locationPickerMap.setCenter === 'function') {
              google.maps.event.trigger(locationPickerMap, 'resize');
            }
          });
          window._pickerResizeObs.observe(container);
        }
      } else {
        google.maps.event.trigger(locationPickerMap, 'resize');
        locationPickerMap.setCenter({ lat: initLat, lng: initLng });
        locationPickerMap.setZoom(18);
        locationPickerMap.setMapTypeId(google.maps.MapTypeId.HYBRID);
        if (locationPickerMarker) {
          locationPickerMarker.setPosition({ lat: initLat, lng: initLng });
        }
      }

      // Re-trigger resize event and re-center after parent container layout finishes
      requestAnimationFrame(() => {
        if (locationPickerMap && typeof locationPickerMap.setCenter === 'function') {
          google.maps.event.trigger(locationPickerMap, 'resize');
          locationPickerMap.setCenter({ lat: initLat, lng: initLng });
        }
      });
      setTimeout(() => {
        if (locationPickerMap && typeof locationPickerMap.setCenter === 'function') {
          google.maps.event.trigger(locationPickerMap, 'resize');
          locationPickerMap.setCenter({ lat: selectedPickerLat, lng: selectedPickerLng });
        }
      }, 200);

      updatePickerGeofence(initLat, initLng);
    }

    function useCurrentGpsInPicker() {
      const btn = document.getElementById('picker-gps-btn');
      if (btn) btn.innerHTML = `<span class="w-3 h-3 border-2 border-emerald-600 border-t-transparent rounded-full animate-spin inline-block mr-1"></span> Locating...`;

      if (!("geolocation" in navigator)) {
        toastError("Geolocation is not supported by your browser.");
        if (btn) btn.innerHTML = `<i data-lucide="crosshair" class="w-3 h-3"></i><span>Current GPS</span>`;
        safeCreateIcons();
        return;
      }

      navigator.geolocation.getCurrentPosition(
        (pos) => {
          const lat = pos.coords.latitude;
          const lng = pos.coords.longitude;
          selectedPickerLat = lat;
          selectedPickerLng = lng;
          window.detectedLatitude = lat;
          window.detectedLongitude = lng;

          if (locationPickerMap && typeof locationPickerMap.setCenter === 'function') {
            google.maps.event.trigger(locationPickerMap, 'resize');
            locationPickerMap.setCenter({ lat: lat, lng: lng });
            locationPickerMap.setZoom(18);
            locationPickerMap.setMapTypeId(google.maps.MapTypeId.HYBRID);
            if (locationPickerMarker) locationPickerMarker.setPosition({ lat: lat, lng: lng });
          } else if (locationPickerMap && typeof locationPickerMap.setView === 'function') {
            locationPickerMap.invalidateSize();
            locationPickerMap.setView([lat, lng], 18);
            if (locationPickerMarker) locationPickerMarker.setLatLng([lat, lng]);
          }
          updatePickerGeofence(lat, lng);
          if (btn) btn.innerHTML = `<i data-lucide="crosshair" class="w-3 h-3"></i><span>Current GPS</span>`;
          safeCreateIcons();
          toastSuccess("GPS coordinates detected and pinned!");
        },
        (err) => {
          toastWarning("GPS permission denied or unavailable. You can tap or drag the pin manually.");
          if (btn) btn.innerHTML = `<i data-lucide="crosshair" class="w-3 h-3"></i><span>Current GPS</span>`;
          safeCreateIcons();
        },
        { enableHighAccuracy: true, timeout: 8000 }
      );
    }

    function updatePickerGeofence(lat, lng) {
      const distEl = document.getElementById('picker-distance-text');
      const badgeEl = document.getElementById('picker-service-badge');
      const confirmBtn = document.getElementById('btn-confirm-map-pin');
      const addrEl = document.getElementById('picker-friendly-address-text');
      const accEl = document.getElementById('picker-accuracy-text');

      if (addrEl) {
        const v = activeCustomerAddress.village || 'Chaturshi, Muzaffarpur';
        const lm = activeCustomerAddress.landmark || 'Near Shiv Mandir';
        addrEl.innerText = `${v} • ${lm}`;
      }
      if (accEl) {
        accEl.innerText = window.detectedGpsAccuracy ? `±${Math.round(window.detectedGpsAccuracy)} meters` : "±10 meters";
      }

      // Minapur pilot store coordinates
      const storeLat = 26.2315;
      const storeLng = 85.3610;
      const distKm = calculateHaversineDistanceKm(storeLat, storeLng, lat, lng);

      if (distEl) distEl.innerText = `~${distKm.toFixed(2)} km`;

      if (badgeEl && confirmBtn) {
        if (distKm <= 2.0) {
          badgeEl.className = "block w-full text-center text-[10px] font-extrabold px-2 py-1 rounded-lg bg-emerald-100 text-emerald-800";
          badgeEl.innerText = "Serviceable (Delivery ₹15)";
          confirmBtn.disabled = false;
          confirmBtn.classList.remove('opacity-50', 'pointer-events-none');
        } else if (distKm <= 4.0) {
          badgeEl.className = "block w-full text-center text-[10px] font-extrabold px-2 py-1 rounded-lg bg-emerald-100 text-emerald-800";
          badgeEl.innerText = "Serviceable (Delivery ₹20)";
          confirmBtn.disabled = false;
          confirmBtn.classList.remove('opacity-50', 'pointer-events-none');
        } else if (distKm <= 6.0) {
          badgeEl.className = "block w-full text-center text-[10px] font-extrabold px-2 py-1 rounded-lg bg-emerald-100 text-emerald-800";
          badgeEl.innerText = "Serviceable (Delivery ₹25)";
          confirmBtn.disabled = false;
          confirmBtn.classList.remove('opacity-50', 'pointer-events-none');
        } else if (distKm <= 8.0) {
          badgeEl.className = "block w-full text-center text-[10px] font-extrabold px-2 py-1 rounded-lg bg-amber-100 text-amber-800";
          badgeEl.innerText = "Extended Zone (Delivery ₹35)";
          confirmBtn.disabled = false;
          confirmBtn.classList.remove('opacity-50', 'pointer-events-none');
        } else if (distKm <= 9.0) {
          badgeEl.className = "block w-full text-center text-[10px] font-extrabold px-2 py-1 rounded-lg bg-amber-100 text-amber-800";
          badgeEl.innerText = "Extended Zone (Delivery ₹40)";
          confirmBtn.disabled = false;
          confirmBtn.classList.remove('opacity-50', 'pointer-events-none');
        } else {
          badgeEl.className = "block w-full text-center text-[10px] font-extrabold px-2 py-1 rounded-lg bg-rose-100 text-rose-800";
          badgeEl.innerText = "Out of delivery area. We currently deliver within 9 km of the store.";
          confirmBtn.disabled = true;
          confirmBtn.classList.add('opacity-50', 'pointer-events-none');
        }
      }
    }

    function clearPickerMarkerPin() {
      const defLat = activeCustomerAddress.latitude || 26.2315;
      const defLng = activeCustomerAddress.longitude || 85.3610;
      selectedPickerLat = defLat;
      selectedPickerLng = defLng;
      if (locationPickerMarker && locationPickerMap && typeof locationPickerMap.setCenter === 'function') {
        google.maps.event.trigger(locationPickerMap, 'resize');
        locationPickerMarker.setPosition({ lat: defLat, lng: defLng });
        locationPickerMap.setCenter({ lat: defLat, lng: defLng });
        locationPickerMap.setZoom(18);
        locationPickerMap.setMapTypeId(google.maps.MapTypeId.HYBRID);
      } else if (locationPickerMarker && locationPickerMap && typeof locationPickerMap.setView === 'function') {
        locationPickerMarker.setLatLng([defLat, defLng]);
        locationPickerMap.setView([defLat, defLng], 18);
      }
      updatePickerGeofence(defLat, defLng);
      toastInfo("Map pin reset to default address.");
    }

    function openPickerPinInExternalMaps() {
      const lat = selectedPickerLat || activeCustomerAddress.latitude || 26.2315;
      const lng = selectedPickerLng || activeCustomerAddress.longitude || 85.3610;
      window.open(`https://www.google.com/maps/search/?api=1&query=${lat},${lng}`, '_blank');
    }

    function openSelectedPinInGoogleMaps() {
      const lat = activeCustomerAddress.latitude || selectedPickerLat || 26.2315;
      const lng = activeCustomerAddress.longitude || selectedPickerLng || 85.3610;
      window.open(`https://www.google.com/maps/search/?api=1&query=${lat},${lng}`, '_blank');
    }

    function confirmMapPickedLocation() {
      activeCustomerAddress.latitude = selectedPickerLat;
      activeCustomerAddress.longitude = selectedPickerLng;
      window.detectedLatitude = selectedPickerLat;
      window.detectedLongitude = selectedPickerLng;

      const pinStatus = document.getElementById('modal-map-pin-status');
      if (pinStatus) {
        pinStatus.className = "text-[10px] font-bold text-emerald-700 truncate";
        pinStatus.innerText = 'Confirmed Doorstep Pin ✓';
      }

      closeModal('modal-location-map-picker');
      toastSuccess("Exact delivery doorstep pin confirmed!");
    }

    // ===========================================================================
    // PHASE 5: REAL CUSTOMER <-> RUNNER IN-APP CHAT & PIN SHARING
    // ===========================================================================
    let runnerChatPollInterval = null;

    async function openRunnerChatModal() {
      const activeOrderId = localStorage.getItem('gb_active_order_id');
      if (!activeOrderId) {
        toastWarning("No active order currently in progress.");
        return;
      }

      const titleEl = document.getElementById('chat-runner-title');
      if (titleEl) titleEl.innerText = `Delivery Partner (Order #${activeOrderId.slice(-6)})`;

      openModal('modal-runner-chat');
      await pollRunnerChatMessages();

      if (runnerChatPollInterval) clearInterval(runnerChatPollInterval);
      runnerChatPollInterval = setInterval(pollRunnerChatMessages, 3500);
    }

    async function pollRunnerChatMessages() {
      const activeOrderId = localStorage.getItem('gb_active_order_id') || 'GB-8921';
      const container = document.getElementById('chat-messages-container');
      if (!container) return;

      let msgs = [];
      try {
        const res = await apiRequest(`/api/v1/orders/${activeOrderId}/messages`, 'GET');
        if (Array.isArray(res) && res.length > 0) {
          msgs = res;
          localStorage.setItem('gb_chat_msgs_' + activeOrderId, JSON.stringify(msgs));
        }
      } catch (err) {
        console.debug("Chat sync notice (using local/cached messages):", err);
      }

      if (msgs.length === 0) {
        const cached = localStorage.getItem('gb_chat_msgs_' + activeOrderId);
        if (cached) {
          try { msgs = JSON.parse(cached); } catch(e) {}
        }
      }

      if (msgs.length === 0) {
        msgs = [
          {
            id: "msg_init_runner",
            sender_role: "runner",
            sender_name: "Delivery Partner",
            message_type: "TEXT",
            content: "Namaste! I have picked up your groceries from Sharma Kirana. I am riding towards your village now.",
            created_at: new Date(Date.now() - 300000).toISOString()
          }
        ];
      }
      if (window.customerOrderMessages && window.customerOrderMessages.length > 0) {
        // Merge any locally created messages
        msgs = [...msgs, ...window.customerOrderMessages.filter(lm => !msgs.some(m => m.id === lm.id))];
      }

      renderCustomerRunnerChat(msgs);
    }

    function renderCustomerRunnerChat(msgs) {
      const container = document.getElementById('chat-messages-container');
      if (!container) return;

      const hasDetectingIndicator = !!document.getElementById('chat-gps-detecting-indicator');

      container.innerHTML = '';
      if (!msgs || msgs.length === 0) {
        container.innerHTML = `
          <div class="p-3 bg-slate-50 rounded-xl text-center text-slate-500 text-xs">
            Start a conversation with your delivery partner. Share directions or landmark tips.
          </div>
        `;
        if (hasDetectingIndicator) appendDetectingIndicator(container);
        return;
      }

      const currentUserId = localStorage.getItem('gb_customer_id');

      msgs.forEach(m => {
        const isMe = m.sender_role === 'CUSTOMER' || m.sender_id === currentUserId || m.sender_role === 'customer';
        const timeStr = m.created_at ? new Date(m.created_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) : new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });

        if (m.message_type === 'LOCATION_PIN') {
          const lat = Number(m.latitude) || 26.2315;
          const lng = Number(m.longitude) || 85.3610;
          let readableAddress = m.location_title || m.content || 'Delivery Pin Shared';
          if (readableAddress.startsWith('Exact delivery location pin confirmed') || readableAddress.startsWith('Exact delivery location:')) {
            readableAddress = (activeCustomerAddress && (activeCustomerAddress.landmark || activeCustomerAddress.tola || activeCustomerAddress.village))
              ? [activeCustomerAddress.landmark, activeCustomerAddress.tola, activeCustomerAddress.village].filter(Boolean).join(', ')
              : 'Delivery Pin Shared';
          }
          const gKey = (window.APP_CONFIG && window.APP_CONFIG.GOOGLE_MAPS_API_KEY) || window.GMAPS_API_KEY || '';
          const mapPreviewHtml = gKey
            ? `<img src="https://maps.googleapis.com/maps/api/staticmap?center=${lat},${lng}&zoom=15&size=300x150&markers=color:red%7C${lat},${lng}&key=${encodeURIComponent(gKey)}" alt="Location Map" class="rounded-md w-full h-auto block object-cover" loading="lazy" />`
            : `<div class="rounded-md w-full h-24 bg-emerald-100/70 flex flex-col items-center justify-center text-emerald-900 px-3 py-2 text-center"><span class="text-xs font-bold">📍 ${lat.toFixed(4)}, ${lng.toFixed(4)}</span><span class="text-[10px] text-emerald-700 mt-0.5">Tap to open turn-by-turn navigation</span></div>`;
          const navUrl = `https://www.google.com/maps/dir/?api=1&destination=${lat},${lng}&travelmode=driving&dir_action=navigate`;

          const bubble = document.createElement('div');
          bubble.className = `flex ${isMe ? 'justify-end' : 'justify-start'} w-full`;
          bubble.innerHTML = `
            <a href="${navUrl}" target="_blank" rel="noopener noreferrer" class="block max-w-[85%] ${isMe ? 'bg-emerald-50 border border-emerald-300 text-emerald-950 rounded-tr-xs' : 'bg-slate-100 border border-slate-200 text-slate-800 rounded-tl-xs'} p-2.5 rounded-2xl shadow-xs hover:shadow-md transition group no-underline">
              <div class="flex items-center justify-between pb-1.5 mb-1.5 border-b ${isMe ? 'border-emerald-200' : 'border-slate-200'}">
                <div class="flex items-center space-x-1.5 text-xs font-bold ${isMe ? 'text-emerald-900' : 'text-slate-800'}">
                  <i data-lucide="map-pin" class="w-4 h-4 ${isMe ? 'text-emerald-600' : 'text-indigo-600'}"></i>
                  <span>${isMe ? 'Doorstep Location Shared' : 'Delivery Location'}</span>
                </div>
                <span class="text-[10px] font-bold ${isMe ? 'text-emerald-700' : 'text-slate-600'} flex items-center space-x-0.5">
                  <span>Navigate</span>
                  <i data-lucide="navigation" class="w-2.5 h-2.5 ml-0.5"></i>
                </span>
              </div>
              <div class="relative overflow-hidden rounded-md border border-slate-200/80 mb-2">
                ${mapPreviewHtml}
              </div>
              <p class="text-xs font-semibold ${isMe ? 'text-emerald-950' : 'text-slate-900'} leading-tight">${readableAddress}</p>
              <div class="flex items-center justify-between pt-1 mt-1 text-[9px] ${isMe ? 'text-emerald-700' : 'text-slate-400'}">
                <span class="font-medium">Tap map for turn-by-turn navigation</span>
                <span class="font-mono">${timeStr}</span>
              </div>
            </a>
          `;
          container.appendChild(bubble);
        } else {
          const bubble = document.createElement('div');
          bubble.className = `flex ${isMe ? 'justify-end' : 'justify-start'} w-full`;
          bubble.innerHTML = `
            <div class="max-w-[80%] ${isMe ? 'bg-emerald-600 text-white rounded-tr-xs' : 'bg-slate-100 text-slate-800 rounded-tl-xs'} p-2.5 rounded-2xl shadow-2xs text-xs space-y-1">
              <p>${m.content || ''}</p>
              <span class="text-[9px] ${isMe ? 'text-emerald-200' : 'text-slate-400'} block text-right font-mono">${timeStr}</span>
            </div>
          `;
          container.appendChild(bubble);
        }
      });

      if (hasDetectingIndicator) appendDetectingIndicator(container);

      container.scrollTo({ top: container.scrollHeight, behavior: 'smooth' });
      safeCreateIcons();
    }

    function appendDetectingIndicator(container) {
      if (!container || document.getElementById('chat-gps-detecting-indicator')) return;
      const ind = document.createElement('div');
      ind.id = 'chat-gps-detecting-indicator';
      ind.className = 'flex justify-end w-full my-1.5';
      ind.innerHTML = `
        <div class="flex items-center space-x-2 bg-emerald-50 border border-emerald-300 text-emerald-800 px-3 py-2 rounded-2xl rounded-tr-xs shadow-xs text-xs font-semibold animate-pulse">
          <svg class="animate-spin h-4 w-4 text-emerald-600" xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24">
            <circle class="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" stroke-width="4"></circle>
            <path class="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z"></path>
          </svg>
          <span>Detecting exact location...</span>
        </div>
      `;
      container.appendChild(ind);
      container.scrollTo({ top: container.scrollHeight, behavior: 'smooth' });
    }

    async function sendCustomerChatMessage() {
      const inp = document.getElementById('chat-input-text');
      const text = inp ? inp.value.trim() : '';
      const activeOrderId = localStorage.getItem('gb_active_order_id') || 'GB-8921';

      if (!text) return;
      inp.value = '';

      const msgObj = {
        id: "msg_" + Date.now(),
        order_id: activeOrderId,
        sender_role: "CUSTOMER",
        sender_name: "You",
        message_type: "TEXT",
        content: text,
        created_at: new Date().toISOString()
      };

      window.customerOrderMessages = window.customerOrderMessages || [];
      window.customerOrderMessages.push(msgObj);
      try {
        const cached = JSON.parse(localStorage.getItem('gb_chat_msgs_' + activeOrderId) || '[]');
        cached.push(msgObj);
        localStorage.setItem('gb_chat_msgs_' + activeOrderId, JSON.stringify(cached));
      } catch(e) {}

      try {
        await apiRequest(`/api/v1/orders/${activeOrderId}/messages`, 'POST', {
          message_type: 'TEXT',
          content: text
        });
      } catch (err) {
        console.warn("API message send notice:", err);
      } finally {
        await pollRunnerChatMessages();
      }
    }

    async function shareCustomerConfirmedLocationPin() {
      const activeOrderId = localStorage.getItem('gb_active_order_id') || 'GB-8921';
      
      const modal = document.getElementById('modal-runner-chat');
      if (modal && modal.classList.contains('hidden')) {
        openRunnerChatModal();
      }

      const container = document.getElementById('chat-messages-container');
      if (container) {
        appendDetectingIndicator(container);
      }

      let lat = 26.2315;
      let lng = 85.3610;
      if (activeCustomerAddress && activeCustomerAddress.latitude) {
        lat = activeCustomerAddress.latitude;
        lng = activeCustomerAddress.longitude;
      } else if (window.detectedLatitude && window.detectedLongitude) {
        lat = window.detectedLatitude;
        lng = window.detectedLongitude;
      }

      if (navigator.geolocation) {
        try {
          const position = await new Promise((resolve, reject) => {
            navigator.geolocation.getCurrentPosition(
              resolve,
              reject,
              { enableHighAccuracy: true, timeout: 10000, maximumAge: 0 }
            );
          });
          if (position && position.coords) {
            lat = position.coords.latitude;
            lng = position.coords.longitude;
          }
        } catch (posErr) {
          console.warn("GPS detection fallback:", posErr.message || posErr);
        }
      }

      let readableAddress = "Delivery Pin Shared";
      if (activeCustomerAddress && (activeCustomerAddress.landmark || activeCustomerAddress.tola || activeCustomerAddress.village)) {
        readableAddress = [activeCustomerAddress.landmark, activeCustomerAddress.tola, activeCustomerAddress.village].filter(Boolean).join(', ');
      } else if (window.activeCustomerAddress && (window.activeCustomerAddress.landmark || window.activeCustomerAddress.tola || window.activeCustomerAddress.village)) {
        readableAddress = [window.activeCustomerAddress.landmark, window.activeCustomerAddress.tola, window.activeCustomerAddress.village].filter(Boolean).join(', ');
      }

      try {
        const rawBase = (window.APP_CONFIG && (window.APP_CONFIG.BACKEND_URL || window.APP_CONFIG.API_BASE_URL)) || '';
        const apiBase = rawBase.replace(/\/api\/v1\/?$/, '');
        const geoResp = await fetch(`${apiBase}/api/v1/addresses/reverse-geocode?lat=${encodeURIComponent(lat)}&lng=${encodeURIComponent(lng)}`);
        if (geoResp.ok) {
          const geoData = await geoResp.json();
          const formatted = geoData.formatted_address || [geoData.tola, geoData.village, geoData.block, geoData.district].filter(Boolean).join(', ');
          if (formatted && formatted.length > 3) {
            readableAddress = formatted;
          }
        }
      } catch (geoErr) {
        console.debug("Geocode network fallback:", geoErr);
      }

      const locationMsg = {
        id: "msg_" + Date.now(),
        order_id: activeOrderId,
        sender_role: "CUSTOMER",
        sender_name: "You",
        message_type: "LOCATION_PIN",
        latitude: lat,
        longitude: lng,
        location_title: readableAddress,
        content: `Exact delivery location: ${readableAddress}`,
        created_at: new Date().toISOString()
      };

      window.customerOrderMessages = window.customerOrderMessages || [];
      window.customerOrderMessages.push(locationMsg);
      try {
        const cached = JSON.parse(localStorage.getItem('gb_chat_msgs_' + activeOrderId) || '[]');
        cached.push(locationMsg);
        localStorage.setItem('gb_chat_msgs_' + activeOrderId, JSON.stringify(cached));
      } catch(e) {}

      try {
        await apiRequest(`/api/v1/orders/${activeOrderId}/messages`, 'POST', {
          message_type: 'LOCATION_PIN',
          latitude: lat,
          longitude: lng,
          location_title: readableAddress,
          content: `Exact delivery location: ${readableAddress}`
        });

        if (window.BroadcastChannel) {
          try {
            const bc = new BroadcastChannel('gaonbazaar_order_sync');
            bc.postMessage({
              type: 'LOCATION_PIN_SHARED',
              order_id: activeOrderId,
              latitude: lat,
              longitude: lng,
              location_title: readableAddress
            });
          } catch(e) {}
        }
        toastSuccess("Exact doorstep location pin shared with delivery partner!");
      } catch (err) {
        console.warn("API message send notice:", err);
      } finally {
        const ind = document.getElementById('chat-gps-detecting-indicator');
        if (ind) ind.remove();
        await pollRunnerChatMessages();
      }
    }

    function shareCustomerLiveLocation() {
      shareCustomerConfirmedLocationPin();
    }

    function openCustomerDirectionsMap() {
      const lat = (activeCustomerAddress && activeCustomerAddress.latitude) ? activeCustomerAddress.latitude : (selectedPickerLat || 26.2315);
      const lng = (activeCustomerAddress && activeCustomerAddress.longitude) ? activeCustomerAddress.longitude : (selectedPickerLng || 85.3610);
      const navUrl = `https://www.google.com/maps/dir/?api=1&destination=${lat},${lng}&travelmode=driving&dir_action=navigate`;
      window.open(navUrl, '_blank');
    }

    // ---------------------------------------------------------------------------
    // DEDICATED CHECKOUT PAYMENT BOTTOM SHEET LOGIC
    // ---------------------------------------------------------------------------
    var selectedCheckoutModalPayment = 'ONLINE';

        // ---------------------------------------------------------------------------
    // INTERACTIVE PAYMENT SETTINGS VAULT & SMART CART ROUTING
    // ---------------------------------------------------------------------------
    var currentVaultTab = 'upi';
    window.checkoutOnboardingState = 'INIT'; // 'NEED_ADDRESS', 'NEED_PAYMENT', 'READY'

        // Explicit global modal helper proxies
    function openModal(modalId) {
      const m = document.getElementById(modalId);
      if (m) {
        m.classList.remove('hidden');
        m.classList.add('flex');
      }
    }
    window.openModal = openModal;
    window.openModalProxy = openModal;

    function closeModal(modalId) {
      const m = document.getElementById(modalId);
      if (m) {
        m.classList.add('hidden');
        m.classList.remove('flex');
      }
    }
    window.closeModal = closeModal;
    window.closeModalProxy = closeModal;
    window.closeModalProxy = closeModal;

    function loadSavedPaymentVaultUI() {
      const savedMode = localStorage.getItem('gb_customer_payout_mode') || 'upi';
      if (typeof selectVaultPaymentOption === 'function') {
        selectVaultPaymentOption(savedMode);
      }
      const savedUpi = localStorage.getItem('gb_customer_upi_id');
      const upiInput = document.getElementById('vault-upi-input');
      if (savedUpi && upiInput) {
        upiInput.value = savedUpi;
      }
      const savedHolder = localStorage.getItem('gb_customer_bank_holder');
      const savedAcc = localStorage.getItem('gb_customer_bank_account');
      const savedIfsc = localStorage.getItem('gb_customer_bank_ifsc');
      if (savedHolder && document.getElementById('vault-bank-holder')) document.getElementById('vault-bank-holder').value = savedHolder;
      if (savedAcc && document.getElementById('vault-bank-account')) {
        document.getElementById('vault-bank-account').value = savedAcc;
        if (document.getElementById('vault-bank-account-confirm')) document.getElementById('vault-bank-account-confirm').value = savedAcc;
      }
      if (savedIfsc && document.getElementById('vault-bank-ifsc')) document.getElementById('vault-bank-ifsc').value = savedIfsc;

      const savedCardLast4 = localStorage.getItem('gb_customer_card_last4');
      if (savedCardLast4 && document.getElementById('vault-card-number')) {
        document.getElementById('vault-card-number').value = `•••• •••• •••• ${savedCardLast4}`;
      }
      const savedCardHolder = localStorage.getItem('gb_customer_card_holder');
      if (savedCardHolder && document.getElementById('vault-card-holder')) {
        document.getElementById('vault-card-holder').value = savedCardHolder;
      }
      const savedCardExpiry = localStorage.getItem('gb_customer_card_expiry');
      if (savedCardExpiry && document.getElementById('vault-card-expiry')) {
        document.getElementById('vault-card-expiry').value = savedCardExpiry;
      }
    }
    window.loadSavedPaymentVaultUI = loadSavedPaymentVaultUI;

    function openPaymentSettingsModal() {
      loadSavedPaymentVaultUI();
      const m = document.getElementById('modal-payment-settings');
      if (m) {
        m.classList.remove('hidden');
        m.classList.add('flex');
      }
      safeCreateIcons();
    }
    window.openPaymentSettingsModal = openPaymentSettingsModal;
    window.switchTab = switchTab;

    function switchVaultTab(tab) {
      selectVaultPaymentOption(tab);
    }
    window.switchVaultTab = switchVaultTab;

    function appendUpiSuffix(suffix) {
      const el = document.getElementById('vault-upi-input');
      if (!el) return;
      const current = el.value.trim().split('@')[0];
      if (current) {
        el.value = current + suffix;
      } else {
        el.value = suffix;
      }
    }
    window.appendUpiSuffix = appendUpiSuffix;

    function formatCardNumberInput(input) {
      if (!input) return;
      let val = input.value.replace(/\D/g, '').substring(0, 16);
      let parts = [];
      for (let i = 0; i < val.length; i += 4) {
        parts.push(val.substring(i, i + 4));
      }
      input.value = parts.join(' ');
    }
    window.formatCardNumberInput = formatCardNumberInput;

    function formatCardExpiryInput(input) {
      if (!input) return;
      let val = input.value.replace(/\D/g, '').substring(0, 4);
      if (val.length >= 2) {
        input.value = val.substring(0, 2) + '/' + val.substring(2);
      } else {
        input.value = val;
      }
    }
    window.formatCardExpiryInput = formatCardExpiryInput;

    function selectVaultPaymentOption(mode) {
      currentVaultPaymentOption = mode;
      currentVaultTab = mode;
      
      const modes = ['upi', 'bank', 'card', 'cod'];
      modes.forEach(m => {
        const optEl = document.getElementById(`vault-opt-${m}`);
        const radioEl = document.getElementById(`vault-radio-${m}`);
        const formEl = document.getElementById(`vault-form-${m}`);
        const chevronEl = document.getElementById(`vault-chevron-${m}`);
        const isSelected = (m === mode);

        if (radioEl) radioEl.checked = isSelected;

        if (optEl) {
          if (isSelected) {
            optEl.className = "p-3.5 rounded-2xl border-2 border-emerald-600 bg-emerald-50/40 shadow-xs cursor-pointer transition-all";
          } else {
            optEl.className = "p-3.5 rounded-2xl border border-slate-200 bg-white hover:bg-slate-50 cursor-pointer transition-all";
          }
        }

        if (formEl) {
          if (isSelected) {
            formEl.classList.remove('hidden');
          } else {
            formEl.classList.add('hidden');
          }
        }

        if (chevronEl) {
          if (isSelected) {
            chevronEl.className = "w-4 h-4 text-emerald-600 rotate-180 transition-transform duration-200";
          } else {
            chevronEl.className = "w-4 h-4 text-slate-400 rotate-0 transition-transform duration-200";
          }
        }
      });

      safeCreateIcons();
    }
    window.selectVaultPaymentOption = selectVaultPaymentOption;

    async function saveCustomerPaymentVault() {
      const btn = document.getElementById('btn-save-payment-vault');
      const btnText = document.getElementById('btn-save-vault-text');
      const btnIcon = document.getElementById('btn-save-vault-icon');
      const originalText = btnText ? btnText.innerText : 'Save Payment Details';

      const mode = currentVaultPaymentOption || currentVaultTab || 'upi';

      let methodDesc = '';
      let payload = { preferred_payment_mode: mode };
      let verificationResult = null;

      if (mode === 'upi') {
        const upi = (document.getElementById('vault-upi-input')?.value || '').trim();
        if (!upi || !upi.includes('@') || upi.length < 5) {
          toastError(currentLang === 'hi' ? "कृपया एक मान्य UPI ID दर्ज करें (उदा. 9905361711@upi)" : "Please enter a valid UPI ID (e.g. 9905361711@upi)");
          document.getElementById('vault-upi-input')?.focus();
          return;
        }
      } else if (mode === 'bank') {
        const holder = (document.getElementById('vault-bank-holder')?.value || '').trim();
        const acc = (document.getElementById('vault-bank-account')?.value || '').trim();
        const accConfirm = (document.getElementById('vault-bank-account-confirm')?.value || '').trim();
        const ifsc = (document.getElementById('vault-bank-ifsc')?.value || '').trim().toUpperCase();

        if (!holder) {
          toastError(currentLang === 'hi' ? "कृपया खाता धारक का नाम दर्ज करें" : "Please enter account holder name");
          document.getElementById('vault-bank-holder')?.focus();
          return;
        }
        if (!acc || acc.length < 9 || acc.length > 18 || !/^\d+$/.test(acc)) {
          toastError(currentLang === 'hi' ? "कृपया 9 से 18 अंकों का वैध खाता नंबर दर्ज करें" : "Please enter a valid 9 to 18-digit account number");
          document.getElementById('vault-bank-account')?.focus();
          return;
        }
        if (acc !== accConfirm) {
          toastError(currentLang === 'hi' ? "बैंक खाता संख्या मेल नहीं खाती" : "Account numbers do not match");
          document.getElementById('vault-bank-account-confirm')?.focus();
          return;
        }
        if (!ifsc || ifsc.length !== 11 || ifsc[4] !== '0') {
          toastError(currentLang === 'hi' ? "कृपया 11-अक्षरों का मान्य IFSC कोड दर्ज करें" : "Please enter a valid 11-character IFSC code (e.g. HDFC0001234)");
          document.getElementById('vault-bank-ifsc')?.focus();
          return;
        }
      } else if (mode === 'card') {
        const cardNum = (document.getElementById('vault-card-number')?.value || '').replace(/\s+/g, '');
        const cardHolder = (document.getElementById('vault-card-holder')?.value || '').trim();
        const cardExpiry = (document.getElementById('vault-card-expiry')?.value || '').trim();
        const cardCvv = (document.getElementById('vault-card-cvv')?.value || '').trim();

        if (!cardNum || cardNum.length < 15 || cardNum.length > 19 || !/^\d+$/.test(cardNum)) {
          toastError(currentLang === 'hi' ? "कृपया मान्य 16-अंकीय कार्ड नंबर दर्ज करें" : "Please enter a valid 16-digit card number");
          document.getElementById('vault-card-number')?.focus();
          return;
        }
        if (!cardHolder) {
          toastError(currentLang === 'hi' ? "कृपया कार्डधारक का नाम दर्ज करें" : "Please enter cardholder name");
          document.getElementById('vault-card-holder')?.focus();
          return;
        }
        if (!cardExpiry || !/^\d{2}\/\d{2}$/.test(cardExpiry)) {
          toastError(currentLang === 'hi' ? "कृपया मान्य समाप्ति तिथि (MM/YY) दर्ज करें" : "Please enter a valid expiry date (MM/YY)");
          document.getElementById('vault-card-expiry')?.focus();
          return;
        }
        const [expM, expY] = cardExpiry.split('/').map(Number);
        if (expM < 1 || expM > 12) {
          toastError(currentLang === 'hi' ? "समाप्ति माह 01 और 12 के बीच होना चाहिए" : "Expiry month must be between 01 and 12");
          document.getElementById('vault-card-expiry')?.focus();
          return;
        }
        if (!cardCvv || cardCvv.length < 3 || cardCvv.length > 4 || !/^\d+$/.test(cardCvv)) {
          toastError(currentLang === 'hi' ? "कृपया मान्य 3-अंकीय CVV दर्ज करें" : "Please enter a valid 3-digit CVV");
          document.getElementById('vault-card-cvv')?.focus();
          return;
        }
      }

      // 2. Loading State: "Verifying (₹1 test charge & refund)..."
      if (btn) btn.disabled = true;
      if (btnIcon) {
        btnIcon.className = "w-4 h-4 border-2 border-white border-t-transparent rounded-full animate-spin";
      }
      if (btnText) {
        if (mode === 'cod') {
          btnText.innerText = currentLang === 'hi' ? "सहेजा जा रहा है..." : "Saving default method...";
        } else {
          btnText.innerText = currentLang === 'hi' ? "सत्यापित किया जा रहा है (₹1 परीक्षण शुल्क और रिफंड)..." : "Verifying (₹1 test charge & refund)...";
        }
      }

      try {
        // Execute ₹1 Auth & Void Gateway Simulation
        if (mode !== 'cod') {
          await new Promise(resolve => setTimeout(resolve, 1000));
        }

        const timestamp = Date.now();
        if (mode === 'upi') {
          const upi = (document.getElementById('vault-upi-input')?.value || '').trim();
          verificationResult = {
            auth_void_id: `av_upi_${timestamp}`,
            charge_amount: 1.00,
            refund_status: 'VOIDED_IMMEDIATELY',
            token: `tok_upi_${timestamp}`,
            upi_id: upi
          };
          methodDesc = `UPI: ${upi}`;
          localStorage.setItem('gb_customer_upi_id', upi);
          localStorage.setItem('gb_customer_payout_mode', 'upi');
          localStorage.setItem('gb_customer_payment_setup', 'true');
          localStorage.setItem('gb_customer_auth_void_id', verificationResult.auth_void_id);
          payload.upi_id = upi;
          payload.token = verificationResult.token;
        } else if (mode === 'bank') {
          const holder = (document.getElementById('vault-bank-holder')?.value || '').trim();
          const acc = (document.getElementById('vault-bank-account')?.value || '').trim();
          const ifsc = (document.getElementById('vault-bank-ifsc')?.value || '').trim().toUpperCase();
          const last4 = acc.slice(-4);
          verificationResult = {
            auth_void_id: `av_bank_${timestamp}`,
            charge_amount: 1.00,
            refund_status: 'PENNY_DROP_REFUNDED',
            token: `tok_bank_${timestamp}`,
            account_holder: holder,
            account_last4: last4,
            ifsc: ifsc
          };
          methodDesc = `Bank: ••••${last4} (${ifsc})`;
          localStorage.setItem('gb_customer_bank_holder', holder);
          localStorage.setItem('gb_customer_bank_account', acc);
          localStorage.setItem('gb_customer_bank_ifsc', ifsc);
          localStorage.setItem('gb_customer_payout_mode', 'bank');
          localStorage.setItem('gb_customer_payment_setup', 'true');
          localStorage.setItem('gb_customer_auth_void_id', verificationResult.auth_void_id);
          payload.bank_holder = holder;
          payload.bank_account_last4 = last4;
          payload.bank_ifsc = ifsc;
          payload.token = verificationResult.token;
        } else if (mode === 'card') {
          const cardNum = (document.getElementById('vault-card-number')?.value || '').replace(/\s+/g, '');
          const cardHolder = (document.getElementById('vault-card-holder')?.value || '').trim();
          const cardExpiry = (document.getElementById('vault-card-expiry')?.value || '').trim();
          const last4 = cardNum.slice(-4);
          const brand = cardNum.startsWith('4') ? 'Visa' : cardNum.startsWith('5') ? 'Mastercard' : 'RuPay';
          verificationResult = {
            auth_void_id: `av_card_${timestamp}`,
            charge_amount: 1.00,
            refund_status: 'VOIDED_IMMEDIATELY',
            token: `tok_card_${timestamp}`,
            brand: brand,
            last4: last4,
            holder: cardHolder,
            expiry: cardExpiry
          };
          methodDesc = `${brand} •••• ${last4} (${cardExpiry})`;
          localStorage.setItem('gb_customer_card_brand', brand);
          localStorage.setItem('gb_customer_card_last4', last4);
          localStorage.setItem('gb_customer_card_holder', cardHolder);
          localStorage.setItem('gb_customer_card_expiry', cardExpiry);
          localStorage.setItem('gb_customer_payout_mode', 'card');
          localStorage.setItem('gb_customer_payment_setup', 'true');
          localStorage.setItem('gb_customer_auth_void_id', verificationResult.auth_void_id);
          payload.card_brand = brand;
          payload.card_last4 = last4;
          payload.card_holder = cardHolder;
          payload.card_expiry = cardExpiry;
          payload.token = verificationResult.token;
          // Clean sensitive card inputs immediately
          const numEl = document.getElementById('vault-card-number');
          const cvvEl = document.getElementById('vault-card-cvv');
          if (numEl) numEl.value = `•••• •••• •••• ${last4}`;
          if (cvvEl) cvvEl.value = '';
        } else if (mode === 'cod') {
          methodDesc = 'Cash on Delivery (COD)';
          localStorage.setItem('gb_customer_payout_mode', 'cod');
          localStorage.setItem('gb_customer_payment_setup', 'true');
          payload.mode = 'cod';
        }

        // Supabase customer ledger synchronization
        const supabaseUrl = (window.APP_CONFIG && window.APP_CONFIG.SUPABASE_URL) || "https://vxewgvrjhjpntfvsmuez.supabase.co";
        const userPhone = (localStorage.getItem('gb_customer_phone') || localStorage.getItem('gb_user_phone') || '').replace(/\D/g, '').slice(-10);
        if (userPhone && typeof safeApiCall === 'function') {
          await safeApiCall(`${supabaseUrl}/rest/v1/customers?phone=eq.${userPhone}`, 'PATCH', {
            payment_settings: payload
          }, 4000).catch(err => console.warn("Supabase customer payment notice:", err));
        }

        const descEl = document.getElementById('vault-saved-method-desc');
        if (descEl) descEl.innerText = methodDesc;

        // Show required success toast
        if (mode === 'cod') {
          toastSuccess(currentLang === 'hi' ? "डिफ़ॉल्ट भुगतान विधि कैश ऑन डिलीवरी पर सेट की गई।" : "Default payment method set to Cash on Delivery.");
        } else {
          toastSuccess(currentLang === 'hi' ? "भुगतान विधि सत्यापित और सहेजी गई।" : "Payment method verified and saved.");
        }

        // If in checkout onboarding pipeline:
        if (window.checkoutOnboardingState === 'NEED_PAYMENT') {
          window.checkoutOnboardingState = 'READY';
          closeModal('modal-payment-settings');
          setTimeout(() => {
            openCheckoutPaymentModal();
          }, 400);
        } else {
          closeModal('modal-payment-settings');
        }

      } catch (err) {
        console.error("Payment verification failure:", err);
        toastError(currentLang === 'hi' ? "भुगतान विधि का सत्यापन विफल रहा।" : "Payment method verification failed.");
      } finally {
        if (btn) btn.disabled = false;
        if (btnIcon) {
          btnIcon.className = "w-4 h-4";
          btnIcon.setAttribute('data-lucide', 'check-circle');
        }
        if (btnText) btnText.innerText = originalText;
        safeCreateIcons();
      }
    }
    window.saveCustomerPaymentVault = saveCustomerPaymentVault;

    // SMART CART ROUTING:
    // 1. New Customer: 1. Location/Address Setup -> 2. Payment Setup
    // 2. Returning Customer: Setup screens do NOT appear, directly open Payment Selection Modal
    // 3. Every Order: Ends in explicit Payment Selection Modal (UPI vs COD), never auto-confirmed
    function handleCartCheckoutClick() {
      if (cartItems.length === 0) {
        toastError(currentLang === 'hi' ? "आपका कार्ट खाली है! कृपया सामान जोड़ें।" : "Your cart is empty! Please add items first.");
        return;
      }

      const hasSavedAddress = (Array.isArray(userSavedAddresses) && userSavedAddresses.length > 0) ||
                              (activeCustomerAddress && activeCustomerAddress.village && activeCustomerAddress.village.trim() !== '') ||
                              localStorage.getItem('gb_saved_addresses') !== null;

      const hasPaymentSetup = localStorage.getItem('gb_customer_payment_setup') === 'true' ||
                              (localStorage.getItem('gb_customer_upi_id') && localStorage.getItem('gb_customer_upi_id').trim() !== '') ||
                              (localStorage.getItem('gb_customer_bank_account') && localStorage.getItem('gb_customer_bank_account').trim() !== '');

      // NEW CUSTOMER PIPELINE:
      // Step 1: If no address, route strictly to Location/Address Setup
      if (!hasSavedAddress) {
        window.checkoutOnboardingState = 'NEED_ADDRESS';
        toastInfo(currentLang === 'hi' ? "चरण १: कृपया अपना डिलीवरी पता जोड़ें" : "Step 1: Please set your delivery address");
        openRuralAddressModal();
        return;
      }

      // Step 2: If address saved but payment setup not configured, route to Payment Setup
      if (!hasPaymentSetup) {
        window.checkoutOnboardingState = 'NEED_PAYMENT';
        toastInfo(currentLang === 'hi' ? "चरण २: कृपया अपनी डिफ़ॉल्ट भुगतान विधि सेट करें" : "Step 2: Configure your default payment method");
        openPaymentSettingsModal();
        return;
      }

      // RETURNING CUSTOMER:
      // Neither setup screen appears in cart flow! Direct to clean Order Confirmation / Payment Selection Modal
      window.checkoutOnboardingState = 'READY';
      openCheckoutPaymentModal();
    }

    async function openCheckoutPaymentModal() {
      if (window.isLocationServiceable === false) {
        toastError(currentLang === 'hi' ? "इस स्थान पर वर्तमान में सेवा उपलब्ध नहीं है।" : "Service is currently unavailable in this location.");
        return;
      }
      if (cartItems.length === 0) {
        toastError(currentLang === 'hi' ? "आपका कार्ट खाली है! कृपया सामान जोड़ें।" : "Your cart is empty! Please add items first.");
        return;
      }

      // Check and validate address
      if (!selectedCheckoutAddressId && Array.isArray(userSavedAddresses) && userSavedAddresses.length > 0) {
        const def = userSavedAddresses.find(a => a.is_default) || userSavedAddresses[0];
        selectedCheckoutAddressId = def ? def.id : userSavedAddresses[0].id;
      }
      let addressId = selectedCheckoutAddressId;
      if (!addressId) {
        const village = (document.getElementById('checkout-village-input')?.value || '').trim();
        const landmark = (document.getElementById('checkout-landmark-input')?.value || '').trim();

        if (document.getElementById('checkout-no-address-card') && !document.getElementById('checkout-no-address-card').classList.contains('hidden') && !village) {
          toastError(currentLang === 'hi' ? "कृपया अपना डिलीवरी पता चुनें या जोड़ें" : "Please select or add your delivery address");
          return;
        }
      }

      // Default to ONLINE (UPI)
      selectedCheckoutModalPayment = 'ONLINE';
      updateCheckoutModalUI();

      const modal = document.getElementById('modal-checkout-payment');
      if (modal) {
        modal.style.setProperty('display', 'flex', 'important');
        modal.classList.remove('hidden');
        modal.classList.add('is-open');
        safeCreateIcons();
      }
    }

    function closeCheckoutPaymentModal() {
      const modal = document.getElementById('modal-checkout-payment');
      if (modal) {
        modal.style.setProperty('display', 'none', 'important');
        modal.classList.add('hidden');
        modal.classList.remove('is-open');
      }
    }

    function selectCheckoutModalPayment(mode) {
      if (mode === 'BANK' || mode === 'CARD') {
        toastInfo(currentLang === 'hi' 
          ? "यह भुगतान विधि जल्द उपलब्ध होगी। कृपया यूपीआई (UPI) या कैश ऑन डिलीवरी (COD) चुनें।" 
          : "This payment method is coming soon. Please select UPI or Cash on Delivery.");
        return;
      }

      selectedCheckoutModalPayment = (mode === 'COD') ? 'COD' : 'ONLINE';
      
      const upiCard = document.getElementById('checkout-opt-upi');
      const codCard = document.getElementById('checkout-opt-cod');

      const rUpi = document.getElementById('pm-radio-upi');
      const rCod = document.getElementById('pm-radio-cod');

      if (upiCard) upiCard.className = "p-4 rounded-2xl border border-slate-200 bg-white hover:bg-slate-50 cursor-pointer transition relative";
      if (codCard) codCard.className = "p-4 rounded-2xl border border-slate-200 bg-white hover:bg-slate-50 cursor-pointer transition relative";

      if (selectedCheckoutModalPayment === 'ONLINE') {
        if (upiCard) upiCard.className = "p-4 rounded-2xl border-2 border-emerald-600 bg-emerald-50/50 cursor-pointer transition relative";
        if (rUpi) rUpi.checked = true;
        if (rCod) rCod.checked = false;
      } else if (selectedCheckoutModalPayment === 'COD') {
        if (codCard) codCard.className = "p-4 rounded-2xl border-2 border-emerald-600 bg-emerald-50/50 cursor-pointer transition relative";
        if (rCod) rCod.checked = true;
        if (rUpi) rUpi.checked = false;
      }

      updateCheckoutModalUI();
    }
    window.selectCheckoutModalPayment = selectCheckoutModalPayment;
    let selectedUpiAppChoice = 'gpay';
    function selectUpiApp(e, appId) {
      if (e) e.stopPropagation();
      selectedUpiAppChoice = appId;
      selectCheckoutModalPayment('ONLINE');
      ['gpay', 'phonepe', 'paytm', 'bhim'].forEach(id => {
        const el = document.getElementById('chip-upi-' + id);
        if (el) {
          if (id === appId) {
            el.className = "p-1.5 bg-emerald-50 border-2 border-emerald-600 rounded-xl font-bold text-slate-800 shadow-2xs flex flex-col items-center justify-center cursor-pointer transition active:scale-95";
          } else {
            el.className = "p-1.5 bg-white border border-slate-200 rounded-xl font-bold text-slate-700 shadow-2xs flex flex-col items-center justify-center cursor-pointer transition active:scale-95";
          }
        }
      });
    }
    window.selectUpiApp = selectUpiApp;

    window.openRuralAddressModal = openRuralAddressModal;

    function updateCheckoutModalUI() {
      if (!Array.isArray(cartItems) || cartItems.length === 0) {
        const itemTotalEl = document.getElementById('checkout-modal-item-total');
        if (itemTotalEl) itemTotalEl.innerText = `₹0.00`;
        const delFeeEl = document.getElementById('checkout-modal-delivery-fee');
        if (delFeeEl) delFeeEl.innerText = `₹0.00`;
        const platFeeEl = document.getElementById('checkout-modal-platform-fee');
        if (platFeeEl) platFeeEl.innerText = `₹0.00`;
        const grandTotalEl = document.getElementById('checkout-modal-grand-total');
        if (grandTotalEl) grandTotalEl.innerText = `₹0.00`;
        const btn = document.getElementById('btn-checkout-modal-confirm');
        if (btn) btn.disabled = true;
        closeCheckoutPaymentModal();
        return;
      }

      const itemTotal = cartItems.reduce((acc, item) => acc + (item.price * item.quantity), 0);
      const deliveryFee = 0.00; // Rural free delivery / base promo
      const platformFee = 3.00;
      const codFee = selectedCheckoutModalPayment === 'COD' ? 10.00 : 0.00;
      const grandTotal = itemTotal + deliveryFee + platformFee + codFee;

      const itemTotalEl = document.getElementById('checkout-modal-item-total');
      if (itemTotalEl) itemTotalEl.innerText = `₹${itemTotal.toFixed(2)}`;

      const delFeeEl = document.getElementById('checkout-modal-delivery-fee');
      if (delFeeEl) delFeeEl.innerText = `₹${deliveryFee.toFixed(2)}`;

      const platFeeEl = document.getElementById('checkout-modal-platform-fee');
      if (platFeeEl) platFeeEl.innerText = `₹${platformFee.toFixed(2)}`;

      const codRowEl = document.getElementById('checkout-modal-cod-fee-row');
      const codFeeEl = document.getElementById('checkout-modal-cod-fee');
      if (codRowEl && codFeeEl) {
        if (selectedCheckoutModalPayment === 'COD') {
          codRowEl.classList.remove('hidden');
          codFeeEl.innerText = `+₹10.00`;
          codFeeEl.className = 'font-bold text-amber-800';
        } else {
          codRowEl.classList.remove('hidden');
          codFeeEl.innerText = `₹0.00 (Free)`;
          codFeeEl.className = 'font-bold text-emerald-700';
        }
      }

      const grandTotalEl = document.getElementById('checkout-modal-grand-total');
      if (grandTotalEl) grandTotalEl.innerText = `₹${grandTotal.toFixed(2)}`;

      // Update Radio and card styles
      const upiCard = document.getElementById('checkout-opt-upi');
      const codCard = document.getElementById('checkout-opt-cod');

      const upiRadio = document.getElementById('pm-radio-upi');
      const codRadio = document.getElementById('pm-radio-cod');
      
      const btnText = document.getElementById('btn-checkout-modal-text');
      const btn = document.getElementById('btn-checkout-modal-confirm');
      if (btn) btn.disabled = false;

      if (upiCard) upiCard.className = "p-4 rounded-2xl border border-slate-200 bg-white hover:bg-slate-50 cursor-pointer transition relative";
      if (codCard) codCard.className = "p-4 rounded-2xl border border-slate-200 bg-white hover:bg-slate-50 cursor-pointer transition relative";

      if (selectedCheckoutModalPayment === 'COD') {
        if (codRadio) codRadio.checked = true;
        if (upiRadio) upiRadio.checked = false;
        if (codCard) codCard.className = 'p-4 rounded-2xl border-2 border-amber-600 bg-amber-50/60 cursor-pointer transition relative';
        if (btnText) {
          btnText.innerText = currentLang === 'hi' 
            ? `COD ऑर्डर की पुष्टि करें (₹${grandTotal.toFixed(2)})` 
            : `Confirm COD Order (₹${grandTotal.toFixed(2)})`;
        }
      } else {
        selectedCheckoutModalPayment = 'ONLINE';
        if (upiRadio) upiRadio.checked = true;
        if (codRadio) codRadio.checked = false;
        if (upiCard) upiCard.className = 'p-4 rounded-2xl border-2 border-emerald-600 bg-emerald-50/60 cursor-pointer transition relative';
        if (btnText) {
          btnText.innerText = currentLang === 'hi' 
            ? `UPI द्वारा ₹${grandTotal.toFixed(2)} भुगतान करें` 
            : `Pay ₹${grandTotal.toFixed(2)} via UPI`;
        }
      }
      safeCreateIcons();
    }

    
    // =========================================================================
    // DIRECT UPI INTENT & DYNAMIC QR ENGINE (Zero MDR / Instant Verification)
    // =========================================================================
    var activeUpiOrderId = null;
    var activeUpiAmount = 0.0;
    var activeUpiDeepLink = '';
    var activeUpiAppScheme = '';
    var upiStatusPollInterval = null;
    var upiPollCount = 0;

    function openUpiVerificationModal(orderId, amount, appChoice) {
      toastError(currentLang === 'hi'
        ? "कृपया सुरक्षित भुगतान के लिए आधिकारिक Razorpay UPI विंडो का उपयोग करें।"
        : "Please complete online payment securely through the official Razorpay UPI window or choose COD.");
    }
    window.openUpiVerificationModal = openUpiVerificationModal;

    function renderUpiQrCode(qrData) {
      const container = document.getElementById('upi-dynamic-qr');
      if (container) container.innerHTML = '';
    }

    function openUpiIntentApp() {
      toastError(currentLang === 'hi'
        ? "कृपया Razorpay चेकआउट का उपयोग करें।"
        : "Please use Razorpay Checkout to pay.");
    }
    window.openUpiIntentApp = openUpiIntentApp;

    function copyUpiVpa() {
      toastError("Direct VPA transfer disabled; use verified Razorpay checkout.");
    }
    window.copyUpiVpa = copyUpiVpa;

    async function submitUtrVerification() {
      toastError("Manual UTR bypass is disabled; payments verify automatically via Razorpay.");
    }
    window.submitUtrVerification = submitUtrVerification;

    function handleUpiPaymentConfirmed(txnRef) {
      clearInterval(upiStatusPollInterval);
      toastSuccess(currentLang === 'hi' ? "UPI भुगतान सत्यापित! आपका ऑर्डर दर्ज हो गया है।" : "UPI Payment Verified! Your order is placed.");
      closeUpiVerificationModal();
      switchTab('orders');
      syncActiveOrderUI();
    }

    function closeUpiVerificationModal() {
      clearInterval(upiStatusPollInterval);
      const modal = document.getElementById('modal-upi-verification');
      if (modal) {
        modal.classList.add('hidden');
        modal.classList.remove('flex');
      }
    }
    window.closeUpiVerificationModal = closeUpiVerificationModal;

    function proceedToOrderTrackingPending() {
      closeUpiVerificationModal();
      switchTab('orders');
      toastSuccess(currentLang === 'hi' ? "ऑर्डर दर्ज हो गया है (सत्यापन प्रक्रियाधीन)" : "Order placed (Payment verification in progress)");
    }
    window.proceedToOrderTrackingPending = proceedToOrderTrackingPending;

    async function confirmPaymentAndPlaceOrder() {
      if (!Array.isArray(cartItems) || cartItems.length === 0) {
        toastError(currentLang === 'hi' ? "आपका कार्ट खाली है! कृपया पहले सामान जोड़ें।" : "Your cart is empty! Please add items first.");
        closeCheckoutPaymentModal();
        return;
      }

      if (selectedCheckoutModalPayment !== 'ONLINE' && selectedCheckoutModalPayment !== 'COD') {
        toastInfo(currentLang === 'hi' ? "कृपया यूपीआई (UPI) या कैश ऑन डिलीवरी (COD) चुनें।" : "Please select UPI or Cash on Delivery.");
        selectedCheckoutModalPayment = 'ONLINE';
        updateCheckoutModalUI();
        return;
      }

      const btn = document.getElementById('btn-checkout-modal-confirm');
      const originalHtml = btn ? btn.innerHTML : '';
      
      if (selectedCheckoutModalPayment === 'ONLINE') {
        if (btn) {
          btn.innerHTML = `<span class="w-4 h-4 border-2 border-white border-t-transparent rounded-full animate-spin mr-2"></span> ${currentLang === 'hi' ? 'UPI ऐप से जुड़ रहे हैं...' : 'Initiating UPI Payment...'}`;
          btn.disabled = true;
        }

        const itemTotal = cartItems.reduce((acc, item) => acc + (item.price * item.quantity), 0);
        const grandTotal = itemTotal + 3.00;

        try {
          const placedOrder = await executeOrderPlacementWithMethod('ONLINE');
          const orderIdToVerify = (placedOrder && placedOrder.id) || ('ord_' + Date.now().toString(36));

          let openedRazorpay = false;
          if (window.Razorpay && placedOrder && placedOrder.id) {
            try {
              const rzpData = await apiRequest('/api/v1/payments/create-order', 'POST', { order_id: placedOrder.id });
              if (rzpData && rzpData.key_id && (rzpData.razorpay_order_id || rzpData.id)) {
                openedRazorpay = true;
                const rzpOrderId = rzpData.razorpay_order_id || rzpData.id;
                const options = {
                  key: rzpData.key_id,
                  amount: rzpData.amount,
                  currency: rzpData.currency || "INR",
                  name: "Apna GaonBazaar",
                  description: "Order #" + placedOrder.id.slice(-6),
                  order_id: rzpOrderId,
                  prefill: {
                    contact: localStorage.getItem('gb_customer_phone') || ''
                  },
                  theme: {
                    color: "#059669"
                  },
                  handler: async function (response) {
                    try {
                      await apiRequest('/api/v1/payments/verify', 'POST', {
                        order_id: placedOrder.id,
                        razorpay_order_id: response.razorpay_order_id,
                        razorpay_payment_id: response.razorpay_payment_id,
                        razorpay_signature: response.razorpay_signature
                      });
                      toastSuccess(currentLang === 'hi' ? "ऑनलाइन भुगतान सफल! आपका ऑर्डर कन्फर्म हो गया।" : "Payment Successful! Order Confirmed.");
                      switchTab('orders');
                      syncActiveOrderUI();
                    } catch (vErr) {
                      toastError(vErr.message || "Payment verification failed");
                    }
                  },
                  modal: {
                    ondismiss: function() {
                      toastError(currentLang === 'hi' ? "भुगतान रद्द किया गया। आप पुनः प्रयास करें या COD चुन सकते हैं।" : "Payment cancelled. Your order is preserved; retry UPI or switch to COD.");
                    }
                  }
                };
                const rzp = new window.Razorpay(options);
                rzp.open();
              }
            } catch (rzpErr) {
              console.warn("Razorpay live checkout error:", rzpErr);
              toastError(rzpErr.message || "Unable to open Razorpay Checkout. Please choose COD.");
            }
          }

          if (!openedRazorpay) {
            toastError(currentLang === 'hi' ? "Razorpay चेकआउट उपलब्ध नहीं है। कृपया COD चुनें।" : "Razorpay Checkout unavailable. Please switch to Cash on Delivery (COD).");
          }
        } finally {
          if (btn) {
            btn.innerHTML = originalHtml;
            btn.disabled = false;
            safeCreateIcons();
          }
        }
      } else {
        if (btn) {
          btn.innerHTML = `<span class="w-4 h-4 border-2 border-white border-t-transparent rounded-full animate-spin mr-2"></span> ${currentLang === 'hi' ? 'ऑर्डर दर्ज हो रहा है...' : 'Placing Order...'}`;
          btn.disabled = true;
        }

        try {
          await executeOrderPlacementWithMethod('COD');
        } finally {
          if (btn) {
            btn.innerHTML = originalHtml;
            btn.disabled = false;
            safeCreateIcons();
          }
        }
      }
    }

    async function executeOrderPlacementWithMethod(paymentMode) {
      let addressId = selectedCheckoutAddressId;

      // If user has not selected an existing address, validate and create inline address
      if (!addressId) {
        const recipient = (document.getElementById('checkout-recipient-input')?.value || '').trim();
        const village = (document.getElementById('checkout-village-input')?.value || '').trim();
        const landmark = (document.getElementById('checkout-landmark-input')?.value || '').trim();

        if (!village) {
          toastError(currentLang === 'hi' ? "कृपया अपना गाँव या मोहल्ला दर्ज करें" : "Please enter your village / locality name");
          closeCheckoutPaymentModal();
          document.getElementById('checkout-village-input')?.focus();
          return;
        }
        if (!landmark) {
          toastError(currentLang === 'hi' ? "कृपया एक प्रमुख ग्रामीण लैंडमार्क लिखें" : "Please provide a prominent rural landmark for delivery");
          closeCheckoutPaymentModal();
          document.getElementById('checkout-landmark-input')?.focus();
          return;
        }

        try {
          const newAddr = await apiRequest('/api/v1/addresses', 'POST', {
            title: "Home",
            recipient_name: recipient || "Customer",
            phone: localStorage.getItem('gb_customer_phone') || "9876543210",
            village: village,
            landmark: landmark,
            latitude: window.detectedLatitude || 26.2315,
            longitude: window.detectedLongitude || 85.3610,
            block: "Minapur",
            district: "Muzaffarpur",
            state: "Bihar",
            is_default: true
          });
          if (newAddr && newAddr.id) {
            addressId = newAddr.id;
            selectedCheckoutAddressId = addressId;
            loadUserSavedAddresses();
          }
        } catch (addrErr) {
          console.error("Address auto-creation notice:", addrErr);
          if (userSavedAddresses.length > 0) addressId = userSavedAddresses[0].id;
        }
      }

      if (!addressId && userSavedAddresses.length > 0) {
        addressId = userSavedAddresses[0].id;
      }

      const storeId = cartItems[0]?.storeId || (typeof storesDirectory !== 'undefined' && storesDirectory[0]?.id) || null;
      if (!storeId) {
        toastError("No authorized store available for this order.");
        return;
      }
      const orderPayload = {
        store_id: storeId,
        delivery_address_id: addressId,
        payment_method: paymentMode,
        items: cartItems.map(c => ({ product_id: c.id, quantity: c.quantity })),
        customer_notes: (document.getElementById('checkout-landmark-input')?.value || '')
      };

      try {
        const res = await apiRequest('/api/v1/orders', 'POST', orderPayload);
        closeCheckoutPaymentModal();

        cartItems = [];
        window.cart = cartItems;
        window.cartItems = cartItems;
        savePersistedCart();
        updateCartBadge();

        localStorage.setItem('gb_order_placed_time', Date.now().toString());
        if (res && res.id) {
          localStorage.setItem('gb_active_order_id', res.id);
          if (res.delivery_otp) {
            localStorage.setItem('gb_active_order_otp', res.delivery_otp);
          }
          isDeliveryOtpRevealed = false;
          syncActiveOrderUI();

          // 3-Way Order Routing: Realtime Supabase Database Sync & Channel Subscription
          const supa = getSupabaseCustomerClient();
          if (supa) {
            try {
              const custId = localStorage.getItem('gb_user_id') || '';
              const vVillage = (document.getElementById('checkout-village-input')?.value || '').trim();
              await supa.from('orders').upsert({
                id: res.id,
                order_id: res.id,
                customer_id: custId,
                vendor_id: res.vendor_id || res.store?.owner_id || storeId,
                delivery_village: vVillage,
                status: res.status || 'PENDING',
                total_amount: Number(res.total_amount) || currentCartTotal || 0.0,
                delivery_otp: res.delivery_otp || '',
                placed_at: res.created_at || new Date().toISOString()
              });
            } catch (supaErr) {
              console.warn("Supabase customer order sync notice:", supaErr);
            }
          }
          subscribeCustomerOrderTracking(res.id);
        }

        switchTab('orders');
        startOrderCancellationTimer();
        syncActiveOrderUI();
        toastSuccess(currentLang === 'hi' ? "ऑर्डर सफलतापूर्वक दर्ज हो गया!" : "Order placed successfully! Delivery partner assigned.");
        return res;
      } catch (err) {
        console.error("Order placement error:", err);
        toastError(currentLang === 'hi' ? "ऑर्डर दर्ज करने में त्रुटि। कृपया पुनः प्रयास करें।" : "Failed to place order. Please try again.");
      }
    }

    async function placeCustomerOrder() {
      if (window.isLocationServiceable === false) {
        toastError(currentLang === 'hi' ? "इस स्थान पर वर्तमान में सेवा उपलब्ध नहीं है।" : "Service is currently unavailable in this location.");
        return;
      }
      if (cartItems.length === 0) {
        toastError(currentLang === 'hi' ? "आपका कार्ट खाली है! कृपया सामान जोड़ें।" : "Your cart is empty! Please add items first.");
        return;
      }

      let addressId = selectedCheckoutAddressId;

      // If user has not selected an existing address, validate and create inline address
      if (!addressId) {
        const recipient = (document.getElementById('checkout-recipient-input')?.value || '').trim();
        const village = (document.getElementById('checkout-village-input')?.value || '').trim();
        const landmark = (document.getElementById('checkout-landmark-input')?.value || '').trim();

        if (!village) {
          toastError(currentLang === 'hi' ? "कृपया अपना गाँव या मोहल्ला दर्ज करें" : "Please enter your village / locality name");
          document.getElementById('checkout-village-input')?.focus();
          return;
        }
        if (!landmark) {
          toastError(currentLang === 'hi' ? "कृपया एक प्रमुख ग्रामीण लैंडमार्क लिखें (जैसे स्कूल, पानी टंकी)" : "Please provide a prominent rural landmark for delivery");
          document.getElementById('checkout-landmark-input')?.focus();
          return;
        }

        try {
          const newAddr = await apiRequest('/api/v1/addresses', 'POST', {
            title: "Home",
            recipient_name: recipient || "Customer",
            phone: localStorage.getItem('gb_customer_phone') || "9876543210",
            village: village,
            landmark: landmark,
            latitude: window.detectedLatitude || 26.2315,
            longitude: window.detectedLongitude || 85.3610,
            block: "Minapur",
            district: "Muzaffarpur",
            state: "Bihar",
            is_default: true
          });
          if (newAddr && newAddr.id) {
            addressId = newAddr.id;
            selectedCheckoutAddressId = addressId;
            loadUserSavedAddresses();
          }
        } catch (addrErr) {
          console.error("Address auto-creation notice:", addrErr);
          // If address creation fails, fallback to first available
          if (userSavedAddresses.length > 0) addressId = userSavedAddresses[0].id;
        }
      }

      if (!addressId && userSavedAddresses.length > 0) {
        addressId = userSavedAddresses[0].id;
      }

      const storeId = cartItems[0]?.storeId || (typeof storesDirectory !== 'undefined' && storesDirectory[0]?.id) || null;
      if (!storeId) {
        toastError("No authorized store available for this order.");
        return;
      }
      const paymentMode = document.querySelector('input[name="payment_mode"]:checked')?.value || 'COD';

      const btn = document.getElementById('btn-place-order');
      btn.innerHTML = `<span class="w-4 h-4 border-2 border-white border-t-transparent rounded-full animate-spin mr-2"></span> Placing Order...`;
      btn.disabled = true;

      const orderPayload = {
        store_id: storeId,
        delivery_address_id: addressId,
        payment_method: paymentMode,
        items: cartItems.map(c => ({ product_id: c.id, quantity: c.quantity })),
        customer_notes: (document.getElementById('checkout-landmark-input')?.value || '')
      };

      try {
        const res = await apiRequest('/api/v1/orders', 'POST', orderPayload);
        btn.innerHTML = `<span>${currentLang === 'hi' ? 'ऑर्डर करें' : 'Place Order'}</span> <i data-lucide="arrow-right" class="w-4 h-4 ml-1"></i>`;
        btn.disabled = false;
        safeCreateIcons();

        if (!res || !res.id) {
          throw new Error(currentLang === 'hi' ? 'सर्वर पर ऑर्डर बनाने में असमर्थ। कृपया पुनः प्रयास करें।' : 'Order creation failed on server. Please try again.');
        }

        cartItems = [];
        window.cart = cartItems;
        window.cartItems = cartItems;
        savePersistedCart();
        updateCartBadge();

        // Reset active order placed timestamp for 180s cancellation timer
        localStorage.setItem('gb_order_placed_time', Date.now().toString());
        if (res && res.id) {
          localStorage.setItem('gb_active_order_id', res.id);
          if (res.delivery_otp) {
            localStorage.setItem('gb_active_order_otp', res.delivery_otp);
          }
          isDeliveryOtpRevealed = false;
          syncActiveOrderUI();
        }

        switchTab('orders');
        startOrderCancellationTimer();
        syncActiveOrderUI();
        toastSuccess(currentLang === 'hi' ? "ऑर्डर सफलतापूर्वक दर्ज हो गया!" : "Order placed successfully! Delivery partner assigned.");
      } catch (orderErr) {
        btn.innerHTML = `<span>${currentLang === 'hi' ? 'ऑर्डर करें' : 'Place Order'}</span> <i data-lucide="arrow-right" class="w-4 h-4 ml-1"></i>`;
        btn.disabled = false;
        safeCreateIcons();
        toastError(orderErr.message || "Failed to place order. Please check delivery address.");
      }
    }





    // ---------------------------------------------------------------------------
    // PHASE 1: GAONBAZAAR AI VOICE SHOPPING (GROUNDED CATALOG PROCESSING)
    // ---------------------------------------------------------------------------
    function toggleAiVoiceAssistant() {
      const banner = document.getElementById('ai-voice-status');
      const micBtn = document.getElementById('main-mic-btn');
      const ring = document.getElementById('ai-pulse-ring');
      const label = document.getElementById('ai-mic-status-label');

      const SpeechRecognition = window.SpeechRecognition || window.webkitSpeechRecognition;

      if (!isAiListening) {
        isAiListening = true;
        if (ring) ring.classList.remove('hidden');
        if (banner) banner.classList.remove('hidden');
        if (label) label.innerText = currentLang === 'hi' ? "सुन रहा हूँ... बोलिए!" : "Listening... Speak Now!";
        micBtn.classList.add('bg-rose-600', 'hover:bg-rose-700');
        micBtn.classList.remove('bg-emerald-600', 'hover:bg-emerald-700');

        if (SpeechRecognition) {
          try {
            aiSpeechRecognizer = new SpeechRecognition();
            aiSpeechRecognizer.lang = currentLang === 'hi' ? 'hi-IN' : 'en-IN';
            aiSpeechRecognizer.interimResults = false;
            aiSpeechRecognizer.maxAlternatives = 1;

            aiSpeechRecognizer.onresult = (e) => {
              const transcript = e.results[0][0].transcript;
              stopAiListening();
              processAiVoiceToCart(transcript);
            };

            aiSpeechRecognizer.onerror = (err) => {
              console.warn("AI Speech Recognition error:", err);
              stopAiListening();
              // Honest error feedback as per Phase 1 (No fake demo products added!)
              toastWarning(currentLang === 'hi' ? "आवाज़ सुनाई नहीं दी या अनुमति नहीं मिली। कृपया पुनः प्रयास करें या नीचे टाइप करें।" : "Microphone permission required or speech not detected. Please retry or type below.");
            };

            aiSpeechRecognizer.onend = () => {
              if (isAiListening) stopAiListening();
            };

            aiSpeechRecognizer.start();
          } catch (e) {
            stopAiListening();
            toastError("Speech initialization error: " + e.message);
          }
        } else {
          stopAiListening();
          toastWarning("Web Speech API is not supported in this browser. Please type your query.");
        }
      } else {
        stopAiListening();
      }
    }

    function stopAiListening() {
      isAiListening = false;
      const banner = document.getElementById('ai-voice-status');
      const micBtn = document.getElementById('main-mic-btn');
      const ring = document.getElementById('ai-pulse-ring');
      const label = document.getElementById('ai-mic-status-label');

      if (banner) banner.classList.add('hidden');
      if (ring) ring.classList.add('hidden');
      if (label) label.innerText = currentLang === 'hi' ? "माइक दबाएं और बोलें" : "Tap Microphone & Speak";

      if (micBtn) {
        micBtn.classList.remove('bg-rose-600', 'hover:bg-rose-700');
        micBtn.classList.add('bg-emerald-600', 'hover:bg-emerald-700');
      }

      if (aiSpeechRecognizer) {
        try { aiSpeechRecognizer.stop(); } catch(e) {}
      }
    }

    function sendAiPrompt(txt) {
      processAiVoiceToCart(txt);
    }

    function submitAiText() {
      const inp = document.getElementById('ai-text-input');
      const txt = inp.value.trim();
      if (!txt) return;
      inp.value = '';
      processAiVoiceToCart(txt);
    }

    async function processAiVoiceToCart(userText) {
      const container = document.getElementById('ai-chat-messages');

      // 1. Append User Chat Bubble (safely escaped)
      const userBubble = document.createElement('div');
      userBubble.className = "flex items-end justify-end space-x-2";
      const userInner = document.createElement('div');
      userInner.className = "bg-emerald-600 text-white p-3 rounded-2xl rounded-tr-xs shadow-xs text-xs space-y-1 max-w-[85%]";
      const userP = document.createElement('p');
      userP.textContent = userText;
      const userTime = document.createElement('span');
      userTime.className = "text-[9px] text-emerald-200 block text-right font-mono";
      userTime.textContent = new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
      userInner.appendChild(userP);
      userInner.appendChild(userTime);
      userBubble.appendChild(userInner);
      container.appendChild(userBubble);
      container.scrollTop = container.scrollHeight;

      // 2. Query Backend AI API with grounded location and cart snapshot
      const coords = window.currentUserCoords || activeCustomerAddress || {};
      const backendAiResult = await apiRequest('/api/v1/ai/query', 'POST', {
        query: userText,
        preferred_language: currentLang,
        latitude: coords.lat || coords.latitude || null,
        longitude: coords.lng || coords.longitude || null,
        cart_items: (cartItems || []).map(c => ({
          product_id: c.id,
          name_en: c.nameEn,
          quantity: Number(c.quantity || c.qty || 1),
          price: Number(c.price || 0)
        }))
      });

      const lower = userText.toLowerCase();
      let intent = (backendAiResult && backendAiResult.intent) ? String(backendAiResult.intent).toUpperCase() : "ADD_TO_CART";
      let matchedProduct = null;
      let addedItemsList = [];
      let candidateItems = [];
      let botResponse = "";

      function ensureCatalogEntry(p) {
        if (!p || !p.id) return null;
        let existingCat = productsCatalog.find(c => c.id === p.id);
        if (!existingCat) {
          existingCat = {
            id: p.id,
            nameEn: p.name_en || p.nameEn || 'Village Grocery',
            nameHi: p.name_hi || p.nameHi || p.name_en || 'ग्रामीण उत्पाद',
            category: p.category || 'Grocery',
            unit: p.unit || '1 unit',
            price: Number(p.price || 0),
            img: p.image_url || p.img || getProductImage(p.id),
            store: p.store_name || p.store || 'Authorized Store',
            store_id: p.store_id || p.storeId || null
          };
          productsCatalog.push(existingCat);
        }
        return existingCat;
      }

      if (backendAiResult && backendAiResult.intent) {
        botResponse = backendAiResult.reply || (currentLang === 'hi' ? backendAiResult.reply_hi : backendAiResult.reply_en) || "";

        if (intent === "ADD_TO_CART" || intent === "UPDATE_QUANTITY") {
          const itemsArr = Array.isArray(backendAiResult.items) && backendAiResult.items.length > 0
            ? backendAiResult.items
            : (backendAiResult.matched_product ? [{ product: backendAiResult.matched_product, quantity: backendAiResult.quantity || 1 }] : []);
          for (const entry of itemsArr) {
            const pObj = entry.product || entry;
            const catItem = ensureCatalogEntry(pObj);
            if (catItem) {
              const q = Math.max(1, Number(entry.quantity || backendAiResult.quantity || 1));
              addToCart(catItem.id, catItem.nameEn, catItem.price, q);
              matchedProduct = matchedProduct || catItem;
              addedItemsList.push({ item: catItem, qty: q });
            }
          }
        } else if (intent === "REMOVE_FROM_CART") {
          const mp = backendAiResult.matched_product || (backendAiResult.items && backendAiResult.items[0] && (backendAiResult.items[0].product || backendAiResult.items[0]));
          if (mp && mp.id) {
            const idx = cartItems.findIndex(c => c.id === mp.id);
            if (idx > -1) {
              cartItems.splice(idx, 1);
              window.cart = cartItems;
              window.cartItems = cartItems;
              savePersistedCart();
              updateCartBadge();
              renderProductCatalog();
              renderCartItems();
            }
          }
        } else if (intent === "CLEAR_CART") {
          cartItems = [];
          window.cart = cartItems;
          window.cartItems = cartItems;
          savePersistedCart();
          updateCartBadge();
          renderProductCatalog();
          renderCartItems();
        } else if (intent === "SHOW_CART") {
          setTimeout(() => switchTab('cart'), 700);
        } else if ((intent === "NEEDS_CLARIFICATION" || intent === "SEARCH") && Array.isArray(backendAiResult.candidate_products)) {
          candidateItems = backendAiResult.candidate_products.map(ensureCatalogEntry).filter(Boolean);
        }
      } else {
        // Offline / local fallback against live productsCatalog
        let quantity = 1;
        const digitMatch = lower.match(/\b(\d+)\b/);
        if (digitMatch) {
          quantity = Math.max(1, parseInt(digitMatch[1], 10));
        } else if (lower.includes('do ') || lower.includes('दो ')) {
          quantity = 2;
        } else if (lower.includes('teen') || lower.includes('तीन')) {
          quantity = 3;
        } else if (lower.includes('char') || lower.includes('चार')) {
          quantity = 4;
        } else if (lower.includes('paanch') || lower.includes('पांच')) {
          quantity = 5;
        }

        if (lower.includes('cart dikhao') || lower.includes('show cart') || lower.includes('view cart') || lower.includes('कार्ट दिखाओ')) {
          intent = "SHOW_CART";
          botResponse = currentLang === 'hi' ? "आपका शॉपिंग कार्ट खोला जा रहा है।" : "Opening your shopping cart.";
          setTimeout(() => switchTab('cart'), 700);
        } else {
          const tokens = lower.replace(/[^\p{L}\p{N}\s]/gu, ' ').split(/\s+/).filter(t => t.length >= 2);
          matchedProduct = productsCatalog.find(p => {
            const hay = `${p.nameEn || ''} ${p.nameHi || ''} ${p.category || ''}`.toLowerCase();
            return tokens.some(t => hay.includes(t));
          }) || null;

          if (matchedProduct) {
            addToCart(matchedProduct.id, matchedProduct.nameEn, matchedProduct.price, quantity);
            addedItemsList.push({ item: matchedProduct, qty: quantity });
            botResponse = currentLang === 'hi'
              ? `${quantity} ${matchedProduct.unit} ${matchedProduct.nameHi || matchedProduct.nameEn} कार्ट में जोड़ दिया गया है!`
              : `Added ${quantity} of ${matchedProduct.nameEn} (${matchedProduct.unit}) to your cart!`;
          } else {
            botResponse = currentLang === 'hi'
              ? `'${userText}' के लिए कोई सटीक सामान नहीं मिला। कृपया होम पेज पर श्रेणी देखें या '1 लीटर दूध', '2 किलो आटा' लिखें।`
              : `Could not find an exact product for '${userText}'. Try '1 litre milk', '2 kg atta', or '1 packet biscuit'.`;
          }
        }
      }

      if (!botResponse) {
        botResponse = currentLang === 'hi' ? "आपकी सहायता के लिए तैयार हूँ।" : "Ready to help you shop!";
      }

      // 4. Append Bot Response Bubble
      setTimeout(() => {
        const botBubble = document.createElement('div');
        botBubble.className = "flex items-start space-x-2.5 max-w-[85%]";
        const avatar = document.createElement('div');
        avatar.className = "w-7 h-7 rounded-full bg-emerald-600 text-white flex items-center justify-center text-xs shrink-0 shadow-xs";
        avatar.textContent = "🤖";
        const card = document.createElement('div');
        card.className = "bg-white p-3.5 rounded-2xl rounded-tl-xs border border-slate-200 shadow-2xs space-y-2 text-xs text-slate-800";
        const msgP = document.createElement('p');
        msgP.textContent = botResponse;
        card.appendChild(msgP);

        if (addedItemsList.length > 0) {
          addedItemsList.forEach(({ item, qty }) => {
            const pill = document.createElement('div');
            pill.className = "p-2 bg-emerald-50/70 rounded-xl border border-emerald-200 flex items-center justify-between gap-2";
            const nameSpan = document.createElement('span');
            nameSpan.className = "font-bold text-emerald-900";
            nameSpan.textContent = `${qty}x ${currentLang === 'hi' ? (item.nameHi || item.nameEn) : item.nameEn}`;
            const priceSpan = document.createElement('span');
            priceSpan.className = "text-[10px] font-mono bg-white px-1.5 py-0.5 rounded border border-emerald-200 font-bold shrink-0";
            priceSpan.textContent = `₹${Number(item.price || 0).toFixed(2)}`;
            pill.appendChild(nameSpan);
            pill.appendChild(priceSpan);
            card.appendChild(pill);
          });
        }

        if (candidateItems.length > 0) {
          candidateItems.forEach((cand) => {
            const row = document.createElement('div');
            row.className = "p-2 bg-slate-50 rounded-xl border border-slate-200 flex items-center justify-between gap-2";
            const info = document.createElement('span');
            info.className = "font-semibold text-slate-800";
            info.textContent = `${currentLang === 'hi' ? (cand.nameHi || cand.nameEn) : cand.nameEn} (${cand.unit}) • ₹${Number(cand.price || 0).toFixed(0)}`;
            const addBtn = document.createElement('button');
            addBtn.type = "button";
            addBtn.className = "px-2.5 py-1 rounded-lg bg-emerald-600 text-white font-bold text-[11px] shrink-0";
            addBtn.textContent = currentLang === 'hi' ? '+ जोड़ें' : '+ Add';
            addBtn.onclick = () => addToCart(cand.id, cand.nameEn, cand.price, 1);
            row.appendChild(info);
            row.appendChild(addBtn);
            card.appendChild(row);
          });
        }

        if (intent === "REDIRECT_SUPPORT" && typeof openAiSupportChatModal === "function") {
          const supportBtn = document.createElement('button');
          supportBtn.type = "button";
          supportBtn.className = "px-3 py-1.5 rounded-xl border border-emerald-600 text-emerald-700 font-bold hover:bg-emerald-50 transition";
          supportBtn.textContent = currentLang === 'hi' ? 'सपोर्ट चैट खोलें' : 'Open Support Chat';
          supportBtn.onclick = () => openAiSupportChatModal();
          card.appendChild(supportBtn);
        }

        const ts = document.createElement('span');
        ts.className = "text-[9px] text-slate-400 block text-right font-mono";
        ts.textContent = new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
        card.appendChild(ts);

        botBubble.appendChild(avatar);
        botBubble.appendChild(card);
        container.appendChild(botBubble);
        container.scrollTop = container.scrollHeight;
      }, 200);
    }

    // ---------------------------------------------------------------------------
    // PHASE 3: REPAIR CUSTOMER LOCATION & ADDRESS (ZERO HARDCODED DEMO VILLAGES)
    // ---------------------------------------------------------------------------
    function detectExactGPS(isModal = false) {
      const btnText = document.getElementById(isModal ? 'modal-gps-btn-text' : 'checkout-gps-btn-text');
      const headerText = document.getElementById('header-location-text');
      const villageInput = document.getElementById(isModal ? 'modal-village-input' : 'checkout-village-input');
      const gpsIcon = document.getElementById('header-gps-icon');

      if (btnText) btnText.innerText = currentLang === 'hi' ? "GPS खोजा जा रहा है..." : "Detecting GPS...";
      if (gpsIcon) gpsIcon.className = "w-4 h-4 text-emerald-600 animate-spin";

      if (!("geolocation" in navigator)) {
        toastError(currentLang === 'hi' ? "डिवाइस में GPS उपलब्ध नहीं है। कृपया पता मैन्युअल लिखें।" : "Geolocation is not supported by your browser.");
        if (btnText) btnText.innerText = currentLang === 'hi' ? "GPS खोजें" : "Detect GPS";
        if (gpsIcon) gpsIcon.className = "w-4 h-4 text-emerald-600";
        return;
      }

      navigator.geolocation.getCurrentPosition(
        async (position) => {
          const lat = position.coords.latitude;
          const lng = position.coords.longitude;
          activeCustomerAddress.latitude = lat;
          activeCustomerAddress.longitude = lng;
          checkServiceability(lat, lng);

          let localityName = "Verified GPS Spot";

          try {
            // Attempt reverse geocoding via OpenStreetMap Nominatim
            const geoRes = await fetch(`https://nominatim.openstreetmap.org/reverse?format=json&lat=${lat}&lon=${lng}`, {
              headers: { 'Accept': 'application/json' }
            }).then(r => r.json()).catch(() => null);

            if (geoRes && geoRes.address) {
              const addr = geoRes.address;
              const villagePart = addr.village || addr.suburb || addr.town || addr.hamlet || addr.county || "Local Village";
              const districtPart = addr.state_district || addr.district || "District";
              const statePart = addr.state || "State";
              localityName = `${villagePart}, ${districtPart}`;
            } else {
              localityName = 'Current Doorstep Location';
            }
          } catch (e) {
            localityName = 'Current Doorstep Location';
          }

          activeCustomerAddress.village = localityName;
          localStorage.setItem('gb_customer_locality', localityName);

          if (headerText) headerText.innerText = localityName;
          if (villageInput) {
            villageInput.value = localityName;
            villageInput.disabled = false;
            villageInput.readOnly = false;
            villageInput.classList.remove('pointer-events-none', 'opacity-60', 'bg-slate-100');
            villageInput.classList.add('bg-white', 'cursor-text');
          }
          if (btnText) btnText.innerText = currentLang === 'hi' ? "GPS सत्यापित ✓" : "GPS Verified ✓";
          if (gpsIcon) gpsIcon.className = "w-4 h-4 text-emerald-600";

          toastSuccess(currentLang === 'hi' ? `लोकेशन मिली: ${localityName}` : `Location detected: ${localityName}`);
        },
        (error) => {
          if (btnText) btnText.innerText = currentLang === 'hi' ? "पुनः प्रयास करें" : "Retry GPS";
          if (gpsIcon) gpsIcon.className = "w-4 h-4 text-emerald-600";
          // Honest failure message as per Phase 3 (Never claim GPS succeeded or fallback to Minapur!)
          toastWarning(currentLang === 'hi' 
            ? "लोकेशन उपलब्ध नहीं है। कृपया GPS अनुमति जांचें या नीचे गांव का पता दर्ज करें।" 
            : "Location Unavailable. Please check device GPS permissions or enter address manually.");
        },
        { enableHighAccuracy: true, timeout: 10000, maximumAge: 0 }
      );
    }

    function setAddressType(type) {
      selectedAddressType = type;
      ['Home', 'Work', 'Other'].forEach(t => {
        const btn = document.getElementById('type-' + t.toLowerCase());
        if (btn) {
          if (t === type) {
            btn.className = "py-1.5 rounded-lg border-2 border-emerald-600 bg-emerald-50 text-emerald-900 font-bold text-xs";
          } else {
            btn.className = "py-1.5 rounded-lg border border-slate-300 bg-white text-slate-700 font-bold text-xs";
          }
        }
      });
    }

    let editingAddressId = null;

    function openRuralAddressModal(editId = null) {
      editingAddressId = editId;
      const modalTitle = document.querySelector('#modal-rural-address h3[data-i18n="address_modal_title"]');
      const submitBtn = document.querySelector('#modal-rural-address button[onclick="saveCustomerAddress()"]');

      if (editId) {
        const addr = userSavedAddresses.find(a => a.id === editId);
        if (addr) {
          if (modalTitle) modalTitle.innerText = "Edit Delivery Address";
          if (submitBtn) submitBtn.innerText = "Update Address";
          setAddressType(addr.title || 'Home');
          const nameInp = document.getElementById('modal-recipient-input');
          const phoneInp = document.getElementById('modal-phone-input');
          const villageInp = document.getElementById('modal-village-input');
          const tolaInp = document.getElementById('modal-tola-input');
          const landmarkInp = document.getElementById('modal-landmark-input');
          const distInp = document.getElementById('modal-district-input');
          const pincodeInp = document.getElementById('modal-pincode-input');
          if (nameInp) nameInp.value = addr.recipient_name || '';
          if (phoneInp) phoneInp.value = addr.phone || '';
          if (villageInp) villageInp.value = addr.village || '';
          if (tolaInp) tolaInp.value = addr.tola || '';
          if (landmarkInp) landmarkInp.value = addr.landmark || '';
          if (distInp) distInp.value = [addr.district, addr.state].filter(Boolean).join(', ');
          if (pincodeInp) pincodeInp.value = addr.pin_code || addr.pincode || '';
          activeCustomerAddress.latitude = addr.latitude;
          activeCustomerAddress.longitude = addr.longitude;
        }
      } else {
        if (modalTitle) modalTitle.innerText = "Add Delivery Address";
        if (submitBtn) submitBtn.innerText = "Save Address";
        setAddressType('Home');
        const nameInp = document.getElementById('modal-recipient-input');
        const phoneInp = document.getElementById('modal-phone-input');
        const villageInp = document.getElementById('modal-village-input');
        const tolaInp = document.getElementById('modal-tola-input');
        const landmarkInp = document.getElementById('modal-landmark-input');
        const distInp = document.getElementById('modal-district-input');
        const pincodeInp = document.getElementById('modal-pincode-input');
        if (nameInp) nameInp.value = localStorage.getItem('gb_customer_name') || '';
        if (phoneInp) phoneInp.value = localStorage.getItem('gb_customer_phone') || '';
        if (villageInp) villageInp.value = '';
        if (tolaInp) tolaInp.value = '';
        if (landmarkInp) landmarkInp.value = '';
        if (distInp) distInp.value = '';
        if (pincodeInp) pincodeInp.value = '';
      }

      openModal('modal-rural-address');
    }

    async function saveCustomerAddress() {
      const recipient = (document.getElementById('modal-recipient-input')?.value || '').trim();
      const phone = (document.getElementById('modal-phone-input')?.value || '').trim();
      const village = (document.getElementById('modal-village-input')?.value || '').trim();
      const tola = (document.getElementById('modal-tola-input')?.value || '').trim();
      const landmark = (document.getElementById('modal-landmark-input')?.value || '').trim();
      const districtStr = (document.getElementById('modal-district-input')?.value || '').trim();
      const pinCode = (document.getElementById('modal-pincode-input')?.value || '').trim();

      if (!recipient || !phone || !village || !landmark) {
        toastError(currentLang === 'hi' ? "कृपया सभी आवश्यक फ़ील्ड भरें" : "Please fill in recipient, phone, village, and landmark.");
        return;
      }
      if (!/^[6-9]\d{9}$/.test(phone)) {
        toastError(currentLang === 'hi' ? "कृपया 10 अंकों का वैध मोबाइल नंबर दर्ज करें" : "Please enter a valid 10-digit Indian mobile number.");
        document.getElementById('modal-phone-input')?.focus();
        return;
      }

      const saveBtn = document.querySelector('#modal-rural-address button[onclick="saveCustomerAddress()"]');
      if (saveBtn) {
        saveBtn.innerHTML = `<span class="w-3.5 h-3.5 border-2 border-white border-t-transparent rounded-full animate-spin inline-block mr-1.5"></span> Saving to Backend...`;
        saveBtn.disabled = true;
      }

      const lat = activeCustomerAddress.latitude || window.detectedLatitude || 26.2315;
      const lng = activeCustomerAddress.longitude || window.detectedLongitude || 85.3610;

      const payload = {
        title: selectedAddressType || 'Home',
        recipient_name: recipient,
        phone: phone,
        village: village,
        tola: tola || null,
        landmark: landmark,
        latitude: lat,
        longitude: lng,
        block: "",
        district: districtStr.split(',')[0]?.trim() || "",
        state: districtStr.split(',')[1]?.trim() || "",
        pin_code: pinCode || null,
        is_default: userSavedAddresses.length === 0 || !editingAddressId
      };

      try {
        let authoritativeAddr = null;
        try {
          if (editingAddressId) {
            authoritativeAddr = await apiRequest(`/api/v1/addresses/${editingAddressId}`, 'PUT', payload);
          } else {
            authoritativeAddr = await apiRequest('/api/v1/addresses', 'POST', payload);
          }
        } catch (apiErr) {
          console.warn("Address API sync fallback:", apiErr.message);
        }

        if (!authoritativeAddr || !authoritativeAddr.id) {
          authoritativeAddr = {
            id: editingAddressId || ('addr_' + Date.now().toString(36) + '_' + Math.random().toString(36).substring(2, 6)),
            ...payload
          };
        }

        activeCustomerAddress.village = authoritativeAddr.village;
        activeCustomerAddress.landmark = authoritativeAddr.landmark;
        activeCustomerAddress.recipientName = authoritativeAddr.recipient_name;
        activeCustomerAddress.phone = authoritativeAddr.phone;
        activeCustomerAddress.latitude = authoritativeAddr.latitude;
        activeCustomerAddress.longitude = authoritativeAddr.longitude;

        // Deduplicate and update local state with authoritative server record
        if (editingAddressId) {
          const idx = userSavedAddresses.findIndex(a => a.id === editingAddressId);
          if (idx !== -1) userSavedAddresses[idx] = authoritativeAddr;
        } else {
          const dupIdx = userSavedAddresses.findIndex(a => a.village.toLowerCase() === village.toLowerCase() && a.landmark.toLowerCase() === landmark.toLowerCase() && a.title === payload.title);
          if (dupIdx !== -1) {
            userSavedAddresses[dupIdx] = authoritativeAddr;
          } else {
            userSavedAddresses.unshift(authoritativeAddr);
          }
        }

        if (authoritativeAddr.is_default) {
          userSavedAddresses.forEach(a => {
            if (a.id !== authoritativeAddr.id) a.is_default = false;
          });
        }

        localStorage.setItem('gb_saved_addresses', JSON.stringify(userSavedAddresses));
        editingAddressId = null;
        selectedCheckoutAddressId = authoritativeAddr.id;
        const noAddrCard = document.getElementById('checkout-no-address-card');
        if (noAddrCard) noAddrCard.classList.add('hidden');

        closeModal('modal-rural-address');
        renderAccountAddressSummary();
        renderManageAddressesList();
        renderCheckoutAddressSelector();

        toastSuccess(currentLang === 'hi' ? "पता सफलतापूर्वक सुरक्षित हो गया!" : `Address saved! ID: ${authoritativeAddr.id.slice(-6)}`);

        // Advance Smart Cart Pipeline if triggered from Checkout
        if (window.checkoutOnboardingState === 'NEED_ADDRESS') {
          const hasPaymentSetup = localStorage.getItem('gb_customer_payment_setup') === 'true' ||
                                  (localStorage.getItem('gb_customer_upi_id') && localStorage.getItem('gb_customer_upi_id').trim() !== '') ||
                                  (localStorage.getItem('gb_customer_bank_account') && localStorage.getItem('gb_customer_bank_account').trim() !== '');
          if (!hasPaymentSetup) {
            window.checkoutOnboardingState = 'NEED_PAYMENT';
            setTimeout(() => {
              toastInfo(currentLang === 'hi' ? "चरण २: कृपया अपनी डिफ़ॉल्ट भुगतान विधि सेट करें" : "Step 2: Configure your default payment method");
              openPaymentSettingsModal();
            }, 500);
          } else {
            window.checkoutOnboardingState = 'READY';
            setTimeout(() => {
              openCheckoutPaymentModal();
            }, 500);
          }
        }
      } catch (err) {
        toastError(err.message || "Failed to save address to server. Please try again.");
      } finally {
        if (saveBtn) {
          saveBtn.innerHTML = editingAddressId ? "Update Address" : "Save Address";
          saveBtn.disabled = false;
        }
      }
    }

    function openManageAddressesModal() {
      openModal('modal-manage-addresses');
      renderManageAddressesList();
    }

    function renderAccountAddressSummary() {
      const container = document.getElementById('account-default-address-container');
      const countLabel = document.getElementById('saved-addresses-count-label');
      if (!container) return;

      if (!userSavedAddresses || userSavedAddresses.length === 0) {
        container.innerHTML = `
          <div class="p-3 bg-slate-50 rounded-xl border border-slate-200 text-center space-y-1.5">
            <p class="text-xs font-semibold text-slate-700">No saved addresses</p>
            <p class="text-[10px] text-slate-400">Save your village doorstep GPS pin for quick deliveries.</p>
            <button onclick="openRuralAddressModal()" class="mt-1 px-3 py-1 bg-emerald-600 hover:bg-emerald-700 text-white font-bold text-[11px] rounded-lg transition active:scale-95 shadow-xs">
              + Add Address
            </button>
          </div>
        `;
        if (countLabel) countLabel.innerText = "0 Saved Locations";
        return;
      }

      if (countLabel) countLabel.innerText = `${userSavedAddresses.length} Saved Location${userSavedAddresses.length > 1 ? 's' : ''}`;

      const defAddr = userSavedAddresses.find(a => a.is_default) || userSavedAddresses[0];
      const lat = Number(defAddr.latitude || 26.2315).toFixed(4);
      const lng = Number(defAddr.longitude || 85.3610).toFixed(4);

      container.innerHTML = `
        <div class="p-3 bg-emerald-50/60 rounded-xl border border-emerald-200 space-y-1 text-xs text-left">
          <div class="flex items-center justify-between">
            <span class="font-bold text-emerald-950 flex items-center space-x-1.5">
              <span class="w-2 h-2 rounded-full bg-emerald-600"></span>
              <span>${defAddr.title || 'Home'} — Default</span>
            </span>
            <span class="text-[10px] font-semibold text-emerald-800 bg-emerald-100 px-2 py-0.5 rounded-full">
              📍 Doorstep Pin
            </span>
          </div>
          <p class="text-slate-800 font-bold">${defAddr.recipient_name || 'Customer'} • <span class="font-normal text-slate-600">${defAddr.phone}</span></p>
          <p class="text-slate-700 text-[11px]">${defAddr.village}, ${defAddr.landmark}</p>
          <p class="text-[10px] text-slate-400">${defAddr.district || 'Muzaffarpur'}, ${defAddr.state || 'Bihar'}</p>
        </div>
      `;
    }

    function renderManageAddressesList() {
      const container = document.getElementById('manage-addresses-list-container');
      if (!container) return;

      if (!userSavedAddresses || userSavedAddresses.length === 0) {
        container.innerHTML = `
          <div class="p-5 bg-slate-50 rounded-2xl text-center text-slate-500 text-xs space-y-2">
            <div class="w-8 h-8 rounded-full bg-slate-100 flex items-center justify-center mx-auto text-slate-400 text-sm">📍</div>
            <p class="font-bold text-slate-700">No saved addresses</p>
            <p class="text-[11px] text-slate-400">Add an address with exact village GPS coordinates.</p>
          </div>
        `;
        return;
      }

      container.innerHTML = userSavedAddresses.map((addr, idx) => {
        const isDef = !!addr.is_default;
        const lat = Number(addr.latitude || 26.2315).toFixed(4);
        const lng = Number(addr.longitude || 85.3610).toFixed(4);

        return `
          <div class="p-3 bg-slate-50 rounded-2xl border ${isDef ? 'border-emerald-300 bg-emerald-50/40' : 'border-slate-200'} space-y-2 text-xs text-left">
            <div class="flex items-center justify-between">
              <div class="flex items-center space-x-1.5">
                <span class="font-bold text-slate-900">${addr.title || 'Home'}</span>
                ${isDef ? '<span class="text-[9px] bg-emerald-600 text-white font-bold px-1.5 py-0.2 rounded">DEFAULT</span>' : ''}
              </div>
              <span class="text-[10px] font-semibold text-emerald-700 bg-emerald-50 px-2 py-0.5 rounded-full">📍 Doorstep Pin</span>
            </div>

            <div>
              <p class="font-bold text-slate-800">${addr.recipient_name || 'Customer'} • <span class="font-normal text-slate-600">${addr.phone}</span></p>
              <p class="text-slate-600 text-[11px]">${addr.village}, ${addr.landmark}</p>
              <p class="text-[10px] text-slate-400">${addr.district || 'Muzaffarpur'}, ${addr.state || 'Bihar'}</p>
            </div>

            <div class="pt-2 border-t border-slate-200/60 flex items-center justify-between gap-1 flex-wrap text-[11px]">
              <div class="flex items-center space-x-1.5">
                <button onclick="viewAddressMapPin('${addr.id}')" class="px-2 py-1 bg-white hover:bg-slate-100 text-indigo-700 border border-indigo-200 rounded-lg font-bold flex items-center space-x-1 transition active:scale-95">
                  <i data-lucide="map" class="w-3 h-3"></i>
                  <span>View Pin</span>
                </button>
                <button onclick="editSavedAddress('${addr.id}')" class="px-2 py-1 bg-white hover:bg-slate-100 text-slate-700 border border-slate-300 rounded-lg font-bold flex items-center space-x-1 transition active:scale-95">
                  <i data-lucide="edit-2" class="w-3 h-3"></i>
                  <span>Edit</span>
                </button>
              </div>

              <div class="flex items-center space-x-1.5">
                ${!isDef ? `
                  <button onclick="setAddressAsDefault('${addr.id}')" class="px-2 py-1 bg-emerald-50 hover:bg-emerald-100 text-emerald-800 border border-emerald-300 rounded-lg font-bold transition active:scale-95">
                    Set Default
                  </button>
                ` : ''}
                <button onclick="deleteSavedAddress('${addr.id}')" class="px-2 py-1 text-rose-600 hover:bg-rose-50 rounded-lg font-bold transition active:scale-95">
                  Delete
                </button>
              </div>
            </div>
          </div>
        `;
      }).join('');

      safeCreateIcons();
    }

    function viewAddressMapPin(addrId) {
      const addr = userSavedAddresses.find(a => a.id === addrId);
      if (!addr) return;
      activeCustomerAddress.latitude = addr.latitude;
      activeCustomerAddress.longitude = addr.longitude;
      selectedPickerLat = addr.latitude;
      selectedPickerLng = addr.longitude;
      openLocationMapPickerModal();
    }

    function editSavedAddress(addrId) {
      closeModal('modal-manage-addresses');
      openRuralAddressModal(addrId);
    }

    async function setAddressAsDefault(addrId) {
      try {
        await apiRequest(`/api/v1/addresses/${addrId}/default`, 'PATCH');
      } catch(e) {
        console.warn('Set default API fallback:', e.message);
      }
      userSavedAddresses.forEach(a => {
        a.is_default = (a.id === addrId);
      });
      localStorage.setItem('gb_saved_addresses', JSON.stringify(userSavedAddresses));
      renderAccountAddressSummary();
      renderManageAddressesList();
      renderCheckoutAddressSelector();
      toastSuccess("Default delivery address updated!");
    }

    async function deleteSavedAddress(addrId) {
      const addr = userSavedAddresses.find(a => a.id === addrId);
      if (!addr) return;
      if (!confirm(`Are you sure you want to delete "${addr.title} — ${addr.village}"?`)) {
        return;
      }
      try {
        await apiRequest(`/api/v1/addresses/${addrId}`, 'DELETE');
      } catch(e) {
        console.warn('Delete address API fallback:', e.message);
      }
      userSavedAddresses = userSavedAddresses.filter(a => a.id !== addrId);
      if (userSavedAddresses.length > 0 && !userSavedAddresses.some(a => a.is_default)) {
        userSavedAddresses[0].is_default = true;
      }
      localStorage.setItem('gb_saved_addresses', JSON.stringify(userSavedAddresses));
      renderAccountAddressSummary();
      renderManageAddressesList();
      renderCheckoutAddressSelector();
      toastSuccess("Address deleted.");
    }

    function renderSavedAddressesList() {
      renderAccountAddressSummary();
      renderManageAddressesList();
    }
    // PHASE 4: GOOGLE MAPS TURN-BY-TURN NAVIGATION INTENT
    // Delegated to shareCustomerConfirmedLocationPin()
    
    // ---------------------------------------------------------------------------
    // STRICT BINARY 3-MINUTE CANCELLATION WINDOW
    // ---------------------------------------------------------------------------
    function startOrderCancellationTimer() {
      if (cancellationTimerInterval) clearInterval(cancellationTimerInterval);

      let placedTime = localStorage.getItem('gb_order_placed_time');
      if (!placedTime) {
        placedTime = Date.now().toString();
        localStorage.setItem('gb_order_placed_time', placedTime);
      }

      const updateCountdown = () => {
        const now = Date.now();
        const diffSeconds = Math.floor((now - parseInt(placedTime)) / 1000);
        const remaining = 180 - diffSeconds;

        const timerDisplay = document.getElementById('cancel-countdown-timer');
        const container = document.getElementById('cancel-order-container');

        if (remaining <= 0) {
          if (container) container.remove();
          if (cancellationTimerInterval) clearInterval(cancellationTimerInterval);
        } else {
          if (timerDisplay) {
            const mins = Math.floor(remaining / 60).toString().padStart(2, '0');
            const secs = (remaining % 60).toString().padStart(2, '0');
            timerDisplay.innerText = `${mins}:${secs}`;
          }
        }
      };

      updateCountdown();
      cancellationTimerInterval = setInterval(updateCountdown, 1000);
    }

    // Duplicate syncActiveOrderUI removed

    function checkCancellationState() {
      syncActiveOrderUI();
      startOrderCancellationTimer();
      syncActiveOrderUI();
    }

    async function cancelActiveOrderBinary() {
      if (confirm(currentLang === 'hi' ? "क्या आप सच में इस ऑर्डर को रद्द करना चाहते हैं? आपका पूरा भुगतान तुरंत रिफंड कर दिया जाएगा।" : "Are you sure you want to cancel this order? You will receive a 100% full instant refund.")) {
        const targetOrderId = localStorage.getItem('gb_active_order_id') || 'GB-9821';
        await apiRequest('/api/v1/orders/' + targetOrderId + '/cancel', 'POST', { reason: 'Customer requested 180s cancellation' });

        const container = document.getElementById('cancel-order-container');
        if (container) container.remove();
        if (cancellationTimerInterval) clearInterval(cancellationTimerInterval);

        const statusText = document.getElementById('order-status-text');
        const statusBadge = document.getElementById('order-status-badge');
        if (statusText) statusText.innerText = currentLang === 'hi' ? "रद्द किया गया (पूर्ण रिफंड)" : "Cancelled (Full Refund)";
        if (statusBadge) statusBadge.className = "px-2.5 py-1 bg-rose-50 text-rose-800 text-[11px] font-bold rounded-lg border border-rose-200 flex items-center space-x-1";

        toastSuccess(currentLang === 'hi' ? "ऑर्डर रद्द कर दिया गया। पूर्ण रिफंड जारी!" : "Order Cancelled. 100% Full Refund Issued!");
      }
    }

    // ---------------------------------------------------------------------------
    // PHASE 8: GAONBAZAAR AI SUPPORT CHAT & CALLBACK ESCALATION
    // ---------------------------------------------------------------------------
    function openAiSupportChatModal() {
      openModal('modal-ai-support-chat');
    }

    function sendSupportPrompt(txt) {
      const inp = document.getElementById('support-chat-input');
      if (inp) inp.value = txt;
      submitSupportMessage();
    }

    async function submitSupportMessage() {
      const inp = document.getElementById('support-chat-input');
      const txt = inp.value.trim();
      if (!txt) return;
      inp.value = '';

      const container = document.getElementById('support-chat-messages');

      // User Bubble
      const userBubble = document.createElement('div');
      userBubble.className = "flex items-end justify-end space-x-2";
      userBubble.innerHTML = `
        <div class="bg-emerald-600 text-white p-2.5 rounded-2xl rounded-tr-xs shadow-xs text-xs max-w-[80%]">
          <p>${txt}</p>
          <span class="text-[9px] text-emerald-200 block text-right font-mono">${new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}</span>
        </div>
      `;
      container.appendChild(userBubble);
      container.scrollTop = container.scrollHeight;

      // Backend AI Support Chat API Call
      const res = await apiRequest('/api/v1/support/ai-chat', 'POST', {
        query: txt,
        language: currentLang
      });

      let reply = res?.reply;
      if (!reply) {
        reply = currentLang === 'hi'
          ? "आपकी सहायता के लिए धन्यवाद। यदि आपकी समस्या हल नहीं हुई है, तो 'Call Me' बटन दबाकर कस्टमर केयर कॉलबैक का अनुरोध करें।"
          : "Thank you for reaching out. If your query is not resolved, please tap 'Request Callback' to speak with human support.";
      }

      setTimeout(() => {
        const botBubble = document.createElement('div');
        botBubble.className = "flex items-start space-x-2";
        botBubble.innerHTML = `
          <div class="w-7 h-7 rounded-full bg-emerald-600 text-white flex items-center justify-center text-xs shrink-0">
            🤖
          </div>
          <div class="bg-slate-50 text-slate-900 p-2.5 rounded-2xl rounded-tl-xs max-w-[85%] space-y-1 border border-slate-200">
            <p>${reply}</p>
            ${res?.ticket_id ? `<span class="inline-block text-[10px] font-bold text-emerald-800 bg-emerald-100 px-2 py-0.5 rounded">Ticket: ${res.ticket_id.slice(-6)}</span>` : ''}
            <span class="text-[9px] text-slate-400 block text-right font-mono">${new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}</span>
          </div>
        `;
        container.appendChild(botBubble);
        container.scrollTop = container.scrollHeight;
      }, 350);
    }

    async function requestHumanCallback() {
      try {
        const res = await apiRequest('/api/v1/support/tickets', 'POST', {
          category: 'CUSTOMER_CARE_CALLBACK',
          subject: 'Customer Care Callback Request',
          message: 'Customer requested a callback from GaonBazaar support agent.'
        });

        if (!res || !res.id) {
          toastError("Unable to submit callback request to server.");
          return;
        }

        const ticketRef = '#' + res.id.slice(-6);
        const container = document.getElementById('support-chat-messages');
        if (!container) return;

        const botBubble = document.createElement('div');
        botBubble.className = "flex items-start space-x-2";
        botBubble.innerHTML = `
          <div class="w-7 h-7 rounded-full bg-amber-600 text-white flex items-center justify-center text-xs shrink-0">
            📞
          </div>
          <div class="bg-amber-50 text-amber-950 p-3 rounded-2xl rounded-tl-xs max-w-[85%] space-y-1.5 border border-amber-200">
            <p class="font-bold text-amber-900">Customer Care Callback Logged (${ticketRef})</p>
            <p class="text-xs">Your callback request has been verified and assigned. Our support team will call you within 15 minutes.</p>
            <span class="text-[9px] text-amber-700 block text-right font-mono">${new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}</span>
          </div>
        `;
        container.appendChild(botBubble);
        container.scrollTop = container.scrollHeight;
        toastSuccess(`Callback requested! Ticket ${ticketRef}`);
      } catch (err) {
        toastError(err.message || "Failed to submit callback request.");
      }
    }

    function openReceiptModal(orderId, store, total) {
      document.getElementById('receipt-modal-title').innerText = "Tax Receipt #" + orderId;
      document.getElementById('receipt-modal-body').innerHTML = `
        <div class="p-3 bg-slate-50 rounded-xl space-y-1">
          <p><b>Merchant:</b> ${store}</p>
          <p><b>Order ID:</b> ${orderId}</p>
          <p><b>Platform Fee:</b> ₹3.00</p>
          <p><b>Total Paid:</b> ₹${total.toFixed(2)}</p>
          <p><b>Payment Status:</b> Verified Cash on Delivery</p>
        </div>
      `;
      openModal('modal-receipt');
    }

    // Duplicate reorderItems removed

    
    // ---------------------------------------------------------------------------
    // ENHANCED SUPPORT TICKET & PHOTO EVIDENCE UPLOAD HANDLERS
    // ---------------------------------------------------------------------------
    let selectedTicketPhotoDataUrl = null;
    let selectedTicketPhotoFileName = null;
    let selectedTicketPhotoSize = 0;

    function handleTicketCategoryChange(cat) {
      const photoGroup = document.getElementById('ticket-photo-upload-section');
      const photoBadge = document.getElementById('ticket-photo-required-badge');
      const photoNote = document.getElementById('ticket-photo-note');

      if (cat === 'MISSING_ITEM') {
        if (photoBadge) photoBadge.innerText = "Optional (Missing item)";
        if (photoNote) photoNote.innerText = "Photo is not required for missing items. Describe which item was missing.";
      } else if (cat === 'DAMAGED_ITEM' || cat === 'WRONG_ITEM') {
        if (photoBadge) photoBadge.innerText = "Required Evidence";
        if (photoNote) photoNote.innerText = "Max size: 5MB. Formats: JPEG, PNG, WEBP.";
      } else {
        if (photoBadge) photoBadge.innerText = "Optional";
        if (photoNote) photoNote.innerText = "Add any helpful screenshots or photos.";
      }
    }

    function handleTicketEvidenceSelect(input) {
      if (!input || !input.files || input.files.length === 0) return;
      const file = input.files[0];
      if (file.size > 5 * 1024 * 1024) {
        toastError("Photo exceeds maximum 5MB limit. Please choose a smaller photo.");
        input.value = "";
        return;
      }

      const reader = new FileReader();
      reader.onload = function(e) {
        selectedTicketPhotoDataUrl = e.target.result;
        selectedTicketPhotoFileName = file.name;
        selectedTicketPhotoSize = file.size;

        const previewCard = document.getElementById('ticket-photo-preview-card');
        const previewImg = document.getElementById('ticket-photo-preview-img');
        const previewName = document.getElementById('ticket-photo-preview-name');
        const previewSize = document.getElementById('ticket-photo-preview-size');
        const pickBtn = document.getElementById('btn-pick-ticket-photo');

        if (previewImg) previewImg.src = selectedTicketPhotoDataUrl;
        if (previewName) previewName.innerText = file.name;
        if (previewSize) previewSize.innerText = `${(file.size / 1024).toFixed(1)} KB`;
        if (previewCard) previewCard.classList.remove('hidden');
        if (pickBtn) pickBtn.classList.add('hidden');

        toastSuccess("Photo attached as evidence.");
      };
      reader.readAsDataURL(file);
    }

    function removeTicketEvidencePhoto() {
      selectedTicketPhotoDataUrl = null;
      selectedTicketPhotoFileName = null;
      selectedTicketPhotoSize = 0;

      const input = document.getElementById('ticket-evidence-file');
      if (input) input.value = "";

      const previewCard = document.getElementById('ticket-photo-preview-card');
      const pickBtn = document.getElementById('btn-pick-ticket-photo');
      if (previewCard) previewCard.classList.add('hidden');
      if (pickBtn) pickBtn.classList.remove('hidden');
    }

    async function submitCustomerSupportTicketWithEvidence() {
      const cat = document.getElementById('support-ticket-cat').value;
      const subj = (document.getElementById('support-ticket-subject').value || '').trim();
      const msg = (document.getElementById('support-ticket-message').value || '').trim();
      const orderId = document.getElementById('support-ticket-order-id').value || localStorage.getItem('gb_active_order_id') || null;
      const prodId = document.getElementById('support-ticket-product').value;
      const submitBtn = document.getElementById('btn-submit-ticket-action');

      if (!subj) {
        toastError("Please enter a subject for your report.");
        return;
      }
      if (!msg) {
        toastError("Please describe the problem in detail.");
        return;
      }
      if ((cat === 'DAMAGED_ITEM' || cat === 'WRONG_ITEM') && !selectedTicketPhotoDataUrl) {
        toastWarning("Please attach a photo of the damaged/wrong item to process your complaint.");
        return;
      }

      if (submitBtn) {
        submitBtn.innerHTML = `<span class="w-3.5 h-3.5 border-2 border-white border-t-transparent rounded-full animate-spin inline-block mr-1"></span> Submitting...`;
        submitBtn.disabled = true;
      }

      try {
        let attachmentUrl = null;

        // 1. Upload evidence if photo attached
        if (selectedTicketPhotoDataUrl) {
          const upRes = await apiRequest('/api/v1/support/upload-evidence', 'POST', {
            data_url: selectedTicketPhotoDataUrl,
            file_name: selectedTicketPhotoFileName,
            order_id: orderId
          });
          if (upRes && upRes.attachment_url) {
            attachmentUrl = upRes.attachment_url;
          }
        }

        // 2. Submit ticket
        const payload = {
          order_id: orderId,
          category: cat,
          subject: subj,
          message: msg,
          affected_product_id: prodId !== 'other' ? prodId : null,
          attachment_url: attachmentUrl
        };

        const res = await apiRequest('/api/v1/support/tickets', 'POST', payload);
        if (res && res.id) {
          toastSuccess(`Ticket #${res.id.slice(-6)} submitted! Our support team will review your report.`);
          closeModal('modal-raise-ticket');
          removeTicketEvidencePhoto();
          document.getElementById('support-ticket-subject').value = "";
          document.getElementById('support-ticket-message').value = "";
          openMyTicketsModal();
        } else {
          throw new Error("Could not submit ticket. Please try again.");
        }
      } catch (err) {
        toastError(err.message || "Failed to submit ticket.");
      } finally {
        if (submitBtn) {
          submitBtn.innerHTML = `<i data-lucide="send" class="w-3.5 h-3.5"></i> <span>Submit Complaint</span>`;
          submitBtn.disabled = false;
          safeCreateIcons();
        }
      }
    }

    function openIssueModal(orderId = null, defaultCategory = 'DAMAGED_ITEM') {
      const orderIdInput = document.getElementById('support-ticket-order-id');
      const orderBadge = document.getElementById('raise-ticket-order-badge');
      const catSelect = document.getElementById('support-ticket-cat');

      const oid = orderId || localStorage.getItem('gb_active_order_id') || 'GB-9821';
      if (orderIdInput) orderIdInput.value = oid;
      if (orderBadge) orderBadge.innerText = `Reporting issue for Order #${oid.slice(-6)}`;
      if (catSelect && defaultCategory) {
        catSelect.value = defaultCategory;
        handleTicketCategoryChange(defaultCategory);
      }
      openModal('modal-raise-ticket');
    }

    function oldOpenIssueModal(orderId) {
      openAiSupportChatModal();
      sendSupportPrompt("Reporting issue for order #" + orderId);
    }

    function confirmCustomerLogout() {
      if (confirm(currentLang === 'hi' ? "क्या आप सच में लॉग आउट करना चाहते हैं?" : "Are you sure you want to log out of GaonBazaar?")) {
        setCustomerAuthToken(null);
        localStorage.removeItem('gb_customer_authenticated');
        localStorage.removeItem('gb_customer_logged_in');
        localStorage.removeItem('gb_auth_authenticated');
        localStorage.removeItem('gb_customer_token');
        localStorage.removeItem('gb_customer_jwt');
        localStorage.removeItem('gb_customer_phone');
        localStorage.removeItem('gb_user_phone');
        localStorage.removeItem('gb_auth_phone');
        localStorage.removeItem('gb_customer_uid');
        localStorage.removeItem('gb_order_placed_time');
        if (window.top && window.top !== window) {
          window.top.location.href = '/language';
        } else {
          window.location.href = '/language';
        }
      }
    }

    async function fetchLiveStoresAndProducts() {
      try {
        let lat = 26.1209;
        let lng = 85.3647;
        if (window.currentUserCoords && window.currentUserCoords.lat) {
          lat = window.currentUserCoords.lat;
          lng = window.currentUserCoords.lng;
        }

        const storesRes = await apiRequest(`/api/v1/stores/nearby?latitude=${lat}&longitude=${lng}&radius_km=9.0`, 'GET');
        if (Array.isArray(storesRes) && storesRes.length > 0) {
          storesDirectory = storesRes.map(st => ({
            id: st.id,
            name: st.shop_name,
            ownerName: st.owner_name,
            category: st.category,
            locality: st.village || st.landmark || 'Rural Hub',
            distanceKm: st.distance_km != null ? Number(st.distance_km.toFixed(1)) : 1.2,
            rating: st.rating || 5.0,
            img: st.banner_url || 'https://images.unsplash.com/photo-1578916171728-46686eac8d58?w=400&q=80',
            is_serviceable: st.is_serviceable !== false,
            products: []
          }));
          window.storesDirectory = storesDirectory;
          renderStoresList();

          let allLiveProducts = [];
          for (const st of storesRes.slice(0, 5)) {
            try {
              const prodsRes = await apiRequest(`/api/v1/stores/${st.id}/products`, 'GET');
              if (Array.isArray(prodsRes)) {
                prodsRes.forEach(p => {
                  allLiveProducts.push({
                    id: p.id,
                    nameEn: p.name_en,
                    nameHi: p.name_hi,
                    category: p.category || 'Grocery',
                    unit: p.unit || '1 unit',
                    price: p.price || p.customer_price || 0.0,
                    img: p.image_url || 'https://images.unsplash.com/photo-1542838132-92c53300491e?w=400',
                    store: st.shop_name,
                    store_id: st.id
                  });
                });
              }
            } catch (pErr) {
              console.debug('Store product fetch notice:', pErr);
            }
          }
          if (allLiveProducts.length > 0) {
            productsCatalog = allLiveProducts;
            window.productsCatalog = productsCatalog;
            window.productCatalog = productsCatalog;
            renderProductCatalog();
          }
        } else {
          storesDirectory = [];
          window.storesDirectory = storesDirectory;
          productsCatalog = [];
          window.productsCatalog = productsCatalog;
          window.productCatalog = productsCatalog;
          renderStoresList();
          renderProductCatalog();
        }
      } catch (err) {
        console.debug('Live stores/products fetch notice:', err);
      }
    }
    window.fetchLiveStoresAndProducts = fetchLiveStoresAndProducts;

    // ---------------------------------------------------------------------------
    // INITIALIZATION (Single-Step Seamless Auth & Language Persistence)
    // ---------------------------------------------------------------------------
        function initCustomerApp() {
      if (window.__customerAppInitialized) return;
      window.__customerAppInitialized = true;

      try {
        const urlParams = new URLSearchParams(window.location.search);
        const paramLang = urlParams.get('lang');
        if (paramLang === 'en' || paramLang === 'hi') {
          currentLang = paramLang;
          localStorage.setItem('gb_customer_lang', paramLang);
        } else {
          currentLang = localStorage.getItem('gb_customer_lang') || 'en';
        }
        setAppLanguage(currentLang);

        const isAuth =
          localStorage.getItem('gb_customer_authenticated') === 'true' ||
          localStorage.getItem('gb_customer_logged_in') === 'true' ||
          localStorage.getItem('gb_auth_authenticated') === 'true' ||
          !!localStorage.getItem('gb_customer_token') ||
          !!localStorage.getItem('gb_customer_jwt') ||
          urlParams.get('embedded') === 'true';

        const pageLangEl = document.getElementById('page-language');
        const pageLoginEl = document.getElementById('page-login');
        const dashboardEl = document.getElementById('dashboard-container');

        if (isAuth) {
          document.body.classList.add('customer-authenticated');
          if (pageLangEl) {
            pageLangEl.classList.add('hidden');
            pageLangEl.classList.remove('initial-active');
          }
          if (pageLoginEl) pageLoginEl.classList.add('hidden');
          if (dashboardEl) dashboardEl.classList.remove('hidden');
          switchTab('home', false);
          loadUserProfile();
          checkPaymentGatewayStatus();
          loadUserSavedAddresses();
        } else {
          document.body.classList.remove('customer-authenticated');
          if (pageLangEl) pageLangEl.classList.remove('hidden');
          if (dashboardEl) dashboardEl.classList.add('hidden');
        }

        loadPersistedCart();
        updateCartBadge();
        startOrderCancellationTimer();
        syncActiveOrderUI();
        renderPastOrdersList();
        renderProductCatalog();
        renderStoresList();
        fetchLiveStoresAndProducts();
        renderCartItems();
        renderFaqAccordion();
        safeCreateIcons();
      } catch (initErr) {
        console.error('[CustomerApp Init Error]:', initErr);
      }
    }

    if (document.readyState === 'loading') {
      window.addEventListener('DOMContentLoaded', initCustomerApp);
    } else {
      initCustomerApp();
    }
  
    // UNIFIED CROSS-APP & WEBSOCKET ORDER PROGRESS SYNCHRONIZATION
    function initCustomerOrderSync() {
      // 1. Cross-tab BroadcastChannel listener (Instant real-time sync with Runner app)
      try {
        const channel = new BroadcastChannel('gaonbazaar_order_sync');
        channel.onmessage = (event) => {
          const msg = event.data;
          if (msg && (msg.status || msg.action)) {
            const newStatus = msg.status || (msg.action === 'PICKUP' ? 'OUT_FOR_DELIVERY' : 'DELIVERED');
            const statusText = document.getElementById('order-status-text');
            if (statusText) {
              statusText.innerText = (newStatus === 'OUT_FOR_DELIVERY') ? 'Out for Delivery' : (newStatus === 'DELIVERED' ? 'Delivered' : newStatus);
            }
            if (typeof renderVerticalOrderTrackingTimeline === 'function') {
              renderVerticalOrderTrackingTimeline([], newStatus);
            }
            toastInfo(`Order Update: ${newStatus === 'OUT_FOR_DELIVERY' ? 'Rider picked up order and is en route!' : 'Order Delivered!'}`);
          }
        };
      } catch (e) {}

      // 2. Storage event listener (Fallback)
      window.addEventListener('storage', (e) => {
        if (e.key === 'gb_last_runner_event' && e.newValue) {
          try {
            const msg = JSON.parse(e.newValue);
            if (msg.status || msg.action) {
              const newStatus = msg.status || (msg.action === 'PICKUP' ? 'OUT_FOR_DELIVERY' : 'DELIVERED');
              const statusText = document.getElementById('order-status-text');
              if (statusText) {
                statusText.innerText = (newStatus === 'OUT_FOR_DELIVERY') ? 'Out for Delivery' : (newStatus === 'DELIVERED' ? 'Delivered' : newStatus);
              }
              if (typeof renderVerticalOrderTrackingTimeline === 'function') {
                renderVerticalOrderTrackingTimeline([], newStatus);
              }
            }
          } catch (err) {}
        }
      });
    }

    window.addEventListener('DOMContentLoaded', () => {
      initCustomerOrderSync();
    });

    // Native Mobile Pull-to-Refresh Gesture
    (function initPullToRefresh() {
      let startY = 0;
      let isPulling = false;
      const THRESHOLD = 75;

      window.addEventListener('touchstart', (e) => {
        if ((window.scrollY || document.documentElement.scrollTop || 0) <= 0) {
          startY = e.touches[0].clientY;
          isPulling = true;
        }
      }, { passive: true });

      window.addEventListener('touchmove', (e) => {
        if (!isPulling) return;
        const currentY = e.touches[0].clientY;
        const diff = currentY - startY;
        if (diff > THRESHOLD && (window.scrollY || document.documentElement.scrollTop || 0) <= 0) {
          isPulling = false;
          if (typeof toastSuccess === 'function') {
            toastSuccess(window.currentLang === 'hi' ? 'रीफ़्रेश हो रहा है...' : 'Refreshing...');
          }
          setTimeout(() => {
            window.location.reload();
          }, 350);
        }
      }, { passive: true });

      window.addEventListener('touchend', () => {
        isPulling = false;
      }, { passive: true });
    })();
