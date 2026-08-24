import { afterEach, describe, expect, it, vi } from "vitest";
import worker, { chunkSize, DEFAULT_CHUNK_POINTS } from "../src/index";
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

/**
 * A RideWithGPS route detail, wandering enough that simplification keeps most
 * of it. Ids are unique per test: the prepared-route memo lives at module
 * scope, exactly as it does in a Worker isolate.
 */
function rwgpsRoute(id: number, points = 500) {
  return {
    route: {
      id,
      name: "Bench Route",
      track_points: Array.from({ length: points }, (_, i) => ({
        y: 38.8 + i * 2e-4 + Math.sin(i / 3) * 5e-4,
        x: -94.8 + i * 2e-4 + Math.cos(i / 3) * 5e-4,
        e: 300 + (i % 40),
        d: i * 20,
      })),
      course_points: [{ t: "Right", d: 1200, n: "Turn right onto Latona Avenue" }],
    },
  };
}

/** Stubs RideWithGPS and counts how often the Worker actually calls it. */
function stubUpstream(body: unknown) {
  const calls: string[] = [];
  const fetchMock = vi.fn(async (input: RequestInfo | URL) => {
    calls.push(String(input));
    return new Response(JSON.stringify(body), {
      headers: { "content-type": "application/json" },
    });
  });
  vi.stubGlobal("fetch", fetchMock);
  return calls;
}

/** As above, but keeping the headers the Worker sent upstream. */
function stubUpstreamHeaders(body: unknown) {
  const sent: Array<Record<string, string>> = [];
  vi.stubGlobal("fetch", vi.fn(async (_input: RequestInfo | URL, init?: RequestInit) => {
    sent.push(Object.fromEntries(new Headers(init?.headers).entries()));
    return new Response(JSON.stringify(body), {
      headers: { "content-type": "application/json" },
    });
  }));
  return sent;
}

const ctx = { waitUntil: (_p: Promise<unknown>) => {}, passThroughOnException: () => {} };

const ask = (path: string, e: Env = env(), headers: Record<string, string> = {}) =>
  worker.fetch(
    new Request(`https://proxy.example${path}`, {
      headers: { "x-proxy-token": "secret", ...headers },
    }),
    e,
    ctx as unknown as ExecutionContext,
  );

afterEach(() => vi.unstubAllGlobals());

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

describe("a chunked download", () => {
  it("fetches and simplifies the route once, not once per chunk", async () => {
    // The whole point: meta plus ten chunks used to be eleven full RideWithGPS
    // fetches and eleven Douglas-Peucker passes, at a trailhead, with rate
    // limiting waiting at the end of it — and one failed chunk aborts the load.
    const calls = stubUpstream(rwgpsRoute(7001, 3000));

    const meta = await ask("/route/7001/meta");
    expect(meta.status).toBe(200);
    const manifest = (await meta.json()) as { chunks: number; chunkPoints: number };
    expect(manifest.chunks).toBeGreaterThan(1);

    for (let n = 0; n < manifest.chunks; n++) {
      const chunk = await ask(`/route/7001/points/${n}`);
      expect(chunk.status).toBe(200);
      expect((await chunk.text()).length).toBeGreaterThan(0);
    }

    expect(calls.length).toBe(1);
    expect(calls[0]).toContain("/routes/7001.json");
  });

  it("still serves the same geometry from the cache as from the fetch", async () => {
    stubUpstream(rwgpsRoute(7002, 300));

    const first = await (await ask("/route/7002/points/0")).text();
    const second = await (await ask("/route/7002/points/0")).text();
    expect(second).toBe(first);
  });

  it("re-fetches when the simplify tolerance changes", async () => {
    // Serving geometry simplified under the old tolerance would be a silently
    // different route, so tolerance is part of the key.
    const calls = stubUpstream(rwgpsRoute(7003, 300));

    await ask("/route/7003/meta", env({ SIMPLIFY_TOLERANCE_M: "3" }));
    await ask("/route/7003/meta", env({ SIMPLIFY_TOLERANCE_M: "12" }));
    expect(calls.length).toBe(2);
  });

  it("answers a chunk past the end rather than an empty body", async () => {
    stubUpstream(rwgpsRoute(7004, 100));
    expect((await ask("/route/7004/points/99")).status).toBe(404);
    expect((await ask("/route/7004/points/-1")).status).toBe(400);
  });

  it("carries the cue sheet in meta, with the verb already stripped", async () => {
    stubUpstream(rwgpsRoute(7005, 100));
    const manifest = (await (await ask("/route/7005/meta")).json()) as {
      cues: Array<{ t: number; n: string }>;
      totalDistance: number;
    };
    expect(manifest.cues.length).toBe(1);
    expect(manifest.cues[0]!.n).toBe("Latona Avenue");
    expect(manifest.totalDistance).toBeGreaterThan(0);
  });
});

describe("the shared secret", () => {
  it("refuses a request without one, before touching RideWithGPS", async () => {
    const calls = stubUpstream(rwgpsRoute(7006, 50));
    const res = await worker.fetch(
      new Request("https://proxy.example/route/7006/meta"),
      env(),
      ctx as unknown as ExecutionContext,
    );
    expect(res.status).toBe(401);
    expect(calls.length).toBe(0);
  });

  it("refuses a wrong one, however nearly right", async () => {
    stubUpstream(rwgpsRoute(7007, 50));
    for (const t of ["", "secre", "secrets", "Secret", "wrong"]) {
      const res = await ask("/route/7007/meta", env(), { "x-proxy-token": t });
      expect(res.status).toBe(401);
    }
  });

  it("accepts the query parameter too, since a device may not send headers", async () => {
    stubUpstream(rwgpsRoute(7008, 50));
    const res = await worker.fetch(
      new Request("https://proxy.example/route/7008/meta?token=secret"),
      env(),
      ctx as unknown as ExecutionContext,
    );
    expect(res.status).toBe(200);
  });
});

describe("the RideWithGPS credential", () => {
  it("uses the Worker's own when the caller sends none", async () => {
    // The sideloaded app on the Edge sends nothing but the proxy token.
    const sent = stubUpstreamHeaders(rwgpsRoute(7100, 50));
    expect((await ask("/route/7100/meta")).status).toBe(200);
    expect(sent[0]!["x-rwgps-auth-token"]).toBe("token");
    expect(sent[0]!["x-rwgps-api-key"]).toBe("key");
  });

  it("passes a per-request token straight through", async () => {
    const sent = stubUpstreamHeaders(rwgpsRoute(7101, 50));
    const res = await ask("/route/7101/meta", env(), {
      "x-rwgps-auth-token": "riders-own-token",
    });
    expect(res.status).toBe(200);
    expect(sent[0]!["x-rwgps-auth-token"]).toBe("riders-own-token");
  });

  it("never serves one account's route to another from cache", async () => {
    // The leak caching would otherwise introduce the moment a second token
    // arrives: same route id, different person, same cache entry.
    const calls = stubUpstream(rwgpsRoute(7102, 300));

    await ask("/route/7102/meta", env(), { "x-rwgps-auth-token": "rider-a" });
    await ask("/route/7102/meta", env(), { "x-rwgps-auth-token": "rider-b" });
    expect(calls.length).toBe(2);

    await ask("/route/7102/meta", env(), { "x-rwgps-auth-token": "rider-a" });
    expect(calls.length).toBe(2);
  });

  it("refuses when the Worker holds no credential and none was sent", async () => {
    const calls = stubUpstream(rwgpsRoute(7103, 50));
    const bare = env({ RWGPS_API_KEY: "", RWGPS_AUTH_TOKEN: "" });
    const res = await ask("/route/7103/meta", bare);
    expect(res.status).toBe(401);
    expect(await res.json()).toEqual({ error: "no RideWithGPS credential" });
    expect(calls.length).toBe(0);
  });

  it("carries the credential to the route list as well", async () => {
    const sent = stubUpstreamHeaders({ routes: [] });
    await ask("/routes", env(), { "x-rwgps-auth-token": "rider-c" });
    expect(sent[0]!["x-rwgps-auth-token"]).toBe("rider-c");
  });
});
