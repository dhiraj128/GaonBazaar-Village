import React, { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import { getGeoapifyTileConfig } from './mapConfig';

export interface MapMarkerPoint {
  lat: number;
  lng: number;
  label: string;
  kind: 'store' | 'customer' | 'runner' | 'pin';
}

interface LeafletMapProps {
  center: [number, number];
  zoom?: number;
  interactive?: boolean;
  onSelectPosition?: (lat: number, lng: number) => void;
  radiusKm?: number;
  points?: MapMarkerPoint[];
  routePoints?: [number, number][];
  connectRoute?: boolean;
  className?: string;
}

const RUNNER_BIKE_SVG = `<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="white" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><circle cx="15" cy="4.5" r="2" fill="white" stroke="none"/><path d="M9.5 11.5L13 8l3 2.5h2.5"/><path d="M5 7h4.2v4H5z" fill="white" stroke="none"/><path d="M7.5 13h9l2 4.5H5.5z"/><circle cx="6.2" cy="18" r="2.6"/><circle cx="18.2" cy="18" r="2.6"/></svg>`;

const KIND_STYLES: Record<MapMarkerPoint['kind'], { bg: string; ring: string; glyph: string }> = {
  store: { bg: '#EA580C', ring: '#FED7AA', glyph: 'S' },
  customer: { bg: '#0C8346', ring: '#BBF7D0', glyph: 'H' },
  runner: { bg: '#2563EB', ring: '#BFDBFE', glyph: RUNNER_BIKE_SVG },
  pin: { bg: '#DC2626', ring: '#FECACA', glyph: '•' },
};

function makeDivIcon(kind: MapMarkerPoint['kind'], label: string): L.DivIcon {
  const s = KIND_STYLES[kind];
  const safeLabel = label.replace(/[<>&"']/g, '');
  return L.divIcon({
    className: 'gb-leaflet-marker',
    html: `
      <div style="display:flex;flex-direction:column;align-items:center;transform:translate(-50%,-90%);">
        <div style="width:28px;height:28px;border-radius:9999px;background:${s.bg};border:3px solid #fff;box-shadow:0 3px 10px rgba(0,0,0,.35);display:flex;align-items:center;justify-content:center;color:#fff;font-weight:800;font-size:12px;">${s.glyph}</div>
        ${safeLabel ? `<div style="margin-top:2px;background:rgba(15,23,42,.85);color:#fff;font-size:10px;font-weight:700;padding:1px 6px;border-radius:9999px;white-space:nowrap;max-width:140px;overflow:hidden;text-overflow:ellipsis;">${safeLabel}</div>` : ''}
      </div>
    `,
    iconSize: [28, 28],
    iconAnchor: [0, 0],
  });
}

export const LeafletMap: React.FC<LeafletMapProps> = ({
  center,
  zoom = 14,
  interactive = false,
  onSelectPosition,
  radiusKm,
  points,
  routePoints,
  connectRoute = false,
  className = 'h-64 w-full rounded-2xl overflow-hidden border border-slate-200',
}) => {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const mapRef = useRef<L.Map | null>(null);
  const layerGroupRef = useRef<L.LayerGroup | null>(null);
  const tileLayerRef = useRef<L.TileLayer | null>(null);
  const fallbackSwitchedRef = useRef(false);
  const errorCountRef = useRef(0);
  const onSelectRef = useRef(onSelectPosition);
  const [tileError, setTileError] = useState(false);

  onSelectRef.current = onSelectPosition;

  useEffect(() => {
    const el = containerRef.current;
    if (!el || mapRef.current) return;

    const tileCfg = getGeoapifyTileConfig();
    const map = L.map(el, {
      center,
      zoom,
      zoomControl: true,
      attributionControl: true,
    });

    const tile = L.tileLayer(tileCfg.url, {
      maxZoom: tileCfg.maxZoom,
      attribution: tileCfg.attribution,
      crossOrigin: true,
      keepBuffer: 2,
      updateWhenZooming: false,
      updateWhenIdle: true,
    });
    tile.on('tileerror', () => {
      errorCountRef.current += 1;
      if (tileCfg.provider === 'geoapify' && !fallbackSwitchedRef.current && errorCountRef.current >= 3) {
        // Gracefully fall back without blocking address selection or order completion
        fallbackSwitchedRef.current = true;
        tile.setUrl(tileCfg.fallbackUrl);
        map.attributionControl?.removeAttribution(tileCfg.attribution);
        map.attributionControl?.addAttribution(tileCfg.fallbackAttribution);
      } else if (errorCountRef.current >= 6) {
        setTileError(true);
      }
    });
    tile.addTo(map);
    tileLayerRef.current = tile;

    const group = L.layerGroup().addTo(map);
    mapRef.current = map;
    layerGroupRef.current = group;

    if (interactive) {
      map.on('click', (e: L.LeafletMouseEvent) => {
        onSelectRef.current?.(Number(e.latlng.lat.toFixed(6)), Number(e.latlng.lng.toFixed(6)));
      });
    }

    const resizeTimer = window.setTimeout(() => {
      map.invalidateSize();
    }, 150);

    return () => {
      window.clearTimeout(resizeTimer);
      map.remove();
      mapRef.current = null;
      layerGroupRef.current = null;
    };
    // Initialize map once; subsequent center/points updates happen cleanly in the effect below.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    const map = mapRef.current;
    const group = layerGroupRef.current;
    if (!map || !group) return;

    group.clearLayers();

    const activePoints: MapMarkerPoint[] =
      points && points.length > 0
        ? points
        : [{ lat: center[0], lng: center[1], label: '', kind: 'pin' }];

    if (radiusKm && radiusKm > 0) {
      L.circle(center, {
        radius: radiusKm * 1000,
        color: '#2563EB',
        fillColor: '#3B82F6',
        fillOpacity: 0.12,
        weight: 2,
      }).addTo(group);
    }

    const latLngs: L.LatLngExpression[] = [];
    for (const pt of activePoints) {
      if (!Number.isFinite(pt.lat) || !Number.isFinite(pt.lng)) continue;
      latLngs.push([pt.lat, pt.lng]);
      const marker = L.marker([pt.lat, pt.lng], {
        icon: makeDivIcon(pt.kind, pt.label),
        draggable: interactive && pt.kind === 'pin',
      });
      if (interactive && pt.kind === 'pin') {
        marker.on('dragend', () => {
          const ll = marker.getLatLng();
          onSelectRef.current?.(Number(ll.lat.toFixed(6)), Number(ll.lng.toFixed(6)));
        });
      }
      marker.addTo(group);
    }

    const validRoutePoints: L.LatLngExpression[] = (routePoints || [])
      .filter((pt) => Array.isArray(pt) && pt.length >= 2 && Number.isFinite(pt[0]) && Number.isFinite(pt[1]))
      .map((pt) => [pt[0], pt[1]] as [number, number]);

    if (connectRoute && validRoutePoints.length >= 2) {
      L.polyline(validRoutePoints, {
        color: '#0C8346',
        weight: 4,
        opacity: 0.9,
      }).addTo(group);
    } else if (latLngs.length >= 2 && !radiusKm) {
      L.polyline(latLngs, {
        color: '#0C8346',
        weight: 3.5,
        opacity: 0.72,
      }).addTo(group);
    }

    const boundsCoords: L.LatLngExpression[] = [...latLngs, ...validRoutePoints];
    if (boundsCoords.length > 1 && !radiusKm) {
      map.fitBounds(L.latLngBounds(boundsCoords), { padding: [36, 36], maxZoom: 16 });
    } else {
      map.setView(center, radiusKm ? 12 : zoom, { animate: true });
    }
  }, [center, zoom, radiusKm, points, routePoints, connectRoute, interactive]);

  const handleRecenter = () => {
    const map = mapRef.current;
    if (!map) return;
    const coords: L.LatLngExpression[] = (points || [])
      .filter((pt) => Number.isFinite(pt.lat) && Number.isFinite(pt.lng))
      .map((pt) => [pt.lat, pt.lng] as [number, number]);
    if (coords.length > 1 && !radiusKm) {
      map.fitBounds(L.latLngBounds(coords), { padding: [36, 36], maxZoom: 16 });
    } else {
      map.setView(center, zoom, { animate: true });
    }
  };

  return (
    <div className={`relative bg-slate-100 ${className}`}>
      <div ref={containerRef} className="w-full h-full z-0" />
      <button
        type="button"
        onClick={handleRecenter}
        title="Recenter map"
        className="absolute bottom-2.5 right-2.5 z-[400] bg-white/95 hover:bg-white border border-slate-200 text-slate-800 text-[11px] font-bold px-2.5 py-1.5 rounded-lg shadow-xs"
      >
        Recenter
      </button>
      {tileError && (
        <div className="pointer-events-none absolute top-2 left-2 z-[400] bg-white/95 border border-slate-200 text-slate-700 text-[11px] font-semibold px-2.5 py-1 rounded-lg shadow-xs">
          Map tiles offline — GPS pins remain active ({center[0].toFixed(4)}, {center[1].toFixed(4)})
        </div>
      )}
    </div>
  );
};

export default LeafletMap;
