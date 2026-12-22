import React, { useEffect, useRef, useState } from 'react';
import { Upload, X, Sparkles, Link as LinkIcon, RotateCcw } from 'lucide-react';
import { adminApi } from '../api';

export interface PhotoStudioTarget {
  kind: 'catalog' | 'pending';
  id: string;
  name: string;
  subtitle?: string;
  currentImageUrl?: string;
}

interface PhotoStudioModalProps {
  target: PhotoStudioTarget;
  onClose: () => void;
  onSaved: (result: { id: string; kind: 'catalog' | 'pending'; image_url: string; image_verified: boolean; image_source: string }) => void;
}

export const PhotoStudioModal: React.FC<PhotoStudioModalProps> = ({ target, onClose, onSaved }) => {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);

  const [dragActive, setDragActive] = useState(false);
  const [sourceImage, setSourceImage] = useState<HTMLImageElement | null>(null);
  const [sourceDataUrl, setSourceDataUrl] = useState<string | null>(null);
  const [sourceFileBase64, setSourceFileBase64] = useState<string | null>(null);
  const [urlInput, setUrlInput] = useState('');
  const [loadedUrl, setLoadedUrl] = useState<string | null>(null);
  const [canvasTainted, setCanvasTainted] = useState(false);

  const [paddingPct, setPaddingPct] = useState<number>(10);
  const [brightness, setBrightness] = useState<number>(100);
  const [contrast, setContrast] = useState<number>(104);
  const [autoCenterWhite, setAutoCenterWhite] = useState<boolean>(true);
  const [saving, setSaving] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  // Load existing photo into preview when modal opens
  useEffect(() => {
    const initial = adminApi.resolveMediaUrl(target.currentImageUrl || '');
    if (!initial) return;
    setUrlInput(initial);
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.onload = () => {
      setSourceImage(img);
      setLoadedUrl(initial);
      setCanvasTainted(false);
    };
    img.onerror = () => {
      const imgFallback = new Image();
      imgFallback.onload = () => {
        setSourceImage(imgFallback);
        setLoadedUrl(initial);
        setCanvasTainted(true);
      };
      imgFallback.src = initial;
    };
    img.src = initial;
  }, [target.currentImageUrl]);

  // Render live 512x512 #FFFFFF square canvas preview
  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    const size = 512;
    canvas.width = size;
    canvas.height = size;
    ctx.fillStyle = '#FFFFFF';
    ctx.fillRect(0, 0, size, size);

    if (!sourceImage) return;

    ctx.save();
    ctx.filter = `brightness(${brightness}%) contrast(${contrast}%)`;
    const padPx = Math.round((size * paddingPct) / 100);
    const inner = Math.max(64, size - padPx * 2);

    const nw = sourceImage.naturalWidth || sourceImage.width || 1;
    const nh = sourceImage.naturalHeight || sourceImage.height || 1;
    const scale = Math.min(inner / nw, inner / nh);
    const dw = Math.round(nw * scale);
    const dh = Math.round(nh * scale);
    const dx = autoCenterWhite ? Math.round((size - dw) / 2) : padPx;
    const dy = autoCenterWhite ? Math.round((size - dh) / 2) : padPx;
    ctx.drawImage(sourceImage, dx, dy, dw, dh);
    ctx.restore();
  }, [sourceImage, paddingPct, brightness, contrast, autoCenterWhite]);

  const handleFile = (file: File) => {
    setErrorMsg(null);
    if (!file.type.startsWith('image/')) {
      setErrorMsg('Please select a JPEG, PNG, or WebP image file.');
      return;
    }
    const reader = new FileReader();
    reader.onload = () => {
      const dataUrl = String(reader.result || '');
      const idx = dataUrl.indexOf(',');
      setSourceDataUrl(dataUrl);
      setSourceFileBase64(idx >= 0 ? dataUrl.slice(idx + 1) : dataUrl);
      setLoadedUrl(null);
      setCanvasTainted(false);
      const img = new Image();
      img.onload = () => setSourceImage(img);
      img.onerror = () => setErrorMsg('Could not decode image file.');
      img.src = dataUrl;
    };
    reader.readAsDataURL(file);
  };

  const handleLoadUrl = () => {
    const clean = urlInput.trim();
    if (!clean.startsWith('https://') && !clean.startsWith('http://')) {
      setErrorMsg('Enter a valid http:// or https:// image URL.');
      return;
    }
    setErrorMsg(null);
    setSourceFileBase64(null);
    setSourceDataUrl(null);
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.onload = () => {
      setSourceImage(img);
      setLoadedUrl(clean);
      setCanvasTainted(false);
    };
    img.onerror = () => {
      // Still allow server-side download/framing if host blocks browser CORS
      setLoadedUrl(clean);
      setSourceImage(null);
      setCanvasTainted(true);
      setErrorMsg('Direct browser preview blocked by CORS — server will fetch & frame this URL when you click Save.');
    };
    img.src = clean;
  };

  const handleResetControls = () => {
    setPaddingPct(10);
    setBrightness(100);
    setContrast(104);
    setAutoCenterWhite(true);
  };

  const handleSave = async () => {
    setSaving(true);
    setErrorMsg(null);
    try {
      const payload: {
        content_base64?: string;
        image_url?: string;
        padding_pct: number;
        brightness: number;
        contrast: number;
        trim_white: boolean;
      } = {
        padding_pct: paddingPct / 100,
        brightness: brightness / 100,
        contrast: contrast / 100,
        trim_white: autoCenterWhite,
      };

      if (sourceFileBase64 && sourceDataUrl) {
        // Send original high-res upload so server performs crisp white-trim + 512x512 WebP encode
        payload.content_base64 = sourceFileBase64;
      } else if (loadedUrl) {
        if (!canvasTainted && canvasRef.current) {
          try {
            const webpData = canvasRef.current.toDataURL('image/webp', 0.88);
            const idx = webpData.indexOf(',');
            payload.content_base64 = idx >= 0 ? webpData.slice(idx + 1) : webpData;
          } catch {
            payload.image_url = loadedUrl;
          }
        } else {
          payload.image_url = loadedUrl;
        }
      } else {
        setErrorMsg('Upload an image file or load a valid image URL first.');
        setSaving(false);
        return;
      }

      if (target.kind === 'catalog') {
        const res = await adminApi.uploadStudioPhoto(target.id, payload);
        onSaved({
          id: target.id,
          kind: 'catalog',
          image_url: res.image_url,
          image_verified: true,
          image_source: res.image_source || 'admin_studio',
        });
      } else {
        const res = await adminApi.uploadPendingSubmissionStudioPhoto(target.id, payload);
        onSaved({
          id: target.id,
          kind: 'pending',
          image_url: res.image_url,
          image_verified: true,
          image_source: 'admin_studio',
        });
      }
      onClose();
    } catch (e: unknown) {
      const msg = e instanceof Error ? e.message : 'Failed to save studio photo';
      setErrorMsg(msg);
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="fixed inset-0 z-50 bg-slate-900/60 backdrop-blur-xs flex items-center justify-center p-4">
      <div className="bg-white rounded-2xl border border-slate-200 shadow-2xl w-full max-w-3xl overflow-hidden">
        <div className="px-5 py-3.5 border-b border-slate-100 flex items-center justify-between bg-emerald-50/60">
          <div className="flex items-center gap-2 min-w-0">
            <Sparkles className="w-4 h-4 text-emerald-700 shrink-0" />
            <div className="min-w-0">
              <h3 className="text-sm font-bold text-slate-900 truncate">Photo Studio — {target.name}</h3>
              {target.subtitle && <p className="text-[11px] text-slate-500 truncate">{target.subtitle}</p>}
            </div>
          </div>
          <button onClick={onClose} className="p-1 rounded-lg hover:bg-white text-slate-500">
            <X className="w-4 h-4" />
          </button>
        </div>

        <div className="p-5 grid grid-cols-1 md:grid-cols-2 gap-5 text-xs">
          {/* Live 512x512 Pure #FFFFFF Square Canvas Preview */}
          <div className="flex flex-col items-center gap-2">
            <div className="w-full max-w-[300px] aspect-square rounded-2xl border-2 border-emerald-200 bg-white shadow-inner overflow-hidden flex items-center justify-center relative">
              <canvas ref={canvasRef} className="w-full h-full object-contain" />
              {!sourceImage && (
                <div className="absolute inset-0 flex flex-col items-center justify-center text-slate-400 text-[11px] p-4 text-center pointer-events-none">
                  <Upload className="w-6 h-6 mb-1.5 opacity-60" />
                  <span>{loadedUrl ? 'URL ready for server-side framing' : 'Drop a photo or paste a URL'}</span>
                </div>
              )}
            </div>
            <span className="text-[11px] font-semibold text-slate-500">
              Exact Customer Card Preview · 512×512 Pure #FFFFFF WebP
            </span>
          </div>

          {/* Controls */}
          <div className="space-y-4">
            <div
              onDragOver={(e) => {
                e.preventDefault();
                setDragActive(true);
              }}
              onDragLeave={() => setDragActive(false)}
              onDrop={(e) => {
                e.preventDefault();
                setDragActive(false);
                const f = e.dataTransfer.files?.[0];
                if (f) handleFile(f);
              }}
              onClick={() => fileInputRef.current?.click()}
              className={`border-2 border-dashed rounded-xl p-4 text-center cursor-pointer transition ${
                dragActive ? 'border-emerald-500 bg-emerald-50' : 'border-slate-300 hover:border-emerald-400 bg-slate-50'
              }`}
            >
              <Upload className="w-5 h-5 mx-auto mb-1 text-emerald-700" />
              <div className="font-bold text-slate-800">Drag & Drop Image or Click to Browse</div>
              <div className="text-[10px] text-slate-500 mt-0.5">JPEG, PNG, or WebP · max 5 MB</div>
              <input
                ref={fileInputRef}
                type="file"
                accept="image/jpeg,image/png,image/webp"
                className="hidden"
                onChange={(e) => {
                  const f = e.target.files?.[0];
                  if (f) handleFile(f);
                }}
              />
            </div>

            <div className="space-y-1">
              <label className="font-bold text-slate-700 flex items-center gap-1">
                <LinkIcon className="w-3.5 h-3.5" />
                <span>Or Paste Image URL</span>
              </label>
              <div className="flex gap-2">
                <input
                  type="url"
                  value={urlInput}
                  onChange={(e) => setUrlInput(e.target.value)}
                  placeholder="https://..."
                  className="flex-1 px-2.5 py-1.5 border border-slate-200 rounded-lg text-[11px] outline-none focus:border-emerald-500"
                />
                <button
                  type="button"
                  onClick={handleLoadUrl}
                  className="px-3 py-1.5 bg-slate-900 text-white rounded-lg font-bold text-[11px] hover:bg-slate-800"
                >
                  Load
                </button>
              </div>
            </div>

            <div className="space-y-2.5 bg-slate-50 rounded-xl p-3 border border-slate-200">
              <div className="flex items-center justify-between">
                <span className="font-bold text-slate-800">Framing & Tone</span>
                <button
                  type="button"
                  onClick={handleResetControls}
                  className="text-[10px] font-semibold text-emerald-700 hover:underline flex items-center gap-1"
                >
                  <RotateCcw className="w-3 h-3" />
                  Reset
                </button>
              </div>

              <label className="block">
                <div className="flex justify-between text-[11px] font-semibold text-slate-600 mb-0.5">
                  <span>Margin / Zoom Padding</span>
                  <span>{paddingPct}%</span>
                </div>
                <input
                  type="range"
                  min={0}
                  max={25}
                  step={1}
                  value={paddingPct}
                  onChange={(e) => setPaddingPct(Number(e.target.value))}
                  className="w-full accent-emerald-600"
                />
              </label>

              <label className="block">
                <div className="flex justify-between text-[11px] font-semibold text-slate-600 mb-0.5">
                  <span>Brightness</span>
                  <span>{brightness}%</span>
                </div>
                <input
                  type="range"
                  min={70}
                  max={140}
                  step={1}
                  value={brightness}
                  onChange={(e) => setBrightness(Number(e.target.value))}
                  className="w-full accent-emerald-600"
                />
              </label>

              <label className="block">
                <div className="flex justify-between text-[11px] font-semibold text-slate-600 mb-0.5">
                  <span>Contrast</span>
                  <span>{contrast}%</span>
                </div>
                <input
                  type="range"
                  min={70}
                  max={150}
                  step={1}
                  value={contrast}
                  onChange={(e) => setContrast(Number(e.target.value))}
                  className="w-full accent-emerald-600"
                />
              </label>

              <label className="flex items-center gap-2 text-[11px] font-semibold text-slate-700 cursor-pointer pt-1">
                <input
                  type="checkbox"
                  checked={autoCenterWhite}
                  onChange={(e) => setAutoCenterWhite(e.target.checked)}
                />
                <span>Auto-Center &amp; Trim Near-White Margins</span>
              </label>
            </div>

            {errorMsg && (
              <div className="px-3 py-2 rounded-lg bg-rose-50 border border-rose-200 text-[11px] font-semibold text-rose-700">
                {errorMsg}
              </div>
            )}

            <div className="flex items-center justify-end gap-2 pt-1">
              <button
                type="button"
                onClick={onClose}
                className="px-3.5 py-2 rounded-xl border border-slate-200 text-slate-700 font-bold hover:bg-slate-50"
              >
                Cancel
              </button>
              <button
                type="button"
                disabled={saving || (!sourceFileBase64 && !loadedUrl)}
                onClick={() => void handleSave()}
                className="px-4 py-2 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white font-bold shadow-xs disabled:opacity-50"
              >
                {saving ? 'Saving WebP...' : 'Save Studio Photo'}
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>
  );
};
