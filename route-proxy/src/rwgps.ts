import type { RwgpsAuth } from "./auth";
import type { Point } from "./geo";
import { cueName, fitCue, mapTurn } from "./turns";

const BASE = "https://ridewithgps.com/api/v1";

export interface RouteSummary {
  id: number;
  name: string;
  distance: number;
  elevationGain: number;
}

export interface Cue {
  /** Metres along the route. */
  d: number;
  /** Core.TURN_* */
  t: number;
  /** Street or instruction. */
  n: string;
}

export interface RouteDetail {
  id: number;
  name: string;
  points: Point[];
  cues: Cue[];
}

/** Whichever credential the request resolved to — per-request or the Worker's. */
function authHeaders(auth: RwgpsAuth): HeadersInit {
  return {
    "x-rwgps-api-key": auth.apiKey,
    "x-rwgps-auth-token": auth.authToken,
    "content-type": "application/json",
    accept: "application/json",
  };
}

async function get(auth: RwgpsAuth, path: string): Promise<any> {
  const res = await fetch(`${BASE}${path}`, { headers: authHeaders(auth) });
  if (!res.ok) {
    throw new HttpError(res.status, `RideWithGPS ${res.status} for ${path}`);
  }
  return res.json();
}

export class HttpError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

/** Reads a numeric field that RideWithGPS may return as a string. */
function num(v: unknown, fallback = 0): number {
  const n = typeof v === "string" ? parseFloat(v) : (v as number);
  return Number.isFinite(n) ? n : fallback;
}

export async function listRoutes(auth: RwgpsAuth, limit: number): Promise<RouteSummary[]> {
  const body = await get(auth, `/routes.json?limit=${limit}`);
  const raw: any[] = body?.routes ?? body?.results ?? [];
  return raw.slice(0, limit).map((r) => ({
    id: num(r.id),
    name: String(r.name ?? "Untitled"),
    distance: num(r.distance),
    elevationGain: num(r.elevation_gain),
  }));
}

export async function getRoute(auth: RwgpsAuth, id: number): Promise<RouteDetail> {
  const body = await get(auth, `/routes/${id}.json`);
  const r = body?.route ?? body;

  const rawPoints: any[] = r?.track_points ?? [];
  const points: Point[] = rawPoints
    .map((p) => ({
      lat: num(p.y ?? p.lat),
      lon: num(p.x ?? p.lng ?? p.lon),
      ele: num(p.e ?? p.elevation),
      dist: num(p.d ?? p.distance),
    }))
    .filter((p) => Number.isFinite(p.lat) && Number.isFinite(p.lon) && (p.lat !== 0 || p.lon !== 0));

  const rawCues: any[] = r?.course_points ?? [];
  const cues: Cue[] = [];
  for (const c of rawCues) {
    const t = mapTurn(c.t ?? c.type);
    if (t === null) continue;
    cues.push({
      d: num(c.d ?? c.distance),
      t,
      // The arrow carries the manoeuvre, so only the street name is kept.
      // The cue sheet rides inside the meta response, which has a size ceiling.
      n: fitCue(cueName(String(c.n ?? c.name ?? "")), 28),
    });
  }
  cues.sort((a, b) => a.d - b.d);

  return { id: num(r?.id, id), name: String(r?.name ?? "Route"), points, cues };
}
