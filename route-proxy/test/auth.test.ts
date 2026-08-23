import { describe, expect, it } from "vitest";
import {
  accountFingerprint, hasRwgpsAuth, rwgpsAuth, secretsMatch,
  RWGPS_KEY_HEADER, RWGPS_TOKEN_HEADER,
} from "../src/auth";
import type { Env } from "../src/env";

const env: Env = {
  RWGPS_API_KEY: "worker-key",
  RWGPS_AUTH_TOKEN: "worker-token",
  PROXY_TOKEN: "secret",
  CHUNK_POINTS: "",
  SIMPLIFY_TOLERANCE_M: "",
};

const req = (headers: Record<string, string> = {}) =>
  new Request("https://proxy.example/routes", { headers });

describe("rwgpsAuth", () => {
  it("falls back to the Worker's own credential", () => {
    // Today's sideloaded app sends no RideWithGPS credential at all and must
    // keep working exactly as it did.
    expect(rwgpsAuth(req(), env)).toEqual({
      apiKey: "worker-key",
      authToken: "worker-token",
    });
  });

  it("prefers a token the caller sent", () => {
    const auth = rwgpsAuth(req({ [RWGPS_TOKEN_HEADER]: "rider-token" }), env);
    expect(auth.authToken).toBe("rider-token");
    // The key identifies the application, so it still comes from the Worker.
    expect(auth.apiKey).toBe("worker-key");
  });

  it("lets a caller bring its own application key too", () => {
    const auth = rwgpsAuth(
      req({ [RWGPS_KEY_HEADER]: "other-key", [RWGPS_TOKEN_HEADER]: "other-token" }),
      env,
    );
    expect(auth).toEqual({ apiKey: "other-key", authToken: "other-token" });
  });

  it("ignores an empty or whitespace header rather than authenticating as nobody", () => {
    const auth = rwgpsAuth(req({ [RWGPS_TOKEN_HEADER]: "   " }), env);
    expect(auth.authToken).toBe("worker-token");
  });

  it("reports when there is no credential at all", () => {
    const bare = { ...env, RWGPS_API_KEY: "", RWGPS_AUTH_TOKEN: "" };
    expect(hasRwgpsAuth(rwgpsAuth(req(), bare))).toBe(false);
    expect(hasRwgpsAuth(rwgpsAuth(req({ [RWGPS_TOKEN_HEADER]: "t" }), bare))).toBe(false);
    expect(hasRwgpsAuth(rwgpsAuth(req(), env))).toBe(true);
  });
});

describe("accountFingerprint", () => {
  it("is stable for one credential and different for another", async () => {
    const mine = { apiKey: "k", authToken: "a" };
    expect(await accountFingerprint(mine)).toBe(await accountFingerprint(mine));
    expect(await accountFingerprint(mine)).not.toBe(
      await accountFingerprint({ apiKey: "k", authToken: "b" }),
    );
  });

  it("does not carry the credential itself", async () => {
    // It ends up in a cache key, so it must not be the token in disguise.
    const fp = await accountFingerprint({ apiKey: "k", authToken: "hunter2" });
    expect(fp).toMatch(/^[0-9a-f]{16}$/);
    expect(fp).not.toContain("hunter2");
  });

  it("does not confuse a split between key and token", async () => {
    expect(await accountFingerprint({ apiKey: "ab", authToken: "c" })).not.toBe(
      await accountFingerprint({ apiKey: "a", authToken: "bc" }),
    );
  });
});

describe("secretsMatch", () => {
  it("accepts the right secret and nothing else", async () => {
    expect(await secretsMatch("secret", "secret")).toBe(true);
    for (const wrong of ["", "secre", "secrets", "Secret", "tercse"]) {
      expect(await secretsMatch(wrong, "secret")).toBe(false);
    }
  });

  it("refuses everything when the Worker has no token configured", async () => {
    // An unset PROXY_TOKEN is a misconfiguration, not an open door.
    expect(await secretsMatch("", "")).toBe(false);
    expect(await secretsMatch("anything", "")).toBe(false);
  });

  it("takes wildly mismatched lengths without special-casing them", async () => {
    // Both sides are digested to 32 bytes before comparison, so length is not
    // a shortcut. That the comparison is *timed* equally is a property of the
    // implementation, not something this assertion can prove.
    expect(await secretsMatch("a", "a".repeat(4096))).toBe(false);
    expect(await secretsMatch("b".repeat(4096), "a".repeat(4096))).toBe(false);
    expect(await secretsMatch("a".repeat(4096), "a".repeat(4096))).toBe(true);
  });
});
