import React, { useEffect, useRef, useState } from 'react';
import { Camera, Loader2, Mic, QrCode, RotateCw, Upload, X } from 'lucide-react';
import { fileToBase64, parseSpokenProductQueryWeb, type PortalLang } from '../shared/apiClient';

interface CropRotateProps {
  file: File | null;
  lang: PortalLang;
  onCancel: () => void;
  onConfirm: (payload: {
    content_base64: string;
    filename: string;
    rotate_degrees: number;
    crop_x?: number;
    crop_y?: number;
    crop_w?: number;
    crop_h?: number;
  }) => Promise<void>;
}

export const VendorCropRotateModal: React.FC<CropRotateProps> = ({ file, lang, onCancel, onConfirm }) => {
  const isHi = lang === 'hi';
  const [rotateDeg, setRotateDeg] = useState(0);
  const [zoomMode, setZoomMode] = useState<'full' | 'center80' | 'tight65'>('full');
  const [previewUrl, setPreviewUrl] = useState<string>('');
  const [uploading, setUploading] = useState(false);

  useEffect(() => {
    if (!file) {
      setPreviewUrl('');
      return;
    }
    setRotateDeg(0);
    setZoomMode('full');
    const url = URL.createObjectURL(file);
    setPreviewUrl(url);
    return () => URL.revokeObjectURL(url);
  }, [file]);

  if (!file) return null;

  const scaleVal = zoomMode === 'center80' ? 1.25 : zoomMode === 'tight65' ? 1.54 : 1.0;

  const handleUpload = async () => {
    setUploading(true);
    try {
      const content_base64 = await fileToBase64(file);
      const frac = zoomMode === 'center80' ? 0.8 : zoomMode === 'tight65' ? 0.65 : 1.0;
      const margin = (1 - frac) / 2;
      await onConfirm({
        content_base64,
        filename: file.name || 'product.jpg',
        rotate_degrees: rotateDeg,
        ...(frac < 1.0 ? { crop_x: margin, crop_y: margin, crop_w: frac, crop_h: frac } : {}),
      });
    } finally {
      setUploading(false);
    }
  };

  return (
    <div className="fixed inset-0 z-[70] bg-slate-900/70 flex items-center justify-center p-4">
      <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-4 shadow-2xl">
        <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-2">
          <h4 className="text-sm font-black text-[#111827]">
            {isHi ? 'फ़ोटो सेट और क्रॉप करें' : 'Crop & Rotate Photo'}
          </h4>
          <button type="button" onClick={onCancel} className="p-1 text-[#4B5563]">
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="w-60 h-60 mx-auto rounded-xl border-2 border-[#0C8346] bg-slate-50 overflow-hidden flex items-center justify-center">
          {previewUrl && (
            <img
              src={previewUrl}
              alt="Preview"
              className="max-w-full max-h-full object-contain transition-transform duration-200"
              style={{ transform: `scale(${scaleVal}) rotate(${rotateDeg}deg)` }}
            />
          )}
        </div>

        <div className="flex flex-wrap items-center justify-center gap-2">
          <button
            type="button"
            onClick={() => setRotateDeg((d) => (d + 90) % 360)}
            className="px-3 py-1.5 rounded-lg border border-[#E5E7EB] text-xs font-bold flex items-center gap-1.5 hover:bg-slate-50"
          >
            <RotateCw className="w-3.5 h-3.5 text-[#0C8346]" />
            {isHi ? '90° घुमाएँ' : 'Rotate 90°'}
          </button>
          {[
            { id: 'full' as const, en: 'Full', hi: 'पूरा' },
            { id: 'center80' as const, en: 'Center 80%', hi: 'सेंटर क्रॉप' },
            { id: 'tight65' as const, en: 'Tight 65%', hi: 'ज़ूम क्रॉप' },
          ].map((opt) => (
            <button
              key={opt.id}
              type="button"
              onClick={() => setZoomMode(opt.id)}
              className={`px-3 py-1.5 rounded-lg text-xs font-bold border ${
                zoomMode === opt.id
                  ? 'bg-[#0C8346] text-white border-[#0C8346]'
                  : 'bg-white text-[#4B5563] border-[#E5E7EB]'
              }`}
            >
              {isHi ? opt.hi : opt.en}
            </button>
          ))}
        </div>

        <div className="flex justify-end gap-2 pt-2 border-t border-[#E5E7EB]">
          <button type="button" onClick={onCancel} className="px-4 py-2 text-xs font-bold text-[#4B5563]">
            {isHi ? 'रद्द करें' : 'Cancel'}
          </button>
          <button
            type="button"
            disabled={uploading}
            onClick={() => void handleUpload()}
            className="px-4 py-2 rounded-xl bg-[#0C8346] text-white text-xs font-extrabold flex items-center gap-1.5 disabled:opacity-60"
          >
            {uploading ? <Loader2 className="w-4 h-4 animate-spin" /> : <Upload className="w-4 h-4" />}
            {uploading ? (isHi ? 'अपलोड जारी...' : 'Uploading...') : isHi ? 'फ़ोटो अपलोड करें' : 'Apply & Upload'}
          </button>
        </div>
      </div>
    </div>
  );
};

interface VoiceProps {
  open: boolean;
  lang: PortalLang;
  onClose: () => void;
  onResult: (parsed: { raw: string; productQuery: string; suggestedUnit?: string }) => void;
}

export const VendorVoiceSearchModal: React.FC<VoiceProps> = ({ open, lang, onClose, onResult }) => {
  const isHi = lang === 'hi';
  const [speechLang, setSpeechLang] = useState<'hi-IN' | 'en-IN'>(isHi ? 'hi-IN' : 'en-IN');
  const [listening, setListening] = useState(false);
  const [note, setNote] = useState<string>('');
  const [fallbackText, setFallbackText] = useState('');
  const recogRef = useRef<any>(null);

  const stopRecog = () => {
    try {
      recogRef.current?.stop?.();
    } catch {
      // ignore
    }
    setListening(false);
  };

  const startRecog = (tag: 'hi-IN' | 'en-IN') => {
    stopRecog();
    const SpeechRec = (window as any).SpeechRecognition || (window as any).webkitSpeechRecognition;
    if (!SpeechRec) {
      setNote(
        isHi
          ? 'इस ब्राउज़र में माइक्रोफ़ोन वॉइस उपलब्ध नहीं है — नीचे टाइप करके खोजें।'
          : 'Browser SpeechRecognition is unavailable here — type below to search.'
      );
      return;
    }
    try {
      const recog = new SpeechRec();
      recog.lang = tag;
      recog.interimResults = false;
      recog.maxAlternatives = 1;
      recogRef.current = recog;
      setListening(true);
      setNote('');
      recog.onresult = (ev: any) => {
        const text = String(ev?.results?.[0]?.[0]?.transcript || '').trim();
        const compact = text.toLowerCase().replace(/[\s.,!?]+/g, '');
        const noise = new Set(['uh', 'um', 'hmm', 'hm', 'mm', 'ok', 'ah', 'haan', 'हम्', 'हूँ']);
        setListening(false);
        if (text.length >= 2 && compact.length >= 2 && !noise.has(compact)) {
          onResult(parseSpokenProductQueryWeb(text));
          onClose();
        } else {
          setNote(isHi ? 'आवाज़ साफ़ नहीं सुनाई दी। फिर से बोलें।' : 'Did not hear clearly. Try again or type below.');
        }
      };
      recog.onerror = (ev: any) => {
        setListening(false);
        setNote(
          ev?.error === 'not-allowed'
            ? isHi
              ? 'माइक की अनुमति नहीं मिली। नीचे टाइप करें।'
              : 'Microphone permission denied. Type below instead.'
            : isHi
            ? 'सुनने में समस्या आई। फिर से बोलें या नीचे लिखें।'
            : 'Voice capture notice. Retry or type below.'
        );
      };
      recog.onend = () => setListening(false);
      recog.start();
    } catch {
      setListening(false);
      setNote(isHi ? 'माइक शुरू नहीं हो सका — नीचे टाइप करें।' : 'Could not start mic — type below.');
    }
  };

  useEffect(() => {
    if (open) {
      setFallbackText('');
      const initial = isHi ? 'hi-IN' : 'en-IN';
      setSpeechLang(initial);
      startRecog(initial);
    } else {
      stopRecog();
    }
    return () => stopRecog();
  }, [open, isHi]);

  if (!open) return null;

  return (
    <div className="fixed inset-0 z-[70] bg-slate-900/60 flex items-center justify-center p-4">
      <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-4 shadow-2xl">
        <div className="flex items-center justify-between">
          <h4 className="text-sm font-black text-[#111827]">
            {isHi ? 'बोलकर प्रोडक्ट खोजें' : 'Voice Product Search'}
          </h4>
          <button type="button" onClick={onClose} className="p-1 text-[#4B5563]">
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="flex items-center justify-center gap-2">
          {(['hi-IN', 'en-IN'] as const).map((tag) => (
            <button
              key={tag}
              type="button"
              onClick={() => {
                setSpeechLang(tag);
                startRecog(tag);
              }}
              className={`px-3 py-1 rounded-lg text-xs font-bold border ${
                speechLang === tag ? 'bg-[#0C8346] text-white border-[#0C8346]' : 'bg-white text-[#4B5563] border-[#E5E7EB]'
              }`}
            >
              {tag === 'hi-IN' ? 'हिंदी' : 'English'}
            </button>
          ))}
        </div>

        <div className="flex flex-col items-center gap-2 py-3">
          <button
            type="button"
            onClick={() => startRecog(speechLang)}
            className={`w-16 h-16 rounded-full flex items-center justify-center shadow ${
              listening ? 'bg-[#0C8346] text-white animate-pulse' : 'bg-[#0C8346]/10 text-[#0C8346]'
            }`}
          >
            <Mic className="w-7 h-7" />
          </button>
          <p className="text-xs font-semibold text-center text-[#4B5563]">
            {listening
              ? isHi
                ? 'सुन रहे हैं... (जैसे "2 लीटर सरसों तेल" या "5 किलो आलू")'
                : 'Listening... speak e.g. "2 L mustard oil" or "5 kg potato"'
              : note || (isHi ? 'माइक बटन दबाएँ या नीचे लिखें' : 'Tap mic to retry or type below')}
          </p>
        </div>

        <form
          onSubmit={(e) => {
            e.preventDefault();
            if (fallbackText.trim()) {
              onResult(parseSpokenProductQueryWeb(fallbackText.trim()));
              onClose();
            }
          }}
          className="flex gap-2"
        >
          <input
            type="text"
            value={fallbackText}
            onChange={(e) => setFallbackText(e.target.value)}
            placeholder={isHi ? 'या यहाँ लिखें: 2 लीटर सरसों तेल' : 'Or type: 2 L mustard oil'}
            className="flex-1 px-3 py-2 rounded-xl border border-[#E5E7EB] text-xs font-semibold"
          />
          <button type="submit" className="px-4 py-2 rounded-xl bg-[#0C8346] text-white text-xs font-extrabold">
            {isHi ? 'खोजें' : 'Search'}
          </button>
        </form>
      </div>
    </div>
  );
};

interface BarcodeProps {
  open: boolean;
  lang: PortalLang;
  onClose: () => void;
  onDetected: (barcode: string) => void;
}

export const VendorBarcodeScannerModal: React.FC<BarcodeProps> = ({ open, lang, onClose, onDetected }) => {
  const isHi = lang === 'hi';
  const videoRef = useRef<HTMLVideoElement | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const timerRef = useRef<number | null>(null);
  const [camStatus, setCamStatus] = useState<'starting' | 'active' | 'unsupported'>('starting');
  const [manualCode, setManualCode] = useState('');

  const stopCamera = () => {
    if (timerRef.current) {
      window.clearInterval(timerRef.current);
      timerRef.current = null;
    }
    if (streamRef.current) {
      streamRef.current.getTracks().forEach((t) => t.stop());
      streamRef.current = null;
    }
  };

  useEffect(() => {
    if (!open) {
      stopCamera();
      return;
    }
    setManualCode('');
    const BarcodeDet = (window as any).BarcodeDetector;
    if (!BarcodeDet || !navigator.mediaDevices?.getUserMedia) {
      setCamStatus('unsupported');
      return;
    }
    let cancelled = false;
    setCamStatus('starting');
    navigator.mediaDevices
      .getUserMedia({ video: { facingMode: 'environment' } })
      .then((stream) => {
        if (cancelled) {
          stream.getTracks().forEach((t) => t.stop());
          return;
        }
        streamRef.current = stream;
        if (videoRef.current) {
          videoRef.current.srcObject = stream;
          void videoRef.current.play().catch(() => {});
        }
        setCamStatus('active');
        const detector = new BarcodeDet({
          formats: ['ean_13', 'ean_8', 'upc_a', 'upc_e', 'code_128', 'qr_code'],
        });
        timerRef.current = window.setInterval(async () => {
          if (!videoRef.current || videoRef.current.readyState < 2) return;
          try {
            const codes = await detector.detect(videoRef.current);
            const val = String(codes?.[0]?.rawValue || '').trim();
            if (val) {
              stopCamera();
              onDetected(val);
              onClose();
            }
          } catch {
            // keep scanning
          }
        }, 450);
      })
      .catch(() => {
        if (!cancelled) setCamStatus('unsupported');
      });

    return () => {
      cancelled = true;
      stopCamera();
    };
  }, [open]);

  if (!open) return null;

  return (
    <div className="fixed inset-0 z-[70] bg-slate-900/70 flex items-center justify-center p-4">
      <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-4 shadow-2xl">
        <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-2">
          <h4 className="text-sm font-black text-[#111827] flex items-center gap-2">
            <QrCode className="w-4 h-4 text-[#0C8346]" />
            {isHi ? 'बारकोड स्कैन करें' : 'Scan Product Barcode'}
          </h4>
          <button type="button" onClick={onClose} className="p-1 text-[#4B5563]">
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="rounded-xl overflow-hidden bg-slate-950 aspect-video flex items-center justify-center relative">
          {camStatus === 'unsupported' ? (
            <div className="p-4 text-center text-white space-y-2">
              <Camera className="w-8 h-8 mx-auto text-slate-400" />
              <p className="text-xs text-slate-300">
                {isHi
                  ? 'ब्राउज़र कैमरा बारकोड रीडर उपलब्ध नहीं है — नीचे बारकोड नंबर लिखें।'
                  : 'Live camera barcode detection unavailable on this browser — enter barcode manually below.'}
              </p>
            </div>
          ) : (
            <>
              <video ref={videoRef} playsInline muted className="w-full h-full object-cover" />
              {/* Rectangular barcode scan window overlay with corner guides */}
              <div className="pointer-events-none absolute inset-0 bg-black/50 flex items-center justify-center">
                <div className="relative w-64 h-28 rounded-xl border border-white/60 bg-transparent shadow-[0_0_0_999px_rgba(0,0,0,0.45)]">
                  <span className="absolute -top-0.5 -left-0.5 w-5 h-5 border-t-4 border-l-4 border-[#D49A1A] rounded-tl-lg" />
                  <span className="absolute -top-0.5 -right-0.5 w-5 h-5 border-t-4 border-r-4 border-[#D49A1A] rounded-tr-lg" />
                  <span className="absolute -bottom-0.5 -left-0.5 w-5 h-5 border-b-4 border-l-4 border-[#D49A1A] rounded-bl-lg" />
                  <span className="absolute -bottom-0.5 -right-0.5 w-5 h-5 border-b-4 border-r-4 border-[#D49A1A] rounded-br-lg" />
                </div>
              </div>
            </>
          )}
        </div>

        <form
          onSubmit={(e) => {
            e.preventDefault();
            if (manualCode.trim()) {
              stopCamera();
              onDetected(manualCode.trim());
              onClose();
            }
          }}
          className="flex gap-2"
        >
          <input
            type="text"
            value={manualCode}
            onChange={(e) => setManualCode(e.target.value)}
            placeholder="EAN-13 / UPC / SKU (e.g. 8901314010012)"
            className="flex-1 px-3 py-2 rounded-xl border border-[#E5E7EB] text-xs font-semibold"
          />
          <button type="submit" className="px-4 py-2 rounded-xl bg-[#0C8346] text-white text-xs font-extrabold">
            {isHi ? 'खोजें' : 'Look Up'}
          </button>
        </form>
      </div>
    </div>
  );
};

interface LanguageModalProps {
  open: boolean;
  currentLang: PortalLang;
  onClose: () => void;
  onSave: (chosen: PortalLang) => void;
}

export const VendorChooseLanguageModal: React.FC<LanguageModalProps> = ({ open, currentLang, onClose, onSave }) => {
  const [chosen, setChosen] = useState<PortalLang>(currentLang);
  useEffect(() => {
    if (open) setChosen(currentLang);
  }, [open, currentLang]);

  if (!open) return null;
  const isHi = chosen === 'hi';

  return (
    <div className="fixed inset-0 z-[70] bg-slate-900/60 flex items-center justify-center p-4">
      <div className="bg-white rounded-2xl max-w-sm w-full p-5 space-y-4 shadow-2xl border border-[#E5E7EB]">
        <div className="flex items-center justify-between">
          <h3 className="text-base font-black text-[#111827]">
            {isHi ? 'भाषा चुनें' : 'Choose Language'}
          </h3>
          <button type="button" onClick={onClose} className="p-1 text-[#4B5563]">
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="space-y-2.5">
          {[
            { id: 'en' as const, title: 'English', desc: 'Menus and product fields in English' },
            { id: 'hi' as const, title: 'हिंदी (Hindi)', desc: 'आसान रोज़मर्रा की बोलचाल की हिंदी' },
          ].map((opt) => (
            <label
              key={opt.id}
              className={`flex items-start gap-3 p-3 rounded-xl border cursor-pointer ${
                chosen === opt.id ? 'border-[#0C8346] bg-[#0C8346]/8' : 'border-[#E5E7EB] hover:bg-slate-50'
              }`}
            >
              <input
                type="radio"
                name="vendor_lang_choice"
                checked={chosen === opt.id}
                onChange={() => setChosen(opt.id)}
                className="mt-1 accent-[#0C8346]"
              />
              <div>
                <div className="text-sm font-bold text-[#111827]">{opt.title}</div>
                <div className="text-xs text-[#4B5563]">{opt.desc}</div>
              </div>
            </label>
          ))}
        </div>

        <div className="flex justify-end gap-2 pt-2 border-t border-[#E5E7EB]">
          <button type="button" onClick={onClose} className="px-4 py-2 text-xs font-bold text-[#4B5563]">
            {currentLang === 'hi' ? 'रद्द करें' : 'Cancel'}
          </button>
          <button
            type="button"
            onClick={() => {
              onSave(chosen);
              onClose();
            }}
            className="px-4 py-2 rounded-xl bg-[#0C8346] text-white text-xs font-extrabold"
          >
            {isHi ? 'सहेजें और जारी रखें' : 'Save & Continue'}
          </button>
        </div>
      </div>
    </div>
  );
};
