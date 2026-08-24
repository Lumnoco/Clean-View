import type { Point } from "./geo";
import type { Cue } from "./rwgps";

/**
 * A route already fetched, simplified and re-measured — everything both
 * endpoints need, and the expensive half of answering either.
 */
export interface Prepared {
  id: number;
  name: string;
  /** Simplified, with cumulative distance recomputed from what survived. */
  points: Point[];
  cues: Cue[];
}

export interface PreparedStore {
  get(key: string): Promise<Prepared | null>;
  put(key: string, value: Prepared): Promise<void>;
}

/** How long a prepared route stays usable. A route is edited in minutes, not
 *  seconds, and a stale one is only ever a download away from being re-fetched. */
export const PREPARED_TTL_S = 600;

/** Isolate-local entries. Small: a 100 km route is a few hundred kB as JSON. */
const MEMO_MAX = 8;

/**
 * First tier: a bounded map inside the isolate.
 *
 * A chunked download is a burst of requests seconds apart from one device, and
 * a burst is usually served by one isolate — so this alone collapses the eleven
 * upstream fetches of a ten-chunk download into one. It also works where the
 * Cache API does not, notably `wrangler dev`.
 */
export function memoStore(now: () => number = Date.now): PreparedStore {
  const entries = new Map<string, { at: number; value: Prepared }>();

  return {
    async get(key) {
      const hit = entries.get(key);
      if (!hit) return null;
      if (now() - hit.at > PREPARED_TTL_S * 1000) {
        entries.delete(key);
        return null;
      }
      return hit.value;
    },
    async put(key, value) {
      entries.delete(key);
      entries.set(key, { at: now(), value });
      while (entries.size > MEMO_MAX) {
        const oldest = entries.keys().next();
        if (oldest.done) break;
        entries.delete(oldest.value);
      }
    },
  };
}

/** Synthetic origin: Cache API keys are URLs, and these are not real routes. */
const KEY_ORIGIN = "https://prepared.route-proxy.invalid/";

/**
 * Second tier: the colo's cache, so a second isolate does not re-fetch.
 *
 * Note this is *not* the same as the `cache-control` header on the chunk
 * response — a workers.dev response is not edge-cached by default, so that
 * header buys nothing and never has.
 *
 * Returns null where there is no Cache API at all, which is how the tests and
 * plain Node see the world.
 */
export function edgeCache(waitUntil?: (p: Promise<unknown>) => void): PreparedStore | null {
  const c = (globalThis as { caches?: { default?: Cache } }).caches?.default;
  if (!c) return null;

  const url = (key: string) => KEY_ORIGIN + encodeURIComponent(key);

  return {
    async get(key) {
      try {
        const hit = await c.match(url(key));
        return hit ? ((await hit.json()) as Prepared) : null;
      } catch {
        // A cache miss must never be worse than no cache.
        return null;
      }
    },
    async put(key, value) {
      const body = new Response(JSON.stringify(value), {
        headers: {
          "content-type": "application/json",
          "cache-control": `max-age=${PREPARED_TTL_S}`,
        },
      });
      const done = c.put(url(key), body).catch(() => {});
      if (waitUntil) waitUntil(done);
      else await done;
    },
  };
}
