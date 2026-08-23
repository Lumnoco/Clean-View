/** Worker bindings. Secrets are set with `wrangler secret put`, never committed. */
export interface Env {
  /** Fallbacks. A request may carry its own RideWithGPS credential; see auth.ts. */
  RWGPS_API_KEY: string;
  RWGPS_AUTH_TOKEN: string;
  /** Shared secret the device sends, so this is not an open proxy. */
  PROXY_TOKEN: string;
  CHUNK_POINTS: string;
  SIMPLIFY_TOLERANCE_M: string;
}
