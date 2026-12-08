import React, { useEffect, useRef, useState } from 'react';
import {
  AlertCircle,
  Camera,
  CheckCircle2,
  ExternalLink,
  FileUp,
  HelpCircle,
  KeyRound,
  Loader2,
  ShieldCheck,
  Upload,
} from 'lucide-react';
import {
  apiFetch,
  fileToBase64,
  type AadhaarQrVerifyResult,
  type PortalLang,
} from './apiClient';

export const UIDAI_EAADHAAR_DOWNLOAD_URL = 'https://myaadhaar.uidai.gov.in/genricDownloadAadhaar/en';

export interface AadhaarManualResult {
  submitted: boolean;
  status: string;
  kyc_status: string;
  name: string;
  dob: string;
  age_years: number;
  masked_aadhaar?: string | null;
  message: string;
}

declare module './apiClient' {
  export interface AadhaarQrVerifyResult {
    valid: boolean;
    status: string;
    kyc_status: string;
    verification_method: string;
    name: string;
    gender: string;
    dob: string;
    address: string;
    last_4_digits: string;
    masked_aadhaar: string;
    digital_signature_verified: boolean;
    message: string;
  }
}

interface AadhaarKycStepProps {
  role: 'vendor' | 'runner';
  lang: PortalLang;
  isVerified: boolean;
  isManualSubmitted: boolean;
  verifiedName?: string | null;
  maskedAadhaar?: string | null;
  onSuccess: (info: {
    verified: boolean;
    manualSubmitted: boolean;
    name: string;
    kycStatus: string;
    maskedAadhaar?: string | null;
  }) => void;
}

interface BarcodeDetectorLike {
  detect: (source: ImageBitmapSource) => Promise<Array<{ rawValue?: string }>>;
}

export const AadhaarKycStep: React.FC<AadhaarKycStepProps> = ({
  role,
  lang,
  isVerified,
  isManualSubmitted,
  verifiedName,
  maskedAadhaar,
  onSuccess,
}) => {
  const isHi = lang === 'hi';
  const [mode, setMode] = useState<'qr' | 'manual'>('qr');
  const [consent, setConsent] = useState(true);
  const [selectedFile, setSelectedFile] = useState<File | null>(null);
  const [pdfPassword, setPdfPassword] = useState('');
  const [shareCode, setShareCode] = useState('');
  const [needsPdfPassword, setNeedsPdfPassword] = useState(false);
  const [needsShareCode, setNeedsShareCode] = useState(false);
  const [showQrHelp, setShowQrHelp] = useState(false);

  // Camera scanner state
  const [cameraOpen, setCameraOpen] = useState(false);
  const videoRef = useRef<HTMLVideoElement | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const timerRef = useRef<number | null>(null);

  // Manual submission state
  const [fullName, setFullName] = useState('');
  const [dob, setDob] = useState('');
  const [last4, setLast4] = useState('');
  const [frontFile, setFrontFile] = useState<File | null>(null);
  const [backFile, setBackFile] = useState<File | null>(null);
  const [selfieFile, setSelfieFile] = useState<File | null>(null);

  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);

  const stopCamera = () => {
    if (timerRef.current) {
      window.clearInterval(timerRef.current);
      timerRef.current = null;
    }
    if (streamRef.current) {
      streamRef.current.getTracks().forEach((t) => t.stop());
      streamRef.current = null;
    }
    setCameraOpen(false);
  };

  useEffect(() => () => stopCamera(), []);

  const verifyQrString = async (qrData: string) => {
    setBusy(true);
    setError(null);
    try {
      const res = await apiFetch<AadhaarQrVerifyResult>(role, '/kyc/aadhaar/verify-qr', {
        method: 'POST',
        body: JSON.stringify({
          qr_data: qrData,
          role,
          consent_accepted: true,
        }),
      });
      setSuccessMsg(res.message || (isHi ? 'आधार QR सफलतापूर्वक सत्यापित हुआ!' : 'Aadhaar QR verified cleanly!'));
      onSuccess({
        verified: true,
        manualSubmitted: false,
        name: res.name,
        kycStatus: res.kyc_status,
        maskedAadhaar: res.masked_aadhaar,
      });
    } catch (e) {
      setError(e instanceof Error ? e.message : 'QR verification failed');
    } finally {
      setBusy(false);
    }
  };

  const openCameraScanner = async () => {
    setError(null);
    if (!consent) {
      setError(isHi ? 'कृपया पहले आधार सत्यापन सहमति बॉक्स पर टिक करें।' : 'Please accept Aadhaar consent first.');
      return;
    }
    if (!navigator.mediaDevices?.getUserMedia) {
      setError(isHi ? 'इस ब्राउज़र में लाइव कैमरा उपलब्ध नहीं है। कृपया फ़ोटो या e-Aadhaar PDF अपलोड करें।' : 'Camera unavailable in this browser. Please upload an Aadhaar QR image or PDF.');
      return;
    }
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: 'environment' },
      });
      streamRef.current = stream;
      setCameraOpen(true);
      window.setTimeout(() => {
        if (videoRef.current) {
          videoRef.current.srcObject = stream;
          void videoRef.current.play();
        }
      }, 60);

      const BD = (window as unknown as { BarcodeDetector?: new (opts: { formats: string[] }) => BarcodeDetectorLike })
        .BarcodeDetector;
      if (BD) {
        const detector = new BD({ formats: ['qr_code'] });
        timerRef.current = window.setInterval(async () => {
          const vid = videoRef.current;
          if (!vid || vid.readyState < 2) return;
          try {
            const codes = await detector.detect(vid);
            const raw = codes?.[0]?.rawValue;
            if (raw && raw.length > 20) {
              stopCamera();
              await verifyQrString(raw);
            }
          } catch {
            // Keep scanning
          }
        }, 500);
      }
    } catch {
      setError(isHi ? 'कैमरा अनुमति नहीं मिली। कृपया फाइल अपलोड विकल्प चुनें।' : 'Camera permission denied. Use file upload below.');
    }
  };

  const captureCameraFrameAndVerify = async () => {
    const vid = videoRef.current;
    if (!vid) return;
    const canvas = document.createElement('canvas');
    canvas.width = vid.videoWidth || 1080;
    canvas.height = vid.videoHeight || 1080;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;
    ctx.drawImage(vid, 0, 0, canvas.width, canvas.height);
    const dataUrl = canvas.toDataURL('image/jpeg', 0.92);
    const b64 = dataUrl.split(',')[1] || '';
    stopCamera();
    setBusy(true);
    setError(null);
    try {
      const res = await apiFetch<AadhaarQrVerifyResult>(role, '/kyc/aadhaar/verify-qr', {
        method: 'POST',
        body: JSON.stringify({
          file_base64: b64,
          file_name: 'aadhaar_camera_capture.jpg',
          role,
          consent_accepted: true,
        }),
      });
      setSuccessMsg(res.message);
      onSuccess({
        verified: true,
        manualSubmitted: false,
        name: res.name,
        kycStatus: res.kyc_status,
        maskedAadhaar: res.masked_aadhaar,
      });
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not detect Aadhaar Secure QR in frame.');
    } finally {
      setBusy(false);
    }
  };

  const handleUploadQrFile = async (e?: React.FormEvent) => {
    e?.preventDefault();
    setError(null);
    if (!consent) {
      setError(isHi ? 'कृपया पहले आधार सत्यापन सहमति बॉक्स पर टिक करें।' : 'Please accept Aadhaar consent first.');
      return;
    }
    if (!selectedFile) {
      setError(isHi ? 'कृपया आधार कार्ड QR फोटो, e-Aadhaar PDF या Offline XML ZIP चुनें।' : 'Please choose a file first.');
      return;
    }

    setBusy(true);
    try {
      const b64 = await fileToBase64(selectedFile);
      const res = await apiFetch<AadhaarQrVerifyResult>(role, '/kyc/aadhaar/verify-qr', {
        method: 'POST',
        body: JSON.stringify({
          file_base64: b64,
          file_name: selectedFile.name,
          pdf_password: pdfPassword.trim() || undefined,
          share_code: shareCode.trim() || undefined,
          role,
          consent_accepted: true,
        }),
      });
      setNeedsPdfPassword(false);
      setNeedsShareCode(false);
      setSuccessMsg(res.message);
      onSuccess({
        verified: true,
        manualSubmitted: false,
        name: res.name,
        kycStatus: res.kyc_status,
        maskedAadhaar: res.masked_aadhaar,
      });
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'Verification failed';
      if (msg.includes('PDF_PASSWORD_REQUIRED')) {
        setNeedsPdfPassword(true);
      }
      if (msg.includes('SHARE_CODE_REQUIRED')) {
        setNeedsShareCode(true);
      }
      setError(msg.replace(/^(PDF_PASSWORD_REQUIRED|SHARE_CODE_REQUIRED|AGE_UNDER_18):\s*/i, ''));
    } finally {
      setBusy(false);
    }
  };

  const handleManualSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    if (!consent) {
      setError(isHi ? 'कृपया सहमति चेकबॉक्स पर टिक करें।' : 'Please accept consent to submit documents.');
      return;
    }
    if (!fullName.trim() || !dob.trim() || !frontFile || !backFile) {
      setError(
        isHi
          ? 'कृपया पूरा नाम, जन्म तिथि, आधार फ्रंट और बैक फोटो अपलोड करें।'
          : 'Full name, DOB, Aadhaar front photo and back photo are required.'
      );
      return;
    }
    if (last4.trim() && !/^\d{4}$/.test(last4.trim())) {
      setError(isHi ? 'केवल अंतिम 4 अंक दर्ज करें (या खाली छोड़ें)।' : 'Enter only the last 4 digits (or leave empty).');
      return;
    }

    setBusy(true);
    try {
      const [frontB64, backB64, selfieB64] = await Promise.all([
        fileToBase64(frontFile),
        fileToBase64(backFile),
        selfieFile ? fileToBase64(selfieFile) : Promise.resolve(undefined),
      ]);
      const res = await apiFetch<AadhaarManualResult>(role, '/kyc/aadhaar/manual-submit', {
        method: 'POST',
        body: JSON.stringify({
          full_name: fullName.trim(),
          dob: dob.trim(),
          last_4_digits: last4.trim() || undefined,
          aadhaar_front_base64: frontB64,
          aadhaar_front_file_name: frontFile.name,
          aadhaar_back_base64: backB64,
          aadhaar_back_file_name: backFile.name,
          selfie_base64: selfieB64,
          selfie_file_name: selfieFile?.name || 'selfie.jpg',
          role,
          consent_accepted: true,
        }),
      });
      setSuccessMsg(
        res.message ||
          (isHi ? 'दस्तावेज़ एडमिन समीक्षा के लिए सफलतापूर्वक जमा हुए।' : 'Documents submitted for Super Admin review.')
      );
      onSuccess({
        verified: false,
        manualSubmitted: true,
        name: res.name || fullName.trim(),
        kycStatus: res.kyc_status || 'manual_review_pending',
        maskedAadhaar: res.masked_aadhaar,
      });
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'Manual KYC submission failed';
      setError(msg.replace(/^AGE_UNDER_18:\s*/i, ''));
    } finally {
      setBusy(false);
    }
  };

  if (isVerified || isManualSubmitted) {
    return (
      <div className="p-4 sm:p-5 rounded-2xl border-2 border-emerald-200 bg-emerald-50 space-y-2">
        <div className="flex items-center gap-2.5 text-emerald-800">
          <CheckCircle2 className="w-6 h-6 shrink-0" />
          <div>
            <p className="text-sm font-extrabold">
              {isVerified
                ? isHi
                  ? 'आधार 18+ ई-केवाईसी (UIDAI हस्ताक्षरित) सत्यापित ✓'
                  : 'Aadhaar 18+ e-KYC Digitally Verified ✓'
                : isHi
                ? 'मैनुअल आधार KYC एडमिन समीक्षा हेतु जमा ✓'
                : 'Manual Aadhaar KYC Submitted for Review ✓'}
            </p>
            <p className="text-xs text-emerald-700 font-semibold">
              {verifiedName ? `${verifiedName} • ` : ''}
              {maskedAadhaar || (isVerified ? 'UIDAI Secure QR' : 'Pending Admin Verification')}
            </p>
          </div>
        </div>
        {successMsg && <p className="text-xs text-emerald-700">{successMsg}</p>}
      </div>
    );
  }

  return (
    <div className="space-y-4">
      <div className="p-3.5 rounded-2xl bg-amber-50 border border-amber-200 text-xs text-amber-900 space-y-1">
        <p className="font-extrabold flex items-center gap-1.5">
          <ShieldCheck className="w-4 h-4 text-amber-700" />
          {isHi ? 'उम्र 18+ और आधार से पहचान की जाँच ज़रूरी है' : 'Mandatory 18+ Age & Aadhaar KYC'}
        </p>
        <p className="leading-relaxed">
          {isHi
            ? 'आपका नाम आधार से स्वतः लिया जाएगा। हम कभी आपका 12 अंकों का पूरा आधार नंबर या बायोमेट्रिक डेटा सेव नहीं करते।'
            : 'Your legal name is verified directly from UIDAI Aadhaar data (18+ required). We never store full 12-digit Aadhaar numbers.'}
        </p>
      </div>

      <label className="flex items-start gap-2.5 p-3 rounded-xl border border-slate-200 bg-slate-50 text-xs text-slate-700 cursor-pointer">
        <input
          type="checkbox"
          checked={consent}
          onChange={(e) => setConsent(e.target.checked)}
          className="mt-0.5 accent-emerald-600"
        />
        <span>
          {isHi
            ? 'मैं अपनी मर्ज़ी से पार्टनर बनने और 18+ उम्र की जाँच के लिए अपनी आधार जानकारी या कागज़ात देने की इजाज़त देता हूँ।'
            : 'I voluntarily consent to share my UIDAI-signed Aadhaar QR/e-Aadhaar or document images solely for partner onboarding & 18+ verification.'}
        </span>
      </label>

      <div className="grid grid-cols-2 gap-2">
        <button
          type="button"
          onClick={() => {
            setMode('qr');
            setError(null);
          }}
          className={`p-2.5 rounded-xl border text-xs font-extrabold transition ${
            mode === 'qr'
              ? 'border-emerald-600 bg-emerald-50 text-emerald-900'
              : 'border-slate-200 bg-white text-slate-600 hover:bg-slate-50'
          }`}
        >
          {isHi ? 'तुरंत QR / e-Aadhaar PDF' : 'Instant QR / e-Aadhaar PDF'}
        </button>
        <button
          type="button"
          onClick={() => {
            stopCamera();
            setMode('manual');
            setError(null);
          }}
          className={`p-2.5 rounded-xl border text-xs font-extrabold transition ${
            mode === 'manual'
              ? 'border-emerald-600 bg-emerald-50 text-emerald-900'
              : 'border-slate-200 bg-white text-slate-600 hover:bg-slate-50'
          }`}
        >
          {isHi ? 'फ्रंट/बैक फोटो (मैनुअल समीक्षा)' : 'Photo Upload (Admin Review)'}
        </button>
      </div>

      {error && (
        <div className="flex items-start gap-2 p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-red-700">
          <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
          <span>{error}</span>
        </div>
      )}

      {mode === 'qr' ? (
        <div className="space-y-3 p-4 rounded-2xl border border-slate-200 bg-white">
          <div className="flex flex-wrap gap-2">
            <button
              type="button"
              onClick={cameraOpen ? stopCamera : openCameraScanner}
              className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl bg-slate-900 hover:bg-slate-800 text-white text-xs font-bold transition"
            >
              <Camera className="w-4 h-4" />
              {cameraOpen ? (isHi ? 'कैमरा बंद करें' : 'Close Camera') : isHi ? 'कैमरा से QR स्कैन करें' : 'Scan QR with Camera'}
            </button>
          </div>

          {cameraOpen && (
            <div className="space-y-2">
              <video ref={videoRef} playsInline muted className="w-full max-h-60 rounded-xl bg-black object-cover" />
              <button
                type="button"
                onClick={captureCameraFrameAndVerify}
                className="w-full py-2.5 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-extrabold"
              >
                {isHi ? 'QR फोटो कैप्चर करें और सत्यापित करें' : 'Capture Frame & Verify QR'}
              </button>
            </div>
          )}

          <div className="space-y-2.5">
            <label className="block text-xs font-bold text-slate-700">
              {isHi
                ? 'या आधार QR फोटो / e-Aadhaar PDF / Offline XML ZIP अपलोड करें'
                : 'Or Upload Aadhaar QR Image / e-Aadhaar PDF / Offline XML ZIP'}
            </label>
            <label className="flex items-center justify-center gap-2 p-4 rounded-xl border-2 border-dashed border-slate-300 bg-slate-50 hover:bg-slate-100 cursor-pointer text-xs font-bold text-slate-700">
              <FileUp className="w-4 h-4 text-emerald-600" />
              <span className="truncate max-w-[260px]">
                {selectedFile
                  ? selectedFile.name
                  : isHi
                  ? 'फ़ाइल चुनें (.jpg, .png, .pdf, .zip)'
                  : 'Choose file (.jpg, .png, .pdf, .zip)'}
              </span>
              <input
                type="file"
                accept="image/*,.pdf,.zip"
                className="hidden"
                onChange={(e) => {
                  const f = e.target.files?.[0] || null;
                  setSelectedFile(f);
                  setNeedsPdfPassword(Boolean(f && f.name.toLowerCase().endsWith('.pdf')));
                  setNeedsShareCode(Boolean(f && f.name.toLowerCase().endsWith('.zip')));
                  setError(null);
                }}
              />
            </label>

            {needsPdfPassword && (
              <div className="p-3 rounded-xl bg-blue-50 border border-blue-200 space-y-1.5">
                <label className="flex items-center gap-1.5 text-xs font-bold text-blue-900">
                  <KeyRound className="w-3.5 h-3.5" />
                  {isHi ? 'e-Aadhaar PDF पासवर्ड (जैसे ANIT1990)' : 'e-Aadhaar PDF Password (e.g. FIRST4CAPS+YEAR)'}
                </label>
                <input
                  type="password"
                  value={pdfPassword}
                  onChange={(e) => setPdfPassword(e.target.value)}
                  placeholder="e.g. RAVI1992"
                  className="w-full px-3 py-2 rounded-lg border border-blue-300 bg-white text-xs font-bold outline-none"
                />
              </div>
            )}

            {needsShareCode && (
              <div className="p-3 rounded-xl bg-blue-50 border border-blue-200 space-y-1.5">
                <label className="text-xs font-bold text-blue-900">
                  {isHi ? '4-अंकों का Offline e-KYC Share Code' : '4-Character Offline XML Share Code'}
                </label>
                <input
                  type="text"
                  maxLength={8}
                  value={shareCode}
                  onChange={(e) => setShareCode(e.target.value)}
                  placeholder="e.g. 1234"
                  className="w-full px-3 py-2 rounded-lg border border-blue-300 bg-white text-xs font-bold outline-none"
                />
              </div>
            )}

            <button
              type="button"
              disabled={busy || !selectedFile}
              onClick={() => handleUploadQrFile()}
              className="w-full py-3 rounded-xl bg-emerald-600 hover:bg-emerald-700 disabled:opacity-50 text-white text-xs font-extrabold flex items-center justify-center gap-2"
            >
              {busy ? <Loader2 className="w-4 h-4 animate-spin" /> : <Upload className="w-4 h-4" />}
              {isHi ? 'आधार सत्यापित करें' : 'Verify Aadhaar Now'}
            </button>

            <div className="pt-1">
              <button
                type="button"
                onClick={() => setShowQrHelp((prev) => !prev)}
                className="inline-flex items-center gap-1.5 text-xs font-bold text-emerald-700 hover:underline"
              >
                <HelpCircle className="w-3.5 h-3.5 shrink-0" />
                {isHi
                  ? 'QR काम नहीं कर रहा? आधिकारिक e-Aadhaar PDF डाउनलोड करें'
                  : 'QR not working? Download official e-Aadhaar PDF'}
              </button>

              {showQrHelp && (
                <div className="mt-2 p-3 rounded-xl bg-slate-50 border border-slate-200 space-y-2 text-xs">
                  <p className="text-slate-700 leading-relaxed">
                    {isHi
                      ? 'यदि पुराने आधार कार्ड का QR स्कैन नहीं हो रहा है, तो नीचे दिए लिंक से सीधे आधिकारिक UIDAI डाउनलोड पृष्ठ खोलकर अपना e-Aadhaar PDF डाउनलोड करें और ऊपर अपलोड करें।'
                      : 'If your Aadhaar card QR fails to verify, open the direct UIDAI e-Aadhaar download page below, download your e-Aadhaar PDF, and upload it above.'}
                  </p>
                  <a
                    href={UIDAI_EAADHAAR_DOWNLOAD_URL}
                    target="_blank"
                    rel="noopener noreferrer"
                    className="inline-flex items-center gap-1.5 px-3 py-2 rounded-lg border border-emerald-300 bg-white hover:bg-emerald-50 font-extrabold text-emerald-700 transition"
                  >
                    <ExternalLink className="w-3.5 h-3.5 shrink-0" />
                    <span>{isHi ? 'आधार डाउनलोड करें' : 'Download Aadhaar'}</span>
                  </a>
                  <p className="text-[11px] text-blue-700 break-all">{UIDAI_EAADHAAR_DOWNLOAD_URL}</p>
                </div>
              )}
            </div>
          </div>
        </div>
      ) : (
        <form onSubmit={handleManualSubmit} className="space-y-3 p-4 rounded-2xl border border-slate-200 bg-white">
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <div>
              <label className="block text-xs font-bold text-slate-700 mb-1">
                {isHi ? 'आधार के अनुसार पूरा नाम *' : 'Full Name as on Aadhaar *'}
              </label>
              <input
                type="text"
                value={fullName}
                onChange={(e) => setFullName(e.target.value)}
                required
                className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold outline-none focus:ring-2 focus:ring-emerald-500"
              />
            </div>
            <div>
              <label className="block text-xs font-bold text-slate-700 mb-1">
                {isHi ? 'जन्म तिथि (18+ अनिवार्य) *' : 'Date of Birth (18+ Required) *'}
              </label>
              <input
                type="date"
                value={dob}
                onChange={(e) => setDob(e.target.value)}
                required
                className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold outline-none focus:ring-2 focus:ring-emerald-500"
              />
            </div>
          </div>

          <div>
            <label className="block text-xs font-bold text-slate-700 mb-1">
              {isHi ? 'आधार के अंतिम 4 अंक (वैकल्पिक)' : 'Last 4 Digits Only (Optional)'}
            </label>
            <input
              type="text"
              inputMode="numeric"
              maxLength={4}
              value={last4}
              onChange={(e) => setLast4(e.target.value.replace(/\D/g, '').slice(0, 4))}
              placeholder="XXXX"
              className="w-36 px-3 py-2 rounded-xl border border-slate-300 text-xs font-bold tracking-widest outline-none"
            />
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-3 gap-2.5">
            <label className="p-3 rounded-xl border border-dashed border-slate-300 bg-slate-50 text-center cursor-pointer hover:bg-slate-100">
              <div className="text-[11px] font-bold text-slate-800">{isHi ? 'आधार फ्रंट *' : 'Aadhaar Front *'}</div>
              <div className="text-[10px] text-slate-500 truncate mt-1">{frontFile ? frontFile.name : 'Upload photo/PDF'}</div>
              <input type="file" accept="image/*,.pdf" className="hidden" onChange={(e) => setFrontFile(e.target.files?.[0] || null)} />
            </label>

            <label className="p-3 rounded-xl border border-dashed border-slate-300 bg-slate-50 text-center cursor-pointer hover:bg-slate-100">
              <div className="text-[11px] font-bold text-slate-800">{isHi ? 'आधार बैक *' : 'Aadhaar Back *'}</div>
              <div className="text-[10px] text-slate-500 truncate mt-1">{backFile ? backFile.name : 'Upload photo/PDF'}</div>
              <input type="file" accept="image/*,.pdf" className="hidden" onChange={(e) => setBackFile(e.target.files?.[0] || null)} />
            </label>

            <label className="p-3 rounded-xl border border-dashed border-slate-300 bg-slate-50 text-center cursor-pointer hover:bg-slate-100">
              <div className="text-[11px] font-bold text-slate-800">{isHi ? 'सेल्फी (वैकल्पिक)' : 'Selfie (Optional)'}</div>
              <div className="text-[10px] text-slate-500 truncate mt-1">{selfieFile ? selfieFile.name : 'Upload selfie'}</div>
              <input type="file" accept="image/*" capture="user" className="hidden" onChange={(e) => setSelfieFile(e.target.files?.[0] || null)} />
            </label>
          </div>

          <button
            type="submit"
            disabled={busy}
            className="w-full py-3 rounded-xl bg-emerald-600 hover:bg-emerald-700 disabled:opacity-50 text-white text-xs font-extrabold flex items-center justify-center gap-2"
          >
            {busy && <Loader2 className="w-4 h-4 animate-spin" />}
            {isHi ? 'समीक्षा के लिए दस्तावेज़ जमा करें' : 'Submit Documents for Admin Review'}
          </button>
        </form>
      )}
    </div>
  );
};

export default AadhaarKycStep;
