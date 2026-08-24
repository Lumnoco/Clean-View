import { afterEach, describe, expect, it, vi } from "vitest";
import { edgeCache, memoStore, PREPARED_TTL_S, type Prepared } from "../src/cache";

const prepared = (id: number): Prepared => ({
  id,
  name: `Route ${id}`,
  points: [{ lat: 38.8, lon: -94.8, ele: 300, dist: 0 }],
  cues: [],
});

describe("memoStore", () => {
  it("hands back what it was given", async () => {
    const store = memoStore();
    await store.put("1:3", prepared(1));
    expect((await store.get("1:3"))?.id).toBe(1);
  });

  it("misses on a key it has never seen", async () => {
    expect(await memoStore().get("nope")).toBeNull();
  });

  it("keeps entries apart by key, so tolerance changes are not served stale", async () => {
    const store = memoStore();
    await store.put("1:3", prepared(1));
    expect(await store.get("1:8")).toBeNull();
  });

  it("expires rather than serving a route edited since", async () => {
    let now = 1_000_000;
    const store = memoStore(() => now);
    await store.put("1:3", prepared(1));

    now += PREPARED_TTL_S * 1000 - 1;
    expect(await store.get("1:3")).not.toBeNull();

    now += 2;
    expect(await store.get("1:3")).toBeNull();
  });

  it("stays bounded, dropping the oldest first", async () => {
    // A Worker isolate is not a place to grow an unbounded map of route
    // geometry; a 100 km route is a few hundred kB.
    const store = memoStore();
    for (let i = 0; i < 20; i++) await store.put(`${i}:3`, prepared(i));

    expect(await store.get("0:3")).toBeNull();
    expect((await store.get("19:3"))?.id).toBe(19);
  });

  it("refreshes an entry it already holds rather than duplicating it", async () => {
    let now = 1_000_000;
    const store = memoStore(() => now);
    await store.put("1:3", prepared(1));
    now += PREPARED_TTL_S * 900;
    await store.put("1:3", prepared(1));

    now += PREPARED_TTL_S * 900;
    expect(await store.get("1:3")).not.toBeNull();
  });

});

/**
 * Against a Cache-shaped stub, not a real colo cache — there is no Workers
 * runtime in this suite. What is proven here is the key derivation, the JSON
 * round trip and that a failing cache is not worse than no cache.
 */
describe("edgeCache", () => {
  afterEach(() => vi.unstubAllGlobals());

  function stubCaches() {
    const store = new Map<string, string>();
    const c = {
      async match(key: string) {
        const hit = store.get(key);
        return hit === undefined ? undefined : new Response(hit);
      },
      async put(key: string, res: Response) {
        store.set(key, await res.text());
      },
    };
    vi.stubGlobal("caches", { default: c });
    return store;
  }

  it("is absent where there is no Cache API, rather than throwing", () => {
    expect(edgeCache()).toBeNull();
  });

  it("round-trips a prepared route", async () => {
    stubCaches();
    const cache = edgeCache()!;
    await cache.put("1:3", prepared(1));

    const back = await cache.get("1:3");
    expect(back).toEqual(prepared(1));
    expect(await cache.get("1:8")).toBeNull();
  });

  it("hands the write to waitUntil when there is one", async () => {
    stubCaches();
    const pending: Promise<unknown>[] = [];
    const cache = edgeCache((p) => pending.push(p))!;

    await cache.put("2:3", prepared(2));
    expect(pending.length).toBe(1);
    await Promise.all(pending);
    expect((await cache.get("2:3"))?.id).toBe(2);
  });

  it("treats a broken cache as a miss", async () => {
    vi.stubGlobal("caches", {
      default: {
        async match() { throw new Error("cache is having a day"); },
        async put() { throw new Error("cache is having a day"); },
      },
    });
    const cache = edgeCache()!;
    await expect(cache.put("3:3", prepared(3))).resolves.toBeUndefined();
    expect(await cache.get("3:3")).toBeNull();
  });
});
