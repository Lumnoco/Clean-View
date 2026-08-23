import { describe, expect, it } from "vitest";
import { encodePoints, POINT_BYTES } from "../src/encode";
import { simplify, withDistances, metresBetween } from "../src/geo";

const p = (lat: number, lon: number, ele = 0) => ({ lat, lon, ele, dist: 0 });

describe("encodePoints", () => {
  it("round-trips coordinates within a centimetre", () => {
    const pts = [p(38.85391, -94.7963, 312), p(-33.8688, 151.2093, -5)];
    const buf = encodePoints(pts);
    const view = new DataView(buf.buffer);

    expect(buf.byteLength).toBe(pts.length * POINT_BYTES);

    for (let i = 0; i < pts.length; i++) {
      const lat = view.getInt32(i * POINT_BYTES, false) / 1e7;
      const lon = view.getInt32(i * POINT_BYTES + 4, false) / 1e7;
      const ele = view.getInt16(i * POINT_BYTES + 8, false);
      expect(Math.abs(lat - pts[i]!.lat)).toBeLessThan(1e-7);
      expect(Math.abs(lon - pts[i]!.lon)).toBeLessThan(1e-7);
      expect(ele).toBe(pts[i]!.ele);
    }
  });

  it("clamps absurd elevations instead of wrapping", () => {
    // A wrapped int16 turns a data glitch into a cliff in the climb profile.
    const buf = encodePoints([p(0, 0, 99999), p(0, 0, -99999)]);
    const view = new DataView(buf.buffer);
    expect(view.getInt16(8, false)).toBe(32767);
    expect(view.getInt16(POINT_BYTES + 8, false)).toBe(-32768);
  });

  it("produces a payload that fits the device budget", () => {
    const pts = Array.from({ length: 600 }, (_, i) => p(38.8 + i * 1e-5, -94.8, 300));
    expect(encodePoints(pts).byteLength).toBe(6000);
  });
});

describe("simplify", () => {
  it("keeps endpoints and drops collinear middles", () => {
    const line = Array.from({ length: 50 }, (_, i) => p(38.8 + i * 1e-4, -94.8));
    const out = simplify(line, 8);
    expect(out.length).toBe(2);
    expect(out[0]).toEqual(line[0]);
    expect(out[out.length - 1]).toEqual(line[line.length - 1]);
  });

  it("keeps a corner that matters", () => {
    const pts = [p(38.80, -94.80), p(38.81, -94.80), p(38.81, -94.79)];
    expect(simplify(pts, 8).length).toBe(3);
  });

  it("survives a route long enough to blow a recursive implementation", () => {
    const many = Array.from({ length: 20000 }, (_, i) =>
      p(38.8 + i * 1e-6, -94.8 + Math.sin(i / 500) * 1e-4),
    );
    expect(() => simplify(many, 8)).not.toThrow();
    expect(simplify(many, 8).length).toBeLessThan(many.length);
  });
});

describe("withDistances", () => {
  it("recomputes cumulative distance from the surviving geometry", () => {
    const out = withDistances([p(38.85, -94.80), p(38.86, -94.80)]);
    expect(out[0]!.dist).toBe(0);
    const expected = metresBetween(38.85, -94.8, 38.86, -94.8);
    expect(Math.abs(out[1]!.dist - expected)).toBeLessThan(0.5);
    expect(out[1]!.dist).toBeGreaterThan(1000);
  });
});

import { toBase64 } from "../src/encode";

describe("toBase64", () => {
  it("round-trips through the same decoding the device performs", () => {
    const pts = [p(38.85391, -94.7963, 312), p(47.6062, -122.3321, 56)];
    const b64 = toBase64(encodePoints(pts));

    const bin = atob(b64);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    const view = new DataView(bytes.buffer);

    expect(bytes.length).toBe(pts.length * POINT_BYTES);
    expect(view.getInt32(0, false) / 1e7).toBeCloseTo(38.85391, 5);
    expect(view.getInt32(4, false) / 1e7).toBeCloseTo(-94.7963, 5);
    expect(view.getInt16(8, false)).toBe(312);
    expect(view.getInt32(POINT_BYTES, false) / 1e7).toBeCloseTo(47.6062, 5);
  });

  it("stays inside the device response budget for a full chunk", () => {
    const pts = Array.from({ length: 400 }, (_, i) => p(38.8 + i * 1e-5, -94.8, 300));
    const b64 = toBase64(encodePoints(pts));
    // 4000 raw bytes -> ~5336 base64 chars, comfortably under the ceiling.
    expect(b64.length).toBeLessThan(6000);
  });
});

/**
 * Three points chosen to exercise every sign and both hemispheres:
 *
 *   38.85391,  -94.7963,   312 m   northern, western, positive elevation
 *  -33.8688,   151.2093,    -5 m   southern, eastern, negative elevation
 *   45.0001,  -122.6784,  1000 m   the value from docs/core-api.md that a
 *                                  32-bit Float stores as 45.000099182
 */
const WIRE_FIXTURE_POINTS = [
  p(38.85391, -94.7963, 312),
  p(-33.8688, 151.2093, -5),
  p(45.0001, -122.6784, 1000),
];

/**
 * SHARED CONSTANT — the same literal string appears as WIRE_FIXTURE_B64 in
 * edge-ride-app/source/tests/WireTests.mc, where it is decoded back to the
 * three points above.
 *
 * Everything before this test verified the two sides of the wire format
 * independently: the proxy round-tripped its own encoder, and the device tested
 * nothing at all. A byte-order or offset regression on either side passed both
 * suites while silently corrupting every coordinate in a route. Pinning one
 * literal from both ends is what makes that impossible.
 *
 * So: changing this string without changing the copy in WireTests.mc is the bug
 * this pair exists to catch. Edit them together or not at all.
 */
const WIRE_FIXTURE_B64 = "Fyii3Md/O4gBOOvQCABaILVI//sa0nhotuDDAAPo";

describe("wire format fixture", () => {
  it("encodes to exactly the string the device decodes", () => {
    expect(toBase64(encodePoints(WIRE_FIXTURE_POINTS))).toBe(WIRE_FIXTURE_B64);
  });

  it("is three whole points and nothing else", () => {
    expect(encodePoints(WIRE_FIXTURE_POINTS).byteLength).toBe(3 * POINT_BYTES);
  });
});
