export interface Point {
  lat: number;
  lon: number;
  ele: number;
  /** Metres from the route start. */
  dist: number;
}

const EARTH_R = 6371008.8;

/** Equirectangular approximation. Accurate well under a metre at route scale. */
export function metresBetween(
  aLat: number, aLon: number, bLat: number, bLon: number,
): number {
  const latRad = ((aLat + bLat) / 2) * (Math.PI / 180);
  const x = (bLon - aLon) * (Math.PI / 180) * Math.cos(latRad);
  const y = (bLat - aLat) * (Math.PI / 180);
  return Math.sqrt(x * x + y * y) * EARTH_R;
}

/** Perpendicular distance from p to the segment ab, clamped to the segment. */
function perpendicular(
  p: { lat: number; lon: number },
  a: { lat: number; lon: number },
  b: { lat: number; lon: number },
): number {
  const latRad = a.lat * (Math.PI / 180);
  const ax = 0;
  const ay = 0;
  const bx = (b.lon - a.lon) * Math.cos(latRad);
  const by = b.lat - a.lat;
  const px = (p.lon - a.lon) * Math.cos(latRad);
  const py = p.lat - a.lat;

  const lenSq = bx * bx + by * by;
  let t = lenSq === 0 ? 0 : ((px - ax) * bx + (py - ay) * by) / lenSq;
  t = Math.max(0, Math.min(1, t));

  const cx = bx * t;
  const cy = by * t;
  const dx = px - cx;
  const dy = py - cy;
  return Math.sqrt(dx * dx + dy * dy) * (Math.PI / 180) * EARTH_R;
}

/**
 * Douglas-Peucker, iterative rather than recursive: a 20,000-point route would
 * blow the stack on a Worker otherwise.
 *
 * Endpoints are always kept, so the route never gets shorter at either end.
 */
export function simplify(points: Point[], toleranceM: number): Point[] {
  if (points.length <= 2 || toleranceM <= 0) return points;

  const keep = new Uint8Array(points.length);
  keep[0] = 1;
  keep[points.length - 1] = 1;

  const stack: Array<[number, number]> = [[0, points.length - 1]];

  while (stack.length > 0) {
    const [first, last] = stack.pop()!;
    if (last <= first + 1) continue;

    let worst = 0;
    let worstAt = -1;
    const a = points[first]!;
    const b = points[last]!;

    for (let i = first + 1; i < last; i++) {
      const d = perpendicular(points[i]!, a, b);
      if (d > worst) {
        worst = d;
        worstAt = i;
      }
    }

    if (worst > toleranceM && worstAt > 0) {
      keep[worstAt] = 1;
      stack.push([first, worstAt], [worstAt, last]);
    }
  }

  return points.filter((_, i) => keep[i] === 1);
}

/** Fill in cumulative distance. Recomputed after simplification, not carried
 *  over, so it always matches the geometry actually sent. */
export function withDistances(points: Point[]): Point[] {
  let running = 0;
  return points.map((p, i) => {
    if (i > 0) {
      const prev = points[i - 1]!;
      running += metresBetween(prev.lat, prev.lon, p.lat, p.lon);
    }
    return { ...p, dist: running };
  });
}
