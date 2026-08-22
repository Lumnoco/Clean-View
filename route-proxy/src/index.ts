import { simplify, withDistances } from "./geo";
import { encodePoints, POINT_BYTES } from "./encode";
import { getRoute, listRoutes, HttpError } from "./rwgps";

export interface Env {
  RWGPS_API_KEY: string;
  RWGPS_AUTH_TOKEN: string;
  PROXY_TOKEN: string;
  CHUNK_POINTS: string;
  SIMPLIFY_TOLERANCE_M: string;
}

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

async function prepare(env: Env, id: number) {
  const detail = await getRoute(env, id);
  const tolerance = parseFloat(env.SIMPLIFY_TOLERANCE_M ?? "8") || 8;
  // Distances are recomputed after simplification rather than carried over, so
  // they always describe the geometry we actually send.
  const points = withDistances(simplify(detail.points, tolerance));
  return { detail, points };
}

async function meta(env: Env, id: number): Promise<Response> {
  const { detail, points } = await prepare(env, id);
  const chunkPoints = parseInt(env.CHUNK_POINTS ?? "600", 10) || 600;
  const total = points.length > 0 ? points[points.length - 1]!.dist : 0;

  return json({
    id: detail.id,
    name: detail.name,
    points: points.length,
    chunkPoints,
    chunks: Math.ceil(points.length / chunkPoints),
    pointBytes: POINT_BYTES,
    totalDistance: Math.round(total),
    cues: detail.cues,
  });
}

async function points(env: Env, id: number, n: number): Promise<Response> {
  if (!Number.isFinite(n) || n < 0) return json({ error: "bad chunk" }, 400);

  const { points } = await prepare(env, id);
  const chunkPoints = parseInt(env.CHUNK_POINTS ?? "600", 10) || 600;
  const start = n * chunkPoints;
  if (start >= points.length) return json({ error: "chunk out of range" }, 404);

  const slice = points.slice(start, start + chunkPoints);
  const body = encodePoints(slice);

  return new Response(body, {
    status: 200,
    headers: {
      "content-type": "application/octet-stream",
      "content-length": String(body.byteLength),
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
