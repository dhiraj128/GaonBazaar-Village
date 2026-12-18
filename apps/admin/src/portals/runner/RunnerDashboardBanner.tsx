import React, { useEffect, useRef } from 'react';
import { MapPin, Power } from 'lucide-react';

interface RunnerDashboardBannerProps {
  isOnline: boolean;
  isHindi: boolean;
  isVisible?: boolean;
  locationLabel: string;
  hasAuthorizedLocation?: boolean;
  onToggleDuty: () => void;
  onTapLocation?: () => void;
  debugProgress?: number;
}

const CYCLE_MS = 24000; // 4 scenes * ~6 seconds each

function clamp01(v: number): number {
  return Math.max(0, Math.min(1, v));
}

function drawRoundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number
) {
  const rad = Math.min(r, w / 2, h / 2);
  ctx.beginPath();
  ctx.moveTo(x + rad, y);
  ctx.arcTo(x + w, y, x + w, y + h, rad);
  ctx.arcTo(x + w, y + h, x, y + h, rad);
  ctx.arcTo(x, y + h, x, y, rad);
  ctx.arcTo(x, y, x + w, y, rad);
  ctx.closePath();
}

function drawCloud(ctx: CanvasRenderingContext2D, x: number, y: number, scale: number) {
  ctx.fillStyle = 'rgba(255,255,255,0.22)';
  ctx.beginPath();
  ctx.ellipse(x, y, 22 * scale, 10 * scale, 0, 0, Math.PI * 2);
  ctx.ellipse(x - 14 * scale, y + 3 * scale, 13 * scale, 7 * scale, 0, 0, Math.PI * 2);
  ctx.ellipse(x + 15 * scale, y + 3 * scale, 14 * scale, 7 * scale, 0, 0, Math.PI * 2);
  ctx.fill();
}

function drawTree(ctx: CanvasRenderingContext2D, x: number, roadTop: number, sway: number, h: number) {
  ctx.fillStyle = '#5C4033';
  ctx.fillRect(x - 3, roadTop - h * 0.45, 6, h * 0.45);
  ctx.fillStyle = '#15803D';
  ctx.beginPath();
  ctx.arc(x + sway, roadTop - h * 0.58, h * 0.34, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#22C55E';
  ctx.beginPath();
  ctx.arc(x - h * 0.14 + sway, roadTop - h * 0.5, h * 0.24, 0, Math.PI * 2);
  ctx.arc(x + h * 0.16 + sway, roadTop - h * 0.5, h * 0.24, 0, Math.PI * 2);
  ctx.fill();
}

function drawRiderAndBike(
  ctx: CanvasRenderingContext2D,
  x: number,
  groundY: number,
  opts: { wheelRot: number; bounce: number; parked?: boolean; leanAngle?: number; holdingParcel?: boolean }
) {
  ctx.save();
  ctx.translate(x, groundY + opts.bounce);
  if (opts.leanAngle) ctx.rotate(opts.leanAngle);

  // Soft shadow
  ctx.fillStyle = 'rgba(0,0,0,0.28)';
  ctx.beginPath();
  ctx.ellipse(0, -opts.bounce + 2, 34, 5, 0, 0, Math.PI * 2);
  ctx.fill();

  const drawWheel = (cx: number, cy: number) => {
    ctx.fillStyle = '#0F172A';
    ctx.beginPath();
    ctx.arc(cx, cy, 12, 0, Math.PI * 2);
    ctx.fill();
    ctx.strokeStyle = '#CBD5E1';
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.arc(cx, cy, 7.5, 0, Math.PI * 2);
    ctx.stroke();
    ctx.strokeStyle = '#94A3B8';
    ctx.lineWidth = 1.4;
    for (let s = 0; s < 4; s++) {
      const a = opts.wheelRot + (s * Math.PI) / 2;
      ctx.beginPath();
      ctx.moveTo(cx, cy);
      ctx.lineTo(cx + Math.cos(a) * 7, cy + Math.sin(a) * 7);
      ctx.stroke();
    }
    ctx.fillStyle = '#1D4ED8';
    ctx.beginPath();
    ctx.arc(cx, cy, 2.4, 0, Math.PI * 2);
    ctx.fill();
  };

  drawWheel(-22, -12);
  drawWheel(24, -12);

  // Frame & mudguard
  ctx.strokeStyle = '#1D4ED8';
  ctx.lineWidth = 4;
  ctx.lineCap = 'round';
  ctx.beginPath();
  ctx.moveTo(-22, -12);
  ctx.lineTo(-4, -28);
  ctx.lineTo(14, -30);
  ctx.lineTo(24, -12);
  ctx.stroke();

  // Engine block
  ctx.fillStyle = '#475569';
  drawRoundedRect(ctx, -6, -24, 14, 11, 3);
  ctx.fill();

  // Delivery bag on back carrier
  ctx.fillStyle = '#1E3A8A';
  drawRoundedRect(ctx, -33, -46, 20, 17, 4);
  ctx.fill();
  ctx.fillStyle = '#F59E0B';
  ctx.fillRect(-31, -40, 16, 4);

  // Fuel tank & headlight
  ctx.fillStyle = '#2563EB';
  ctx.beginPath();
  ctx.ellipse(9, -31, 9, 4.5, 0, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#FEF08A';
  ctx.beginPath();
  ctx.arc(23, -34, 3.2, 0, Math.PI * 2);
  ctx.fill();

  // Handlebars
  ctx.strokeStyle = '#E2E8F0';
  ctx.lineWidth = 2.6;
  ctx.beginPath();
  ctx.moveTo(15, -31);
  ctx.lineTo(19, -43);
  ctx.lineTo(13, -45);
  ctx.stroke();

  // Rider torso (royal blue uniform jacket)
  ctx.fillStyle = '#1D4ED8';
  drawRoundedRect(ctx, -12, -52, 16, 20, 5);
  ctx.fill();
  // Reflective safety stripe
  ctx.fillStyle = '#FACC15';
  ctx.fillRect(-11, -42, 14, 3);

  // Rider leg
  ctx.strokeStyle = '#0F172A';
  ctx.lineWidth = 5;
  ctx.beginPath();
  ctx.moveTo(-4, -34);
  ctx.lineTo(4, -22);
  ctx.lineTo(3, -13);
  ctx.stroke();

  // Rider arm reaching handlebar or holding parcel
  ctx.strokeStyle = '#2563EB';
  ctx.lineWidth = 4.5;
  ctx.beginPath();
  ctx.moveTo(1, -48);
  if (opts.holdingParcel) {
    ctx.lineTo(15, -45);
  } else {
    ctx.lineTo(13, -45);
  }
  ctx.stroke();

  // Navy-white helmet & visor
  ctx.fillStyle = '#0A1D45';
  ctx.beginPath();
  ctx.arc(-3, -59, 8.5, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#38BDF8';
  drawRoundedRect(ctx, -1, -63, 7.5, 5, 2);
  ctx.fill();

  ctx.restore();
}

function drawParcelBox(ctx: CanvasRenderingContext2D, x: number, y: number, w = 14, h = 12) {
  ctx.fillStyle = '#D97706';
  drawRoundedRect(ctx, x, y, w, h, 2.5);
  ctx.fill();
  ctx.fillStyle = '#FDE68A';
  ctx.fillRect(x + w * 0.4, y, w * 0.2, h);
}

function renderBannerScene(
  ctx: CanvasRenderingContext2D,
  w: number,
  h: number,
  progress: number,
  isOnline: boolean
) {
  const skyGrad = ctx.createLinearGradient(0, 0, 0, h);
  skyGrad.addColorStop(0, '#0A1D45');
  skyGrad.addColorStop(0.55, '#132E6B');
  skyGrad.addColorStop(1, '#1E3A8A');
  ctx.fillStyle = skyGrad;
  ctx.fillRect(0, 0, w, h);

  const roadTop = h * 0.68;
  const groundY = h * 0.84;

  // Clouds drift across entire sky
  const cloudShift = isOnline ? (progress * w * 1.4) % (w + 120) : 0;
  drawCloud(ctx, ((w * 0.2 - cloudShift + w + 120) % (w + 120)) - 60, h * 0.22, 0.9);
  drawCloud(ctx, ((w * 0.65 - cloudShift * 0.7 + w + 120) % (w + 120)) - 60, h * 0.16, 1.05);

  if (!isOnline) {
    // Calm stationary off-duty countryside dusk backdrop + parked bike
    ctx.fillStyle = '#14532D';
    ctx.beginPath();
    ctx.ellipse(w * 0.25, roadTop + 8, w * 0.4, 24, 0, Math.PI, 0);
    ctx.ellipse(w * 0.75, roadTop + 8, w * 0.35, 20, 0, Math.PI, 0);
    ctx.fill();

    drawTree(ctx, w * 0.12, roadTop, 0, 44);
    drawTree(ctx, w * 0.84, roadTop, 0, 40);

    // Village road stationary
    ctx.fillStyle = '#334155';
    ctx.fillRect(0, roadTop, w, h - roadTop);
    ctx.fillStyle = '#94A3B8';
    ctx.fillRect(0, roadTop, w, 2);

    drawRiderAndBike(ctx, w * 0.5, groundY, { wheelRot: 0.2, bounce: 0, parked: true });
    return;
  }

  // Continuous horizontal scroll of all 4 scenes without sharp hard cuts
  const sceneIdx = Math.min(3, Math.floor(progress * 4));
  const localT = clamp01((progress * 4) - sceneIdx);
  const bgScroll = progress * w * 4;
  const sway = Math.sin(progress * Math.PI * 16) * 2.2;

  // Rolling farmlands & hills backdrop
  ctx.fillStyle = sceneIdx === 1 ? '#1E463A' : '#166534';
  ctx.beginPath();
  for (let gx = -40; gx <= w + 40; gx += 40) {
    const hillY = roadTop - 16 - Math.sin((gx + bgScroll * 0.25) * 0.015) * 10;
    if (gx === -40) ctx.moveTo(gx, hillY);
    else ctx.lineTo(gx, hillY);
  }
  ctx.lineTo(w + 40, roadTop + 10);
  ctx.lineTo(-40, roadTop + 10);
  ctx.closePath();
  ctx.fill();

  // Road strip & dashed center markings
  ctx.fillStyle = '#1E293B';
  ctx.fillRect(0, roadTop, w, h - roadTop);
  ctx.fillStyle = '#475569';
  ctx.fillRect(0, roadTop, w, 2.5);

  const dashOffset = sceneIdx >= 2 && localT > 0.25 && localT < 0.78 ? 0 : (bgScroll * 0.6) % 36;
  ctx.fillStyle = 'rgba(248, 250, 252, 0.7)';
  for (let dx = -36; dx < w + 36; dx += 36) {
    ctx.fillRect(dx - dashOffset, roadTop + (h - roadTop) * 0.45, 18, 2.5);
  }

  // SCENE 1: Village Farmland (0.00 - 0.25)
  if (sceneIdx === 0) {
    const parallax = localT * w * 0.45;
    // Green paddy rows + trees
    ctx.fillStyle = '#22C55E';
    ctx.fillRect(0, roadTop - 6, w, 6);
    drawTree(ctx, (w * 0.22 - parallax * 0.6 + w) % w, roadTop, sway, 46);
    drawTree(ctx, (w * 0.76 - parallax * 0.6 + w) % w, roadTop, -sway, 42);
    // Small village hut silhouette
    const hutX = w * 0.85 - parallax * 0.35;
    ctx.fillStyle = '#FEF3C7';
    ctx.fillRect(hutX, roadTop - 24, 34, 22);
    ctx.fillStyle = '#B45309';
    ctx.beginPath();
    ctx.moveTo(hutX - 5, roadTop - 23);
    ctx.lineTo(hutX + 17, roadTop - 38);
    ctx.lineTo(hutX + 39, roadTop - 23);
    ctx.closePath();
    ctx.fill();

    drawRiderAndBike(ctx, w * (0.28 + localT * 0.42), groundY, {
      wheelRot: localT * 18,
      bounce: Math.sin(localT * 24) * 1.4,
    });
  }
  // SCENE 2: Village Market (0.25 - 0.50)
  else if (sceneIdx === 1) {
    const stallColors = ['#EF4444', '#F59E0B', '#10B981', '#0EA5E9'];
    for (let i = 0; i < 4; i++) {
      const sx = ((w * 0.14 + i * (w * 0.24) - localT * w * 0.35 + w * 1.2) % (w + 90)) - 45;
      ctx.fillStyle = '#F8FAFC';
      ctx.fillRect(sx, roadTop - 34, 48, 34);
      ctx.fillStyle = stallColors[i];
      ctx.fillRect(sx - 3, roadTop - 40, 54, 10);
      // Awning stripes
      ctx.fillStyle = 'rgba(255,255,255,0.45)';
      for (let st = 0; st < 3; st++) ctx.fillRect(sx + st * 18, roadTop - 40, 7, 10);
    }
    drawRiderAndBike(ctx, w * (0.26 + localT * 0.44), groundY, {
      wheelRot: localT * 20,
      bounce: Math.sin(localT * 28) * 1.3,
    });
  }
  // SCENE 3: Order Pickup at Local Shop (0.50 - 0.75)
  else if (sceneIdx === 2) {
    const shopX = w * 0.62;
    ctx.fillStyle = '#FFFBEB';
    drawRoundedRect(ctx, shopX, roadTop - 52, 68, 52, 4);
    ctx.fill();
    ctx.fillStyle = '#0F766E';
    ctx.fillRect(shopX - 3, roadTop - 58, 74, 12);
    // Shopkeeper standing with parcel
    ctx.fillStyle = '#F59E0B';
    drawRoundedRect(ctx, shopX + 8, roadTop - 28, 12, 26, 4);
    ctx.fill();
    ctx.fillStyle = '#FDE68A';
    ctx.beginPath();
    ctx.arc(shopX + 14, roadTop - 34, 5.5, 0, Math.PI * 2);
    ctx.fill();

    // Bike slows, stops near shop, picks up parcel, accelerates out
    const rideX =
      localT < 0.25
        ? w * (0.18 + (localT / 0.25) * 0.26)
        : localT < 0.78
        ? w * 0.44
        : w * (0.44 + ((localT - 0.78) / 0.22) * 0.45);
    const moving = localT < 0.25 || localT >= 0.78;
    const handoverT = localT >= 0.25 && localT < 0.78 ? (localT - 0.25) / 0.53 : 0;

    drawRiderAndBike(ctx, rideX, groundY, {
      wheelRot: moving ? localT * 16 : 2.1,
      bounce: moving ? Math.sin(localT * 20) * 1.2 : 0,
      holdingParcel: handoverT > 0.35,
    });

    if (localT >= 0.25 && localT < 0.78) {
      const boxX = shopX + 4 - handoverT * (shopX + 4 - (rideX - 24));
      const boxY = roadTop - 22 - Math.sin(handoverT * Math.PI) * 10;
      drawParcelBox(ctx, boxX, boxY, 14, 11);
    }
  }
  // SCENE 4: Customer Delivery at Village House (0.75 - 1.00)
  else {
    const houseX = w * 0.68;
    ctx.fillStyle = '#FEF9C3';
    drawRoundedRect(ctx, houseX, roadTop - 48, 66, 48, 4);
    ctx.fill();
    ctx.fillStyle = '#B45309';
    ctx.beginPath();
    ctx.moveTo(houseX - 6, roadTop - 48);
    ctx.lineTo(houseX + 33, roadTop - 68);
    ctx.lineTo(houseX + 72, roadTop - 48);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = '#78350F';
    ctx.fillRect(houseX + 18, roadTop - 26, 14, 26);

    // Waiting Customer
    ctx.fillStyle = '#10B981';
    drawRoundedRect(ctx, houseX - 16, roadTop - 27, 11, 25, 4);
    ctx.fill();
    ctx.fillStyle = '#FDBA74';
    ctx.beginPath();
    ctx.arc(houseX - 10, roadTop - 33, 5.2, 0, Math.PI * 2);
    ctx.fill();

    const rideX = localT < 0.32 ? w * (0.14 + (localT / 0.32) * 0.32) : w * 0.46;
    const handoverT = localT >= 0.32 ? (localT - 0.32) / 0.68 : 0;

    drawRiderAndBike(ctx, rideX, groundY, {
      wheelRot: localT < 0.32 ? localT * 16 : 3.2,
      bounce: localT < 0.32 ? Math.sin(localT * 20) * 1.2 : 0,
    });

    if (localT >= 0.32) {
      const boxX = rideX + 14 + Math.min(1, handoverT * 1.3) * (houseX - 24 - (rideX + 14));
      const boxY = roadTop - 24 - Math.sin(Math.min(1, handoverT * 1.3) * Math.PI) * 9;
      drawParcelBox(ctx, boxX, boxY, 14, 11);
    }
  }
}

export const RunnerDashboardBanner: React.FC<RunnerDashboardBannerProps> = ({
  isOnline,
  isHindi,
  isVisible = true,
  locationLabel,
  hasAuthorizedLocation = false,
  onToggleDuty,
  onTapLocation,
  debugProgress,
}) => {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    const prefersReduced =
      typeof window !== 'undefined' &&
      typeof window.matchMedia === 'function' &&
      window.matchMedia('(prefers-reduced-motion: reduce)').matches;

    let rafId = 0;
    let startTs = performance.now();

    const drawFrame = (now: number) => {
      const rect = canvas.getBoundingClientRect();
      const dpr = Math.min(2, window.devicePixelRatio || 1);
      const targetW = Math.max(300, Math.round(rect.width * dpr));
      const targetH = Math.max(120, Math.round(rect.height * dpr));
      if (canvas.width !== targetW || canvas.height !== targetH) {
        canvas.width = targetW;
        canvas.height = targetH;
      }
      ctx.save();
      ctx.scale(dpr, dpr);

      let progress = 0;
      if (typeof debugProgress === 'number') {
        progress = clamp01(debugProgress);
      } else if (isOnline && isVisible && !document.hidden && !prefersReduced) {
        progress = ((now - startTs) % CYCLE_MS) / CYCLE_MS;
      }

      renderBannerScene(ctx, rect.width || 600, rect.height || 148, progress, isOnline);
      ctx.restore();

      if (
        typeof debugProgress !== 'number' &&
        isOnline &&
        isVisible &&
        !document.hidden &&
        !prefersReduced
      ) {
        rafId = window.requestAnimationFrame(drawFrame);
      }
    };

    rafId = window.requestAnimationFrame(drawFrame);

    const onVisibility = () => {
      if (!document.hidden && isOnline && isVisible && typeof debugProgress !== 'number') {
        startTs = performance.now();
        window.cancelAnimationFrame(rafId);
        rafId = window.requestAnimationFrame(drawFrame);
      }
    };
    document.addEventListener('visibilitychange', onVisibility);
    return () => {
      window.cancelAnimationFrame(rafId);
      document.removeEventListener('visibilitychange', onVisibility);
    };
  }, [isOnline, isVisible, debugProgress]);

  return (
    <section
      aria-label={isHindi ? 'गाँव मित्र ड्यूटी बैनर' : 'Gaon Mitra Duty Banner'}
      className="relative overflow-hidden rounded-2xl shadow-md border border-[#1E3A8A]/40 bg-[#0A1D45]"
    >
      {/* Stationary Functional Control Strip above pointer-transparent artwork */}
      <div className="relative z-10 px-4 py-3 flex flex-wrap items-center justify-between gap-3 bg-gradient-to-r from-[#0A1D45] via-[#132E6B] to-[#1D4ED8]/90 border-b border-white/15">
        <div className="min-w-0 flex-1 space-y-1">
          <div className="flex items-center gap-2">
            <span
              className={`w-2.5 h-2.5 rounded-full shrink-0 ${
                isOnline ? 'bg-emerald-400 animate-pulse' : 'bg-slate-400'
              }`}
            />
            <span className="text-sm sm:text-base font-black text-white tracking-wide">
              {isOnline
                ? isHindi
                  ? 'ड्यूटी चालू'
                  : 'On Duty'
                : isHindi
                ? 'ड्यूटी बंद'
                : 'Off Duty'}
            </span>
          </div>
          <button
            type="button"
            onClick={onTapLocation}
            className="inline-flex items-center gap-1.5 max-w-full text-left text-[11.5px] font-semibold text-blue-100 hover:text-white transition"
          >
            <MapPin className="w-3.5 h-3.5 shrink-0 text-amber-300" />
            <span className="truncate">
              {hasAuthorizedLocation
                ? locationLabel
                : locationLabel || (isHindi ? 'डिलीवरी क्षेत्र चुनें' : 'Select your delivery area')}
            </span>
          </button>
        </div>

        <button
          id="btn-web-duty-toggle"
          type="button"
          onClick={onToggleDuty}
          role="switch"
          aria-checked={isOnline}
          className={`flex items-center gap-2 pl-3 pr-2 py-1.5 rounded-full border transition shrink-0 ${
            isOnline
              ? 'bg-white/15 border-emerald-300/60 text-white'
              : 'bg-white/10 border-white/25 text-blue-100'
          }`}
        >
          <Power className={`w-4 h-4 ${isOnline ? 'text-emerald-300' : 'text-slate-300'}`} />
          <span className="text-xs font-extrabold">
            {isOnline ? (isHindi ? 'चालू' : 'ON') : isHindi ? 'बंद' : 'OFF'}
          </span>
          <span
            className={`w-10 h-5 rounded-full relative transition ${
              isOnline ? 'bg-emerald-500' : 'bg-slate-500'
            }`}
          >
            <span
              className={`absolute top-0.5 w-4 h-4 rounded-full bg-white shadow transition ${
                isOnline ? 'right-0.5' : 'left-0.5'
              }`}
            />
          </span>
        </button>
      </div>

      {/* ONE Horizontal Animated Canvas (pointer-events-none so touches pass cleanly) */}
      <div className="relative h-[132px] sm:h-[154px] w-full pointer-events-none select-none">
        <canvas ref={canvasRef} className="w-full h-full block" />
      </div>
    </section>
  );
};

export default RunnerDashboardBanner;
