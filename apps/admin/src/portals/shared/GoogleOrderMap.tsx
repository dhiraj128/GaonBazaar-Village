import React from 'react';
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

/**
 * Unified interactive delivery map component powered by Geoapify OSM Bright via Leaflet
 * (no dependency on Google Cloud Billing for in-app map display).
 * External Google Maps continues to handle direct turn-by-turn navigation.
 */
export const GoogleOrderMap: React.FC<GoogleOrderMapProps> = ({
  center,
  zoom = 14,
  points,
  routePoints,
  connectRoute = false,
  className = 'h-56 w-full rounded-2xl overflow-hidden border border-slate-200',
}) => {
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
};

export default GoogleOrderMap;
