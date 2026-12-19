/**
 * Shared Geoapify OSM Bright interactive map tile configuration for Customer, Vendor,
 * and Runner web portals. Exclusively handles map display; GPS, geocoding, PIN code,
 * and routing logic remain on existing services.
 *
 * Key is read exclusively from `VITE_GEOAPIFY_API_KEY` (configured on Vercel).
 * Never hardcode or store credentials locally.
 */

export interface GeoapifyTileConfig {
  url: string;
  fallbackUrl: string;
  attribution: string;
  fallbackAttribution: string;
  maxZoom: number;
  provider: 'geoapify' | 'osm-fallback';
  style: string;
}

const OSM_FALLBACK_URL = 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png';
const OSM_FALLBACK_ATTRIBUTION =
  '© <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener noreferrer">OpenStreetMap</a> contributors';

const GEOAPIFY_ATTRIBUTION =
  'Powered by <a href="https://www.geoapify.com/" target="_blank" rel="noopener noreferrer">Geoapify</a> | ' +
  '<a href="https://openmaptiles.org/" target="_blank" rel="noopener noreferrer">© OpenMapTiles</a> ' +
  '<a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener noreferrer">© OpenStreetMap</a> contributors';

export function getGeoapifyApiKey(): string {
  const raw = (import.meta.env.VITE_GEOAPIFY_API_KEY as string | undefined)?.trim() || '';
  if (!raw || raw.length < 16 || raw.toLowerCase().includes('your_')) {
    return '';
  }
  return raw;
}

export function getGeoapifyTileConfig(): GeoapifyTileConfig {
  const key = getGeoapifyApiKey();
  if (key) {
    return {
      url: `https://maps.geoapify.com/v1/tile/osm-bright/{z}/{x}/{y}.png?apiKey=${encodeURIComponent(key)}`,
      fallbackUrl: OSM_FALLBACK_URL,
      attribution: GEOAPIFY_ATTRIBUTION,
      fallbackAttribution: OSM_FALLBACK_ATTRIBUTION,
      maxZoom: 20,
      provider: 'geoapify',
      style: 'osm-bright',
    };
  }
  return {
    url: OSM_FALLBACK_URL,
    fallbackUrl: OSM_FALLBACK_URL,
    attribution: OSM_FALLBACK_ATTRIBUTION,
    fallbackAttribution: OSM_FALLBACK_ATTRIBUTION,
    maxZoom: 19,
    provider: 'osm-fallback',
    style: 'osm-fallback',
  };
}
