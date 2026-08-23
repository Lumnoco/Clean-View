import { describe, expect, it } from "vitest";
import {
  cumulative,
  metresBetween,
  remapDistance,
  simplify,
  simplifyIndices,
  withDistances,
  type Point,
} from "../src/geo";

/**
 * Simplification cuts corners, so the route it produces is shorter than the one
 * it was given. Track-point distances are recomputed to match; cue distances
 * arrive from RideWithGPS measured on the original polyline. If the two frames
 * are not reconciled, the turn banner counts down to zero past the junction --
 * always late, and worse the further along the route the cue sits.
 */

/** A winding route: `n` points at ~10 m spacing with a lateral wobble. */
function winding(n: number): Point[] {
  const out: Point[] = [];
  let dist = 0;
  for (let i = 0; i < n; i++) {
    const lat = 45 + i * 0.00009;
    const lon = -93 + Math.sin(i / 7) * 0.00012;
    if (i > 0) {
      const prev = out[i - 1]!;
      dist += metresBetween(prev.lat, prev.lon, lat, lon);
    }
    out.push({ lat, lon, ele: 100, dist });
  }
  return out;
}

describe("remapDistance", () => {
  it("interpolates linearly between anchors", () => {
    const from = [0, 100, 200];
    const to = [0, 90, 180];
    expect(remapDistance(0, from, to)).toBe(0);
    expect(remapDistance(100, from, to)).toBe(90);
    expect(remapDistance(50, from, to)).toBeCloseTo(45, 6);
    expect(remapDistance(150, from, to)).toBeCloseTo(135, 6);
  });

  it("clamps outside the anchors rather than extrapolating", () => {
    const from = [0, 100];
    const to = [0, 90];
    expect(remapDistance(-10, from, to)).toBe(0);
    expect(remapDistance(999, from, to)).toBe(90);
  });
});

describe("simplifyIndices", () => {
  it("agrees with simplify about which points survive", () => {
    const pts = winding(400);
    const kept = simplifyIndices(pts, 8);
    const direct = simplify(pts, 8);

    expect(kept.length).toBe(direct.length);
    expect(kept.map((i) => pts[i]!.lat)).toEqual(direct.map((p) => p.lat));
  });

  it("keeps both endpoints", () => {
    const pts = winding(400);
    const kept = simplifyIndices(pts, 8);
    expect(kept[0]).toBe(0);
    expect(kept[kept.length - 1]).toBe(pts.length - 1);
  });
});

describe("cue distances mapped onto the simplified frame", () => {
  const tolerance = 8;
  const pts = winding(1200);
  const kept = simplifyIndices(pts, tolerance);
  const simplified = withDistances(kept.map((i) => pts[i]!));
  const anchor = cumulative(pts);
  const from = kept.map((i) => anchor[i]!);
  const to = simplified.map((p) => p.dist);

  it("actually shortens the route, or this test proves nothing", () => {
    const before = anchor[anchor.length - 1]!;
    const after = to[to.length - 1]!;
    expect(after).toBeLessThan(before);
    expect(before - after).toBeGreaterThan(1);
  });

  it("round-trips a cue sitting exactly on a surviving vertex", () => {
    for (const j of [0, 1, Math.floor(kept.length / 2), kept.length - 1]) {
      expect(remapDistance(from[j]!, from, to)).toBeCloseTo(to[j]!, 6);
    }
  });

  it("moves the final cue by the whole shortening", () => {
    const end = from[from.length - 1]!;
    const shortfall = end - to[to.length - 1]!;
    expect(remapDistance(end, from, to)).toBeCloseTo(end - shortfall, 6);
  });

  it("leaves cues near the start almost untouched and end cues most", () => {
    const early = 200;
    const late = from[from.length - 1]! - 200;
    const earlyError = early - remapDistance(early, from, to);
    const lateError = late - remapDistance(late, from, to);

    expect(Math.abs(earlyError)).toBeLessThan(Math.abs(lateError));
    expect(lateError).toBeGreaterThan(0); // the correction is always earlier
  });

  it("never maps a cue past the end of the route it is on", () => {
    const total = to[to.length - 1]!;
    for (const d of [0, 1, 500, 5000, total, total * 2]) {
      const mapped = remapDistance(d, from, to);
      expect(mapped).toBeGreaterThanOrEqual(0);
      expect(mapped).toBeLessThanOrEqual(total);
    }
  });

  it("keeps cue order", () => {
    const cues = [0, 900, 4000, 4001, 9000].map((d) => remapDistance(d, from, to));
    for (let i = 1; i < cues.length; i++) {
      expect(cues[i]!).toBeGreaterThanOrEqual(cues[i - 1]!);
    }
  });
});
