// Apna GaonBazaar - Account Deletion Handler (Externalized for CSP Compliance)
async function handleDeletionSubmit(e) {
  e.preventDefault();
  const phone = document.getElementById('del-phone').value.trim();
  const role = document.getElementById('del-role').value;
  const reason = document.getElementById('del-reason').value.trim();
  const confirmBox = document.getElementById('del-confirm');
  const btn = document.getElementById('del-btn');
  const result = document.getElementById('del-result');

  if (!/^[6-9]\d{9}$/.test(phone)) {
    result.className = "msg-box msg-error";
    result.textContent = "Please enter a valid 10-digit Indian mobile number starting with 6-9.";
    result.classList.remove('hidden');
    return;
  }

  if (!confirmBox || !confirmBox.checked) {
    result.className = "msg-box msg-error";
    result.textContent = "Please tick the confirmation checkbox to authorize permanent deletion.";
    result.classList.remove('hidden');
    return;
  }

  btn.disabled = true;
  btn.textContent = "Submitting Deletion Request...";

  try {
    const resp = await fetch("https://gaonbazaar-village.onrender.com/api/v1/auth/public-deletion-request", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        phone: phone,
        role: role,
        reason: reason || "Web portal request",
        confirm: true
      })
    });

    const data = await resp.json().catch(() => ({}));

    if (resp.ok && data.status === "SUCCESS") {
      result.className = "msg-box msg-success";
      result.innerHTML =
        `<strong>Deletion Request Recorded</strong><br>` +
        `Reference ID: <code>${data.ticket_id}</code><br>` +
        `Target Account: ${data.phone_masked}<br>` +
        `Processing Timeline: ${data.processing_time}.<br>` +
        `${data.message || "Personal data will be purged upon ownership verification."}`;
      result.classList.remove('hidden');
      btn.textContent = "Request Recorded";
    } else {
      result.className = "msg-box msg-error";
      result.textContent = data.detail || "Unable to submit deletion request. Please email contact@apnagaonbazaar.in.";
      result.classList.remove('hidden');
      btn.disabled = false;
      btn.textContent = "Submit Account Deletion Request";
    }
  } catch (err) {
    result.className = "msg-box msg-error";
    result.innerHTML =
      `<strong>Network Error &mdash; Request Not Submitted</strong><br>` +
      `We could not reach our verification server from your browser right now. Please check your internet connection and retry, or use in-app deletion, or email <a href="mailto:contact@apnagaonbazaar.in" style="color:#9f1239;font-weight:700;text-decoration:underline;">contact@apnagaonbazaar.in</a>.`;
    result.classList.remove('hidden');
    btn.disabled = false;
    btn.textContent = "Retry Account Deletion Request";
  }
}

document.addEventListener('DOMContentLoaded', function() {
  const form = document.getElementById('deletion-form');
  if (form) {
    form.addEventListener('submit', handleDeletionSubmit);
  }
});
