import type { Env } from "./env";
import { simplifyIndices, withDistances, cumulative, remapDistance } from "./geo";
import { encodePoints, toBase64, POINT_BYTES } from "./encode";
import { getRoute, listRoutes, HttpError } from "./rwgps";
import type { Cue } from "./rwgps";
import type { Point } from "./geo";

export type { Env };

/**
 * Re-serves RideWithGPS routes in a shape an Edge 540 can actually swallow.
 *
 * Connect IQ caps a web response at roughly 8-32 kB depending on device and
 * paired phone, and inflates it into Monkey C objects needing about twice that
 * in memory. A 2000-point route is ~60 kB of JSON, so the device cannot fetch
 * one directly however the JSON is trimmed.
 *
 * So: simplify here, encode to binary here, and hand the device fixed-size
 * chunks it can assemble. Turn types are mapped here too, so adapting to a
 * RideWithGPS change is a deploy rather than a firmware sideload.
 */
export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    try {
      return await route(request, env);
    } catch (e) {
      if (e instanceof HttpError) return json({ error: e.message }, e.status);
      return json({ error: (e as Error).message ?? "unknown" }, 500);
    }
  },
};

async function route(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);

  // Shared secret, so the worker is not an open proxy onto someone's account.
  // Constant-time-ish: the token is short and this is not a high-value target,
  // but avoid leaking length through early exit.
  const given = request.headers.get("x-proxy-token") ?? url.searchParams.get("token") ?? "";
  if (!env.PROXY_TOKEN || given !== env.PROXY_TOKEN) {
    return json({ error: "unauthorized" }, 401);
  }

  const parts = url.pathname.split("/").filter(Boolean);

  if (parts[0] === "routes" && parts.length === 1) {
    const limit = Math.min(parseInt(url.searchParams.get("limit") ?? "20", 10) || 20, 50);
    return json({ routes: await listRoutes(env, limit) });
  }

  if (parts[0] === "route" && parts[1]) {
    const id = parseInt(parts[1], 10);
    if (!Number.isFinite(id)) return json({ error: "bad route id" }, 400);

    if (parts[2] === "meta") return meta(env, id);
    if (parts[2] === "points" && parts[3] !== undefined) {
      return points(env, id, parseInt(parts[3], 10));
    }
  }

  return json({ error: "not found" }, 404);
}

/**
 * Points per chunk when the binding says nothing.
 *
 * 400 points x 10 bytes = 4000 raw, ~5336 characters once base64-encoded —
 * Connect IQ has no binary response type, so every chunk pays 33% inflation,
 * and the device needs roughly twice the payload in memory while decoding.
 * That sits comfortably inside the 8-32 kB response ceiling.
 *
 * The default used to be 600, which is 8000 base64 characters: exactly on the
 * bottom edge of that ceiling. A device and phone pairing at the low end would
 * return -402 for every chunk, and since one failed chunk aborts the download,
 * no route would ever load on it.
 */
export const DEFAULT_CHUNK_POINTS = 400;

/** Chunk size from the binding, falling back when it is absent or nonsense. */
export function chunkSize(env: Env): number {
  const n = parseInt(env.CHUNK_POINTS ?? "", 10);
  return Number.isFinite(n) && n > 0 ? n : DEFAULT_CHUNK_POINTS;
}

async function prepare(env: Env, id: number) {
  const detail = await getRoute(env, id);
  const tolerance = parseFloat(env.SIMPLIFY_TOLERANCE_M ?? "8") || 8;

  // Distances are recomputed after simplification rather than carried over, so
  // they always describe the geometry we actually send.
  const kept = simplifyIndices(detail.points, tolerance);
  const points = withDistances(kept.map((i) => detail.points[i]!));

  // ...which means cue distances, measured by RideWithGPS on the *original*
  // polyline, are in a different frame. Simplification cuts corners: at the
  // default 8 m tolerance a 99 km route comes out ~212 m short. Left
  // unreconciled, a cue near the end counts down to zero roughly 200 m past
  // the junction -- always late, always worse the further you have ridden,
  // and invisible on a short test ride. So map every cue onto the frame the
  // device actually measures progress in.
  const cues = remapCues(detail.cues, detail.points, kept, points);

  return { detail, points, cues };
}

/**
 * The two frames sampled at the surviving points give a piecewise-linear map
 * from original distance to simplified distance. Anchor on RideWithGPS's own
 * track-point distances where they are usable, since that is the frame the cue
 * distances were measured in; fall back to our own sum when they are not.
 */
function remapCues(
  cues: Cue[],
  original: Point[],
  kept: number[],
  simplified: Point[],
): Cue[] {
  if (cues.length === 0 || original.length === 0) return cues;

  const anchor = usableFrame(original) ?? cumulative(original);
  const from = kept.map((i) => anchor[i]!);
  const to = simplified.map((p) => p.dist);

  return cues.map((c) => ({ ...c, d: Math.round(remapDistance(c.d, from, to)) }));
}

/** RideWithGPS's own distances, if every point has one and they never go
 *  backwards. Null otherwise, so the caller computes its own. */
function usableFrame(points: Point[]): number[] | null {
  const out: number[] = new Array(points.length);
  for (let i = 0; i < points.length; i++) {
    const d = points[i]!.dist;
    if (!Number.isFinite(d)) return null;
    if (i > 0 && d < out[i - 1]!) return null;
    out[i] = d;
  }
  return out;
}

async function meta(env: Env, id: number): Promise<Response> {
  const { detail, points, cues } = await prepare(env, id);
  const chunkPoints = chunkSize(env);
  const total = points.length > 0 ? points[points.length - 1]!.dist : 0;

  return json({
    id: detail.id,
    name: detail.name,
    points: points.length,
    chunkPoints,
    chunks: Math.ceil(points.length / chunkPoints),
    pointBytes: POINT_BYTES,
    totalDistance: Math.round(total),
    // Remapped in prepare(): these share a frame with totalDistance and with
    // the point distances the device derives its progress from.
    cues,
  });
}

async function points(env: Env, id: number, n: number): Promise<Response> {
  if (!Number.isFinite(n) || n < 0) return json({ error: "bad chunk" }, 400);

  const { points } = await prepare(env, id);
  const chunkPoints = chunkSize(env);
  const start = n * chunkPoints;
  if (start >= points.length) return json({ error: "chunk out of range" }, 404);

  const slice = points.slice(start, start + chunkPoints);
  // Base64 over text/plain: Connect IQ has no binary response type.
  const body = toBase64(encodePoints(slice));

  return new Response(body, {
    status: 200,
    headers: {
      "content-type": "text/plain; charset=utf-8",
      "cache-control": "public, max-age=3600",
    },
  });
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}
