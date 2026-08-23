import { describe, expect, it } from "vitest";
import { chunkSize, DEFAULT_CHUNK_POINTS } from "../src/index";
import { encodePoints, toBase64 } from "../src/encode";
import type { Env } from "../src/env";

const env = (over: Partial<Env> = {}): Env => ({
  RWGPS_API_KEY: "key",
  RWGPS_AUTH_TOKEN: "token",
  PROXY_TOKEN: "secret",
  CHUNK_POINTS: "",
  SIMPLIFY_TOLERANCE_M: "",
  ...over,
});

const p = (lat: number, lon: number, ele = 0) => ({ lat, lon, ele, dist: 0 });

describe("chunkSize", () => {
  it("defaults to the size the wire format was derived for", () => {
    expect(DEFAULT_CHUNK_POINTS).toBe(400);
    expect(chunkSize(env())).toBe(400);
  });

  it("keeps the default well inside the response ceiling", () => {
    // The device ceiling is 8-32 kB depending on the paired phone, and base64
    // costs 33%. A 600-point chunk is 8000 characters — on the bottom edge,
    // where an unlucky pairing returns -402 for every chunk and no route ever
    // loads. 400 leaves real headroom.
    const chunk = Array.from({ length: DEFAULT_CHUNK_POINTS }, (_, i) =>
      p(38.8 + i * 1e-5, -94.8, 300),
    );
    expect(toBase64(encodePoints(chunk)).length).toBeLessThan(6000);
  });

  it("takes the binding when it holds a usable number", () => {
    expect(chunkSize(env({ CHUNK_POINTS: "250" }))).toBe(250);
  });

  it("falls back rather than dividing a route into zero chunks", () => {
    // Math.ceil(points / 0) is Infinity, and a NaN chunk size slices nothing.
    for (const v of ["0", "-1", "many", ""]) {
      expect(chunkSize(env({ CHUNK_POINTS: v }))).toBe(DEFAULT_CHUNK_POINTS);
    }
  });
});
