import React, { useEffect, useRef, useState } from 'react';

interface VendorDashboardBannerProps {
  isStoreOnline: boolean;
  isHindi: boolean;
  isVisible?: boolean;
  debugProgress?: number;
}

const CYCLE_MS = 24000; // 4 scenes * 6 seconds each

function clamp01(v: number): number {
  return Math.max(0, Math.min(1, v));
}

function lerp(a: number, b: number, t: number): number {
  return a + (b - a) * t;
}

function easeInOutCubic(t: number): number {
  return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2;
}

function easeOutCubic(t: number): number {
  return 1 - Math.pow(1 - t, 3);
}

function easeInQuad(t: number): number {
  return t * t;
}

function drawRoundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number
) {
  const rad = Math.min(r, Math.abs(w) / 2, Math.abs(h) / 2);
  ctx.beginPath();
  ctx.moveTo(x + rad, y);
  ctx.arcTo(x + w, y, x + w, y + h, rad);
  ctx.arcTo(x + w, y + h, x, y + h, rad);
  ctx.arcTo(x, y + h, x, y, rad);
  ctx.arcTo(x, y, x + w, y, rad);
  ctx.closePath();
}

function drawMorningSkyAndSun(ctx: CanvasRenderingContext2D, w: number, h: number, t: number) {
  const sky = ctx.createLinearGradient(0, 0, 0, h);
  sky.addColorStop(0, '#0E402E');
  sky.addColorStop(0.45, '#15573F');
  sky.addColorStop(1, '#F6EFE0');
  ctx.fillStyle = sky;
  ctx.fillRect(0, 0, w, h);

  const sunX = w * 0.16;
  const sunY = h * (0.28 + Math.sin(t * Math.PI * 2) * 0.02);
  ctx.fillStyle = 'rgba(253, 230, 138, 0.25)';
  ctx.beginPath();
  ctx.arc(sunX, sunY, 22, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#FBBF24';
  ctx.beginPath();
  ctx.arc(sunX, sunY, 11, 0, Math.PI * 2);
  ctx.fill();

  const drawCloud = (cx: number, cy: number, s: number) => {
    ctx.fillStyle = 'rgba(255,255,255,0.28)';
    ctx.beginPath();
    ctx.ellipse(cx, cy, 18 * s, 7.5 * s, 0, 0, Math.PI * 2);
    ctx.ellipse(cx - 10 * s, cy + 2 * s, 8 * s, 5.5 * s, 0, 0, Math.PI * 2);
    ctx.ellipse(cx + 11 * s, cy + 2 * s, 9 * s, 6 * s, 0, 0, Math.PI * 2);
    ctx.fill();
  };

  const cShift = (t * 36) % (w + 80);
  drawCloud((w * 0.36 + cShift) % (w + 60) - 30, h * 0.2, 0.9);
  drawCloud((w * 0.78 + cShift * 0.7) % (w + 60) - 30, h * 0.26, 0.7);
}

function drawRollingHills(
  ctx: CanvasRenderingContext2D,
  w: number,
  roadTop: number,
  backColor: string,
  frontColor: string
) {
  ctx.fillStyle = backColor;
  ctx.beginPath();
  ctx.moveTo(0, roadTop);
  ctx.lineTo(0, roadTop - 24);
  ctx.quadraticCurveTo(w * 0.25, roadTop - 42, w * 0.55, roadTop - 20);
  ctx.quadraticCurveTo(w * 0.82, roadTop - 36, w, roadTop - 18);
  ctx.lineTo(w, roadTop);
  ctx.closePath();
  ctx.fill();

  ctx.fillStyle = frontColor;
  ctx.beginPath();
  ctx.moveTo(0, roadTop);
  ctx.lineTo(0, roadTop - 13);
  ctx.quadraticCurveTo(w * 0.32, roadTop - 26, w * 0.65, roadTop - 11);
  ctx.quadraticCurveTo(w * 0.86, roadTop - 22, w, roadTop - 10);
  ctx.lineTo(w, roadTop);
  ctx.closePath();
  ctx.fill();
}

function drawVillageRoad(ctx: CanvasRenderingContext2D, w: number, h: number, roadTop: number) {
  ctx.fillStyle = '#8C7250';
  ctx.fillRect(0, roadTop, w, h - roadTop);
  ctx.fillStyle = 'rgba(212, 154, 26, 0.72)';
  ctx.fillRect(0, roadTop, w, 2.5);
  ctx.fillStyle = 'rgba(214, 196, 163, 0.45)';
  for (let x = 16; x < w; x += 32) {
    drawRoundedRect(ctx, x, roadTop + (h - roadTop) * 0.44, 13, 3, 1.5);
    ctx.fill();
  }
}

function drawWheatStalks(
  ctx: CanvasRenderingContext2D,
  baseX: number,
  groundY: number,
  t: number,
  count = 4
) {
  for (let i = 0; i < count; i++) {
    const x = baseX + i * 8.5;
    const sway = Math.sin(t * Math.PI * 4 + i * 0.7) * 2.5;
    ctx.strokeStyle = 'rgba(212, 154, 26, 0.85)';
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.moveTo(x, groundY);
    ctx.lineTo(x + sway, groundY - 19);
    ctx.stroke();

    ctx.fillStyle = '#D49A1A';
    ctx.beginPath();
    ctx.ellipse(x + sway, groundY - 21, 2.4, 4, 0, 0, Math.PI * 2);
    ctx.fill();
  }
}

function drawTree(ctx: CanvasRenderingContext2D, x: number, groundY: number, sway: number, h: number) {
  ctx.fillStyle = '#5D4037';
  ctx.fillRect(x - 3, groundY - h * 0.48, 6, h * 0.48);
  ctx.fillStyle = '#15803D';
  ctx.beginPath();
  ctx.arc(x + sway, groundY - h * 0.62, h * 0.34, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#22C55E';
  ctx.beginPath();
  ctx.arc(x - h * 0.16 + sway, groundY - h * 0.54, h * 0.24, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#16A34A';
  ctx.beginPath();
  ctx.arc(x + h * 0.16 + sway, groundY - h * 0.54, h * 0.24, 0, Math.PI * 2);
  ctx.fill();
}

function drawStorefrontStructure(
  ctx: CanvasRenderingContext2D,
  cx: number,
  groundY: number,
  opts: { scale: number; shutterClosed: boolean; swayPhase: number; lanternGlow: number }
) {
  ctx.save();
  ctx.translate(cx, groundY);
  ctx.scale(opts.scale, opts.scale);

  const wallW = 110;
  const wallH = 56;
  ctx.fillStyle = '#FFF8E8';
  drawRoundedRect(ctx, -wallW / 2, -wallH, wallW, wallH, 3);
  ctx.fill();
  ctx.fillStyle = '#134B37';
  ctx.fillRect(-wallW / 2, -5, wallW, 5);

  ctx.fillStyle = opts.shutterClosed ? '#334155' : '#1E3A2F';
  drawRoundedRect(ctx, -40, -38, 80, 33, 2);
  ctx.fill();

  if (opts.shutterClosed) {
    ctx.strokeStyle = '#64748B';
    ctx.lineWidth = 1.3;
    for (let y = -34; y < -6; y += 5) {
      ctx.beginPath();
      ctx.moveTo(-38, y);
      ctx.lineTo(38, y);
      ctx.stroke();
    }
  } else {
    const jarColors = ['#F59E0B', '#EF4444', '#22C55E', '#38BDF8', '#F97316'];
    for (let i = 0; i < jarColors.length; i++) {
      ctx.fillStyle = jarColors[i];
      drawRoundedRect(ctx, -34 + i * 14.5, -33, 9.5, 10.5, 2);
      ctx.fill();
    }
    ctx.fillStyle = '#8B5A2B';
    drawRoundedRect(ctx, -44, -14, 88, 8.5, 2);
    ctx.fill();
    ctx.fillStyle = '#B45309';
    ctx.beginPath();
    ctx.ellipse(-28, -3, 8, 4, 0, 0, Math.PI * 2);
    ctx.fill();
    ctx.fillStyle = '#EF4444';
    ctx.beginPath();
    ctx.arc(-30, -5, 3, 0, Math.PI * 2);
    ctx.fill();
    ctx.fillStyle = '#22C55E';
    ctx.beginPath();
    ctx.arc(-25, -5, 3, 0, Math.PI * 2);
    ctx.fill();
  }

  // Roof + canopy awning
  ctx.fillStyle = '#134B37';
  ctx.beginPath();
  ctx.moveTo(-61, -wallH + 4);
  ctx.lineTo(-50, -wallH - 13);
  ctx.lineTo(50, -wallH - 13);
  ctx.lineTo(61, -wallH + 4);
  ctx.closePath();
  ctx.fill();

  const ripple = Math.sin(opts.swayPhase) * 1.0;
  for (let i = 0; i < 6; i++) {
    const sx = -57 + i * 19;
    ctx.fillStyle = i % 2 === 0 ? '#D49A1A' : '#FFFCF5';
    const sh = 9.5 + (i % 2 === 1 ? ripple : -ripple);
    ctx.beginPath();
    ctx.moveTo(sx, -wallH + 3);
    ctx.lineTo(sx + 19, -wallH + 3);
    ctx.lineTo(sx + 19, -wallH + 3 + sh - 4);
    ctx.quadraticCurveTo(sx + 9.5, -wallH + 3 + sh + 2, sx, -wallH + 3 + sh - 4);
    ctx.closePath();
    ctx.fill();
  }

  // Crest board
  ctx.fillStyle = '#0D3829';
  drawRoundedRect(ctx, -26, -wallH - 18, 52, 9.5, 3);
  ctx.fill();
  ctx.fillStyle = '#D49A1A';
  drawRoundedRect(ctx, -24, -wallH - 16.5, 48, 6.5, 2);
  ctx.fill();

  // Warm lantern glow
  ctx.fillStyle = `rgba(251, 191, 36, ${0.26 * opts.lanternGlow})`;
  ctx.beginPath();
  ctx.arc(-49, -wallH + 17, 7.5, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#FDE68A';
  ctx.beginPath();
  ctx.arc(-49, -wallH + 17, 3.2, 0, Math.PI * 2);
  ctx.fill();

  ctx.restore();
}

function drawShopkeeper(
  ctx: CanvasRenderingContext2D,
  x: number,
  baseY: number,
  opts: { scale: number; headTilt: number; rightArmAngle: number; leftArmAngle: number }
) {
  ctx.save();
  ctx.translate(x, baseY);
  ctx.scale(opts.scale, opts.scale);

  ctx.fillStyle = '#FFF8E8';
  drawRoundedRect(ctx, -9.5, -25, 19, 23, 5);
  ctx.fill();
  ctx.fillStyle = '#134B37';
  drawRoundedRect(ctx, -7.5, -22, 15, 20, 3);
  ctx.fill();
  ctx.fillStyle = '#D49A1A';
  ctx.fillRect(-4.5, -12, 9, 4);

  ctx.strokeStyle = '#D99B66';
  ctx.lineWidth = 3.8;
  ctx.lineCap = 'round';

  ctx.save();
  ctx.translate(-8.5, -21);
  ctx.rotate(opts.leftArmAngle);
  ctx.beginPath();
  ctx.moveTo(0, 0);
  ctx.lineTo(-6, 11);
  ctx.stroke();
  ctx.restore();

  ctx.save();
  ctx.translate(8.5, -21);
  ctx.rotate(opts.rightArmAngle);
  ctx.beginPath();
  ctx.moveTo(0, 0);
  ctx.lineTo(8, 11);
  ctx.stroke();
  ctx.restore();

  ctx.save();
  ctx.translate(0, -29);
  ctx.rotate(opts.headTilt);
  ctx.fillStyle = '#D99B66';
  ctx.beginPath();
  ctx.arc(0, 0, 7.5, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#1E293B';
  ctx.beginPath();
  ctx.arc(0, -1, 7.5, Math.PI, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#0F172A';
  ctx.beginPath();
  ctx.arc(-2.4, -0.5, 0.95, 0, Math.PI * 2);
  ctx.arc(2.4, -0.5, 0.95, 0, Math.PI * 2);
  ctx.fill();
  ctx.strokeStyle = '#7C2D12';
  ctx.lineWidth = 1.2;
  ctx.beginPath();
  ctx.arc(0, 1.4, 2.5, 0.15, Math.PI - 0.15);
  ctx.stroke();
  ctx.restore();

  ctx.restore();
}

function drawInteriorShelves(ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number) {
  ctx.fillStyle = 'rgba(166, 139, 96, 0.45)';
  ctx.fillRect(x, y + h * 0.45, w, 3);
  ctx.fillRect(x, y + h * 0.92, w, 3);

  const colors = ['#1D654B', '#D49A1A', '#EA580C', '#0E5A52'];
  for (let row = 0; row < 2; row++) {
    const base = y + (row === 0 ? h * 0.45 : h * 0.92);
    for (let c = 0; c < 4; c++) {
      const ix = x + 8 + c * (w * 0.23);
      ctx.fillStyle = colors[(row + c) % colors.length];
      ctx.globalAlpha = 0.78;
      drawRoundedRect(ctx, ix, base - 13, 9, 13, 2);
      ctx.fill();
      ctx.globalAlpha = 1;
    }
  }
}

function drawWoodenCounter(ctx: CanvasRenderingContext2D, w: number, h: number, counterY: number) {
  ctx.fillStyle = '#8B5A2B';
  ctx.fillRect(0, counterY, w, 6.5);
  ctx.fillStyle = '#134B37';
  ctx.fillRect(0, counterY + 6.5, w, h - counterY - 6.5);
  ctx.fillStyle = 'rgba(212, 154, 26, 0.65)';
  ctx.fillRect(0, counterY + 10, w, 2);
}

function drawSealedMiniParcel(ctx: CanvasRenderingContext2D, x: number, y: number, sc: number) {
  ctx.save();
  ctx.translate(x, y);
  ctx.scale(sc, sc);
  ctx.fillStyle = '#D9A86C';
  drawRoundedRect(ctx, -7, -6, 14, 12, 2);
  ctx.fill();
  ctx.fillStyle = '#D49A1A';
  ctx.fillRect(-7, -1, 14, 2.2);
  ctx.fillStyle = '#134B37';
  ctx.fillRect(-1.5, -6, 3, 12);
  ctx.restore();
}

function drawGaonMitraRider(
  ctx: CanvasRenderingContext2D,
  x: number,
  groundY: number,
  opts: {
    scale: number;
    wheelRot: number;
    bounce: number;
    leanAngle: number;
    parcelInCarrier: boolean;
    headlightActive: boolean;
    armReach: boolean;
    holdingParcel: boolean;
  }
) {
  ctx.save();
  ctx.translate(x, groundY + opts.bounce);
  ctx.scale(opts.scale, opts.scale);
  ctx.rotate(opts.leanAngle);

  ctx.fillStyle = 'rgba(0,0,0,0.25)';
  ctx.beginPath();
  ctx.ellipse(0, -opts.bounce, 28, 4, 0, 0, Math.PI * 2);
  ctx.fill();

  const drawWheel = (wx: number, wy: number) => {
    ctx.fillStyle = '#0F172A';
    ctx.beginPath();
    ctx.arc(wx, wy, 9.5, 0, Math.PI * 2);
    ctx.fill();
    ctx.strokeStyle = '#CBD5E1';
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.arc(wx, wy, 5.8, 0, Math.PI * 2);
    ctx.stroke();
    ctx.strokeStyle = '#94A3B8';
    ctx.lineWidth = 1.1;
    for (let s = 0; s < 4; s++) {
      const a = opts.wheelRot + (s * Math.PI) / 2;
      ctx.beginPath();
      ctx.moveTo(wx, wy);
      ctx.lineTo(wx + Math.cos(a) * 5.2, wy + Math.sin(a) * 5.2);
      ctx.stroke();
    }
    ctx.fillStyle = '#1D4ED8';
    ctx.beginPath();
    ctx.arc(wx, wy, 2.0, 0, Math.PI * 2);
    ctx.fill();
  };

  drawWheel(-17, -9.5);
  drawWheel(18, -9.5);

  ctx.strokeStyle = '#1D4ED8';
  ctx.lineWidth = 3.2;
  ctx.lineCap = 'round';
  ctx.beginPath();
  ctx.moveTo(-17, -9.5);
  ctx.lineTo(-3, -22);
  ctx.lineTo(11, -24);
  ctx.lineTo(18, -9.5);
  ctx.stroke();

  ctx.fillStyle = '#1E3A8A';
  drawRoundedRect(ctx, -27, -36, 16, 13, 3);
  ctx.fill();
  ctx.fillStyle = '#F59E0B';
  ctx.fillRect(-25, -31, 12, 3);
  if (opts.parcelInCarrier) {
    ctx.fillStyle = '#D9A86C';
    drawRoundedRect(ctx, -23, -41, 9, 6, 1.5);
    ctx.fill();
    ctx.fillStyle = '#D49A1A';
    ctx.fillRect(-23, -39, 9, 1.8);
  }

  if (opts.headlightActive) {
    ctx.fillStyle = 'rgba(254, 240, 138, 0.35)';
    ctx.beginPath();
    ctx.ellipse(29, -25, 11, 5, 0, 0, Math.PI * 2);
    ctx.fill();
  }
  ctx.fillStyle = '#FEF08A';
  ctx.beginPath();
  ctx.arc(18, -26, 2.8, 0, Math.PI * 2);
  ctx.fill();

  ctx.fillStyle = '#1E40AF';
  drawRoundedRect(ctx, -6, -39, 12, 16, 4);
  ctx.fill();

  ctx.strokeStyle = '#3B82F6';
  ctx.lineWidth = 3.2;
  ctx.beginPath();
  ctx.moveTo(4, -34);
  ctx.lineTo(opts.armReach ? -10 : 13, opts.armReach ? -30 : -29);
  ctx.stroke();

  if (opts.holdingParcel) {
    drawSealedMiniParcel(ctx, -11, -30, 0.72);
  }

  ctx.fillStyle = '#1D4ED8';
  ctx.beginPath();
  ctx.arc(2, -45, 6.2, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#0F172A';
  drawRoundedRect(ctx, 2.5, -47.5, 5.2, 3.6, 1.5);
  ctx.fill();

  ctx.restore();
}

function paintClosedShopDusk(ctx: CanvasRenderingContext2D, w: number, h: number) {
  const sky = ctx.createLinearGradient(0, 0, 0, h);
  sky.addColorStop(0, '#0D3829');
  sky.addColorStop(0.55, '#15382B');
  sky.addColorStop(1, '#214E3D');
  ctx.fillStyle = sky;
  ctx.fillRect(0, 0, w, h);

  ctx.fillStyle = 'rgba(254, 243, 199, 0.72)';
  for (let i = 0; i < 12; i++) {
    ctx.beginPath();
    ctx.arc(w * (0.07 + i * 0.085), h * (0.14 + (i % 3) * 0.11), 1.4, 0, Math.PI * 2);
    ctx.fill();
  }
  ctx.fillStyle = '#FDE68A';
  ctx.beginPath();
  ctx.arc(w * 0.85, h * 0.24, 11, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#15382B';
  ctx.beginPath();
  ctx.arc(w * 0.875, h * 0.21, 9.5, 0, Math.PI * 2);
  ctx.fill();

  const roadTop = h * 0.78;
  drawRollingHills(ctx, w, roadTop, '#0E291F', '#14382B');
  ctx.fillStyle = '#1F2D27';
  ctx.fillRect(0, roadTop, w, h - roadTop);

  drawStorefrontStructure(ctx, w * 0.5, roadTop, {
    scale: Math.max(0.75, Math.min(1.3, h / 104)),
    shutterClosed: true,
    swayPhase: 0,
    lanternGlow: 1.0,
  });
}

function paintScene(ctx: CanvasRenderingContext2D, w: number, h: number, sceneIdx: number, t: number) {
  const sc = Math.max(0.82, Math.min(1.35, h / 104));
  const roadTop = h * 0.79;

  if (sceneIdx === 0) {
    // Scene 1: Rural Village Shop
    drawMorningSkyAndSun(ctx, w, h, t);
    drawRollingHills(ctx, w, roadTop, '#1F5D42', '#2D7A56');
    drawWheatStalks(ctx, w * 0.06, roadTop, t, 4);
    drawWheatStalks(ctx, w * 0.88, roadTop, t + 0.4, 4);
    const sway = Math.sin(t * Math.PI * 4) * 2.4;
    drawTree(ctx, w * 0.17, roadTop, sway, 40 * sc);
    drawTree(ctx, w * 0.83, roadTop, -sway * 0.8, 44 * sc);
    drawVillageRoad(ctx, w, h, roadTop);
    drawStorefrontStructure(ctx, w * 0.5, roadTop, {
      scale: sc,
      shutterClosed: false,
      swayPhase: t * Math.PI * 4,
      lanternGlow: 0.65 + 0.35 * Math.sin(t * Math.PI * 6),
    });
    drawShopkeeper(ctx, w * 0.5 + 2 * sc, roadTop - 6 * sc, {
      scale: sc * 0.84,
      headTilt: mathSin(t * Math.PI * 2) * 0.06,
      rightArmAngle: -1.15 + Math.sin(t * Math.PI * 6) * 0.35,
      leftArmAngle: 0.25,
    });
    return;
  }

  if (sceneIdx === 1) {
    // Scene 2: Shopkeeper Receiving Online Order
    const wall = ctx.createLinearGradient(0, 0, 0, h);
    wall.addColorStop(0, '#FAF1DC');
    wall.addColorStop(1, '#F3E6CA');
    ctx.fillStyle = wall;
    ctx.fillRect(0, 0, w, h);
    ctx.fillStyle = '#E7F2EB';
    ctx.fillRect(0, h * 0.64, w, h * 0.36);

    drawInteriorShelves(ctx, w * 0.12, h * 0.14, w * 0.32, h * 0.44);
    drawInteriorShelves(ctx, w * 0.62, h * 0.14, w * 0.28, h * 0.44);
    const counterY = h * 0.68;
    drawWoodenCounter(ctx, w, h, counterY);

    drawShopkeeper(ctx, w * 0.40, counterY + 2 * sc, {
      scale: sc * 1.05,
      headTilt: Math.sin(Math.min(1, t * 2) * Math.PI * 0.5) * 0.06,
      rightArmAngle: -0.45 + Math.sin(t * Math.PI * 4) * 0.18,
      leftArmAngle: 0.35,
    });

    // Order alert smartphone
    ctx.save();
    ctx.translate(w * 0.63, counterY - 2 * sc);
    ctx.scale(sc, sc);
    ctx.rotate(Math.sin(t * Math.PI * 10) * 0.04);
    for (let r = 0; r < 2; r++) {
      const rp = (t * 2.2 + r * 0.5) % 1;
      ctx.strokeStyle = `rgba(22, 163, 74, ${(1 - rp) * 0.45})`;
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.arc(0, -24, 10 + rp * 22, 0, Math.PI * 2);
      ctx.stroke();
    }
    ctx.fillStyle = '#0F172A';
    drawRoundedRect(ctx, -12, -36, 24, 36, 4);
    ctx.fill();
    ctx.fillStyle = '#DCFCE7';
    drawRoundedRect(ctx, -10, -33, 20, 30, 2.5);
    ctx.fill();
    ctx.fillStyle = '#134B37';
    ctx.fillRect(-8.5, -31, 17, 5);
    const itemsVis = Math.ceil(Math.min(3, Math.max(0.2, t * 4)));
    for (let idx = 0; idx < itemsVis; idx++) {
      const ly = -23 + idx * 5.2;
      ctx.fillStyle = '#16A34A';
      ctx.beginPath();
      ctx.arc(-6, ly + 1.5, 1.4, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillStyle = 'rgba(19, 75, 55, 0.72)';
      drawRoundedRect(ctx, -3, ly, 10, 2.8, 1);
      ctx.fill();
    }
    const bellScale = 0.88 + 0.16 * Math.abs(Math.sin(t * Math.PI * 8));
    ctx.save();
    ctx.translate(10, -35);
    ctx.scale(bellScale, bellScale);
    ctx.fillStyle = '#D49A1A';
    ctx.beginPath();
    ctx.arc(0, 0, 6.2, 0, Math.PI * 2);
    ctx.fill();
    ctx.fillStyle = '#FFFFFF';
    drawRoundedRect(ctx, -2.5, -2.5, 5, 4, 2);
    ctx.fill();
    ctx.restore();
    ctx.restore();
    return;
  }

  if (sceneIdx === 2) {
    // Scene 3: Shopkeeper Packing Ordered Products
    const wall = ctx.createLinearGradient(0, 0, 0, h);
    wall.addColorStop(0, '#F6EFE0');
    wall.addColorStop(1, '#E8F3EC');
    ctx.fillStyle = wall;
    ctx.fillRect(0, 0, w, h);
    drawInteriorShelves(ctx, w * 0.08, h * 0.1, w * 0.28, h * 0.44);
    drawInteriorShelves(ctx, w * 0.66, h * 0.1, w * 0.26, h * 0.44);

    const counterY = h * 0.72;
    drawWoodenCounter(ctx, w, h, counterY);

    const item1T = clamp01(t / 0.3);
    const item2T = clamp01((t - 0.28) / 0.28);
    const flapClose = clamp01((t - 0.55) / 0.2);
    const sealT = clamp01((t - 0.74) / 0.2);
    const activeMotion = Math.sin(t * Math.PI * 6);

    drawShopkeeper(ctx, w * 0.36, counterY + 2 * sc, {
      scale: sc * 1.02,
      headTilt: 0.06,
      rightArmAngle: flapClose < 0.1 ? -0.25 + activeMotion * 0.25 : -0.65,
      leftArmAngle: flapClose < 0.1 ? 0.45 - activeMotion * 0.22 : 0.65,
    });

    const boxX = w * 0.56;
    const boxY = counterY - 2 * sc;
    const boxW = 36 * sc;
    const boxH = 26 * sc;

    if (item1T < 0.96) {
      const e1 = easeInOutCubic(item1T);
      const ix = lerp(w * 0.44, boxX - 4 * sc, e1);
      const iy = lerp(boxY - 4 * sc, boxY - 12 * sc, e1) - Math.sin(e1 * Math.PI) * 18 * sc;
      ctx.save();
      ctx.translate(ix, iy);
      ctx.scale(sc, sc);
      ctx.fillStyle = '#FACC15';
      drawRoundedRect(ctx, -4.5, -8, 9, 10, 2);
      ctx.fill();
      ctx.fillStyle = '#16A34A';
      ctx.fillRect(-4, -10.5, 8, 2.5);
      ctx.restore();
    }
    if (item2T < 0.96) {
      const e2 = easeInOutCubic(item2T);
      const ix = lerp(w * 0.71, boxX + 5 * sc, e2);
      const iy = lerp(boxY - 4 * sc, boxY - 12 * sc, e2) - Math.sin(e2 * Math.PI) * 20 * sc;
      ctx.save();
      ctx.translate(ix, iy);
      ctx.scale(sc, sc);
      ctx.fillStyle = '#EA580C';
      drawRoundedRect(ctx, -5, -10, 10, 12, 2);
      ctx.fill();
      ctx.fillStyle = 'rgba(255,255,255,0.8)';
      ctx.fillRect(-3.5, -6, 7, 3);
      ctx.restore();
    }

    ctx.save();
    ctx.translate(boxX, boxY);
    ctx.fillStyle = '#B4844A';
    ctx.fillRect(-boxW / 2, -boxH, boxW, boxH * 0.4);
    ctx.fillStyle = '#D9A86C';
    drawRoundedRect(ctx, -boxW / 2, -boxH * 0.75, boxW, boxH * 0.75, 3);
    ctx.fill();

    const lf = lerp(-1.95, 0, easeInOutCubic(flapClose));
    const rf = lerp(1.95, 0, easeInOutCubic(flapClose));
    ctx.fillStyle = '#E7BC84';
    ctx.save();
    ctx.translate(-boxW / 2, -boxH * 0.75);
    ctx.rotate(lf);
    ctx.fillRect(0, -3.5 * sc, boxW * 0.5, 3.5 * sc);
    ctx.restore();

    ctx.save();
    ctx.translate(boxW / 2, -boxH * 0.75);
    ctx.rotate(rf);
    ctx.fillRect(-boxW * 0.5, -3.5 * sc, boxW * 0.5, 3.5 * sc);
    ctx.restore();

    if (sealT > 0.02) {
      const tw = boxW * 0.85 * easeOutCubic(Math.min(1, sealT * 1.4));
      ctx.fillStyle = '#D49A1A';
      ctx.fillRect(-tw / 2, -boxH * 0.75 - 2.5 * sc, tw, 3.2 * sc);
      ctx.fillRect(-3 * sc, -boxH * 0.75, 6 * sc, 7 * sc * Math.min(1, sealT * 1.4));
    }
    if (sealT > 0.45) {
      const pop = easeOutCubic(clamp01((sealT - 0.45) / 0.55));
      ctx.save();
      ctx.translate(0, -boxH * 0.36);
      ctx.scale(pop, pop);
      ctx.fillStyle = '#134B37';
      ctx.beginPath();
      ctx.arc(0, 0, 6.4 * sc, 0, Math.PI * 2);
      ctx.fill();
      ctx.strokeStyle = '#86EFAC';
      ctx.lineWidth = 1.8 * sc;
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(-2.5 * sc, 0);
      ctx.lineTo(-0.5 * sc, 2.2 * sc);
      ctx.lineTo(3 * sc, -2 * sc);
      ctx.stroke();
      ctx.restore();
    }
    ctx.restore();
    return;
  }

  // Scene 4: Gaon Mitra Partner Collecting Parcel
  drawMorningSkyAndSun(ctx, w, h, t);
  drawRollingHills(ctx, w, roadTop, '#1B5A40', '#287553');
  const sway = Math.sin(t * Math.PI * 4) * 2;
  drawTree(ctx, w * 0.68, roadTop, sway, 38 * sc);
  drawTree(ctx, w * 0.9, roadTop, -sway * 0.8, 35 * sc);
  drawVillageRoad(ctx, w, h, roadTop);

  const shopX = w * 0.25;
  drawStorefrontStructure(ctx, shopX, roadTop, {
    scale: sc * 0.92,
    shutterClosed: false,
    swayPhase: t * Math.PI * 4,
    lanternGlow: 0.7,
  });

  let riderX = w * 0.56;
  let wheelRot = 0;
  let bounce = 0;
  let leanAngle = 0;
  let holdingParcel = false;
  let parcelInCarrier = false;

  if (t < 0.34) {
    const p = easeOutCubic(t / 0.34);
    riderX = lerp(w * 1.1, w * 0.56, p);
    wheelRot = t * Math.PI * 12;
    bounce = Math.sin(t * Math.PI * 12) * 0.8 * (1 - p);
    leanAngle = -0.04 * (1 - p);
  } else if (t < 0.66) {
    const hp = (t - 0.34) / 0.32;
    holdingParcel = hp >= 0.45 && hp < 0.88;
    parcelInCarrier = hp >= 0.88;
  } else {
    const p = easeInQuad((t - 0.66) / 0.34);
    riderX = lerp(w * 0.56, w * 1.15, p);
    wheelRot = (t - 0.66) * Math.PI * 18;
    bounce = Math.sin((t - 0.66) * Math.PI * 16) * 1;
    leanAngle = 0.045;
    parcelInCarrier = true;
  }

  const shopkeeperRightArm = t < 0.34 ? -0.45 : t < 0.66 ? -0.95 : -1.25 + Math.sin(t * Math.PI * 10) * 0.35;
  drawShopkeeper(ctx, shopX + 28 * sc, roadTop - 3 * sc, {
    scale: sc * 0.8,
    headTilt: 0.04,
    rightArmAngle: shopkeeperRightArm,
    leftArmAngle: 0.25,
  });

  if (t >= 0.2 && t < 0.6) {
    const handT = clamp01((t - 0.34) / 0.22);
    const px = lerp(shopX + 36 * sc, w * 0.56 - 4 * sc, easeInOutCubic(handT));
    const py = lerp(roadTop - 22 * sc, roadTop - 28 * sc, handT) - Math.sin(handT * Math.PI) * 8 * sc;
    drawSealedMiniParcel(ctx, px, py, sc * 0.9);
  }

  drawGaonMitraRider(ctx, riderX, roadTop + 1, {
    scale: sc * 0.85,
    wheelRot,
    bounce,
    leanAngle,
    parcelInCarrier,
    headlightActive: t >= 0.66,
    armReach: t >= 0.36 && t < 0.64,
    holdingParcel,
  });
}

function mathSin(v: number): number {
  return Math.sin(v);
}

export const VendorDashboardBanner: React.FC<VendorDashboardBannerProps> = ({
  isStoreOnline,
  isHindi,
  isVisible = true,
  debugProgress,
}) => {
  const sectionRef = useRef<HTMLElement | null>(null);
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const [inViewport, setInViewport] = useState(true);

  useEffect(() => {
    const node = sectionRef.current;
    if (!node || typeof IntersectionObserver === 'undefined') return;
    const obs = new IntersectionObserver(
      (entries) => {
        if (entries[0]) setInViewport(entries[0].isIntersecting);
      },
      { threshold: 0.05 }
    );
    obs.observe(node);
    return () => obs.disconnect();
  }, []);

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
    let startTs: number | null = null;

    const renderProgress = (progress: number) => {
      const rect = canvas.getBoundingClientRect();
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const w = Math.max(300, Math.round(rect.width || 600));
      const h = Math.max(100, Math.round(rect.height || 124));
      if (canvas.width !== w * dpr || canvas.height !== h * dpr) {
        canvas.width = w * dpr;
        canvas.height = h * dpr;
      }
      ctx.save();
      ctx.scale(dpr, dpr);
      ctx.clearRect(0, 0, w, h);

      if (!isStoreOnline) {
        paintClosedShopDusk(ctx, w, h);
        ctx.restore();
        return;
      }

      const sceneFloat = (progress * 4) % 4;
      const sceneIdx = Math.floor(sceneFloat);
      const localT = sceneFloat - sceneIdx;

      if (localT >= 0.86) {
        const ease = easeInOutCubic(clamp01((localT - 0.86) / 0.14));
        const nextIdx = (sceneIdx + 1) % 4;

        ctx.save();
        ctx.translate(-w * ease, 0);
        paintScene(ctx, w, h, sceneIdx, localT);
        ctx.restore();

        ctx.save();
        ctx.translate(w * (1 - ease), 0);
        paintScene(ctx, w, h, nextIdx, 0);
        ctx.restore();
      } else {
        paintScene(ctx, w, h, sceneIdx, localT);
      }
      ctx.restore();
    };

    const drawFrame = (ts: number) => {
      if (typeof debugProgress === 'number') {
        renderProgress(clamp01(debugProgress));
        return;
      }
      if (startTs === null) startTs = ts;
      const progress = ((ts - startTs) % CYCLE_MS) / CYCLE_MS;
      renderProgress(progress);

      if (isStoreOnline && isVisible && inViewport && !document.hidden && !prefersReduced) {
        rafId = window.requestAnimationFrame(drawFrame);
      }
    };

    rafId = window.requestAnimationFrame(drawFrame);

    const onVisibility = () => {
      if (!document.hidden && isStoreOnline && isVisible && inViewport && typeof debugProgress !== 'number') {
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
  }, [isStoreOnline, isVisible, inViewport, debugProgress]);

  return (
    <section
      ref={sectionRef}
      aria-label={isHindi ? 'गाँव दुकान एनिमेटेड बैनर' : 'Gaon Dukaan animated village shop banner'}
      className="mx-3 mt-2.5 md:mx-0 md:mt-0 relative overflow-hidden rounded-2xl border border-[#1D654B]/40 dark:border-[#284B3C] shadow-xs bg-[#0D3829]"
    >
      <div className="relative h-[108px] sm:h-[126px] lg:h-[144px] w-full pointer-events-none select-none">
        <canvas ref={canvasRef} className="w-full h-full block" />
      </div>
    </section>
  );
};

export default VendorDashboardBanner;
