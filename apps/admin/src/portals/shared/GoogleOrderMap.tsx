import React, { useEffect, useRef, useState } from 'react';
import LeafletMap, { type MapMarkerPoint } from './LeafletMap';

interface GoogleOrderMapProps {
  center: [number, number];
  zoom?: number;
  points?: MapMarkerPoint[];
  routePoints?: [number, number][];
  connectRoute?: boolean;
  strokeColor?: string;
  className?: string;
}

declare global {
  interface Window {
    google?: any;
  }
}

let googleMapsScriptPromise: Promise<boolean> | null = null;

function loadGoogleMapsJs(apiKey: string): Promise<boolean> {
  if (!apiKey) return Promise.resolve(false);
  if (window.google?.maps?.Map) return Promise.resolve(true);
  if (googleMapsScriptPromise) return googleMapsScriptPromise;

  googleMapsScriptPromise = new Promise<boolean>((resolve) => {
    const existing = document.querySelector<HTMLScriptElement>('script[data-gb-gmaps="1"]');
    if (existing) {
      existing.addEventListener('load', () => resolve(Boolean(window.google?.maps?.Map)));
      existing.addEventListener('error', () => resolve(false));
      return;
    }
    const script = document.createElement('script');
    script.dataset.gbGmaps = '1';
    script.async = true;
    script.defer = true;
    script.src = `https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(apiKey)}`;
    script.onload = () => resolve(Boolean(window.google?.maps?.Map));
    script.onerror = () => resolve(false);
    document.head.appendChild(script);
  });
  return googleMapsScriptPromise;
}

const RUNNER_MARKER_SVG_URL =
  'data:image/svg+xml;utf8,' +
  encodeURIComponent(
    '<svg xmlns="http://www.w3.org/2000/svg" width="44" height="44" viewBox="0 0 44 44">' +
      '<circle cx="22" cy="22" r="20" fill="#126B40" stroke="#FFFFFF" stroke-width="3"/>' +
      '<g fill="none" stroke="#FFFFFF" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round">' +
      '<circle cx="27" cy="12" r="2.6" fill="#FFFFFF" stroke="none"/>' +
      '<path d="M12 14h5.5v5.5H12z" fill="#FFFFFF" stroke="none"/>' +
      '<path d="M19 22l4.5-4.5 3.5 2.8h3.5"/>' +
      '<path d="M14.5 24h13.5l2.5 5H12.5z"/>' +
      '<circle cx="14" cy="30.5" r="3.4"/>' +
      '<circle cx="30" cy="30.5" r="3.4"/>' +
      '</g></svg>'
  );
function markerColor(kind: MapMarkerPoint['kind']): string {
  switch (kind) {
    case 'store':
      return '#EA580C';
    case 'runner':
      return '#2563EB';
    case 'customer':
      return '#0C8346';
    default:
      return '#DC2626';
  }
}

function createRunnerMarker(maps: any, map: any, pt: MapMarkerPoint) {
  return new maps.Marker({
    position: { lat: pt.lat, lng: pt.lng },
    map,
    title: pt.label,
    icon: {
      url: RUNNER_MARKER_SVG_URL,
      scaledSize: new maps.Size(38, 38),
      anchor: new maps.Point(19, 19),
    },
  });
}

export const GoogleOrderMap: React.FC<GoogleOrderMapProps> = ({
  center,
  zoom = 14,
  points,
  routePoints,
  connectRoute = false,
  strokeColor = '#0C8346',
  className = 'h-56 w-full rounded-2xl overflow-hidden border border-slate-200',
}) => {
  const apiKey = (import.meta.env.VITE_GOOGLE_MAPS_API_KEY as string | undefined)?.trim() || '';
  const [gmapsReady, setGmapsReady] = useState<boolean>(Boolean(apiKey && window.google?.maps?.Map));
  const [gmapsFailed, setGmapsFailed] = useState<boolean>(!apiKey);
  const containerRef = useRef<HTMLDivElement | null>(null);
  const mapRef = useRef<any>(null);
  const overlaysRef = useRef<any[]>([]);

  useEffect(() => {
    if (!apiKey) {
      setGmapsFailed(true);
      return;
    }
    let mounted = true;
    void loadGoogleMapsJs(apiKey).then((ok) => {
      if (!mounted) return;
      if (ok) {
        setGmapsReady(true);
        setGmapsFailed(false);
      } else {
        setGmapsFailed(true);
      }
    });
    return () => {
      mounted = false;
    };
  }, [apiKey]);

  const fitGoogleBounds = (map: any, maps: any) => {
    const bounds = new maps.LatLngBounds();
    let count = 0;
    for (const pt of points || []) {
      if (Number.isFinite(pt.lat) && Number.isFinite(pt.lng)) {
        bounds.extend({ lat: pt.lat, lng: pt.lng });
        count += 1;
      }
    }
    for (const rp of routePoints || []) {
      if (Array.isArray(rp) && rp.length >= 2 && Number.isFinite(rp[0]) && Number.isFinite(rp[1])) {
        bounds.extend({ lat: rp[0], lng: rp[1] });
        count += 1;
      }
    }
    if (count > 1) {
      map.fitBounds(bounds, 40);
    } else if (count === 1 && points?.[0]) {
      map.setCenter({ lat: points[0].lat, lng: points[0].lng });
      map.setZoom(zoom);
    } else {
      map.setCenter({ lat: center[0], lng: center[1] });
      map.setZoom(zoom);
    }
  };

  useEffect(() => {
    if (!gmapsReady || gmapsFailed || !containerRef.current || !window.google?.maps?.Map) return;
    const maps = window.google.maps;
    if (!mapRef.current) {
      mapRef.current = new maps.Map(containerRef.current, {
        center: { lat: center[0], lng: center[1] },
        zoom,
        mapTypeControl: false,
        streetViewControl: false,
        fullscreenControl: false,
        zoomControl: true,
      });
    }
    const map = mapRef.current;

    for (const overlay of overlaysRef.current) {
      overlay.setMap?.(null);
    }
    overlaysRef.current = [];

    for (const pt of points || []) {
      if (!Number.isFinite(pt.lat) || !Number.isFinite(pt.lng)) continue;
      const isRunner = pt.kind === 'runner';
      const marker = isRunner
        ? createRunnerMarker(maps, map, pt)
        : new maps.Marker({
            position: { lat: pt.lat, lng: pt.lng },
            map,
            title: pt.label,
            label: {
              text: pt.kind === 'store' ? 'S' : pt.kind === 'customer' ? 'H' : '•',
              color: '#FFFFFF',
              fontWeight: '700',
              fontSize: '11px',
            },
            icon: {
              path: maps.SymbolPath.CIRCLE,
              scale: 12,
              fillColor: markerColor(pt.kind),
              fillOpacity: 1,
              strokeColor: '#FFFFFF',
              strokeWeight: 2.5,
            },
          });
      overlaysRef.current.push(marker);
    }

    const validRoute = (routePoints || [])
      .filter((rp) => Array.isArray(rp) && rp.length >= 2 && Number.isFinite(rp[0]) && Number.isFinite(rp[1]))
      .map((rp) => ({ lat: rp[0], lng: rp[1] }));
    const fallbackRoute = (points || [])
      .filter((pt) => Number.isFinite(pt.lat) && Number.isFinite(pt.lng))
      .map((pt) => ({ lat: pt.lat, lng: pt.lng }));

    if ((connectRoute && validRoute.length >= 2) || fallbackRoute.length >= 2) {
      const polyline = new maps.Polyline({
        path: validRoute.length >= 2 ? validRoute : fallbackRoute,
        geodesic: true,
        strokeColor,
        strokeOpacity: validRoute.length >= 2 ? 0.92 : 0.72,
        strokeWeight: validRoute.length >= 2 ? 4 : 3.5,
        map,
      });
      overlaysRef.current.push(polyline);
    }

    fitGoogleBounds(map, maps);
  }, [gmapsReady, gmapsFailed, center, zoom, points, routePoints, connectRoute]);

  if (!apiKey || gmapsFailed || !gmapsReady) {
    return (
      <LeafletMap
        center={center}
        zoom={zoom}
        points={points}
        routePoints={routePoints}
        connectRoute={connectRoute}
        className={className}
      />
    );
  }

  return (
    <div className={`relative bg-slate-100 ${className}`}>
      <div ref={containerRef} className="w-full h-full" />
      <button
        type="button"
        onClick={() => {
          if (mapRef.current && window.google?.maps) {
            fitGoogleBounds(mapRef.current, window.google.maps);
          }
        }}
        title="Recenter map"
        className="absolute bottom-2.5 right-2.5 z-10 bg-white/95 hover:bg-white border border-slate-200 text-slate-800 text-[11px] font-bold px-2.5 py-1.5 rounded-lg shadow-xs"
      >
        Recenter
      </button>
    </div>
  );
};

export default GoogleOrderMap;
