import type { Env } from "./env";

/**
 * Who the Worker talks to RideWithGPS as.
 *
 * The API key identifies the application; the auth token identifies the person.
 */
export interface RwgpsAuth {
  apiKey: string;
  authToken: string;
}

export const RWGPS_TOKEN_HEADER = "x-rwgps-auth-token";
export const RWGPS_KEY_HEADER = "x-rwgps-api-key";

/**
 * Take the RideWithGPS credential from the request, falling back to the one
 * compiled into the Worker.
 *
 * Today's deployment is one sideloaded app on one Edge for one account, and it
 * sends no credential at all — so it keeps working unchanged. But a Worker that
 * can only ever be one account is a dead end for publishing three ways over:
 * the shared secret ships inside an extractable .prg, every user would read
 * *my* routes rather than their own, and revoking one user's access would mean
 * revoking everyone's. Accepting the token per request costs nothing now and is
 * the shape a per-user token needs later.
 *
 * How the device would *obtain* a user's token is a separate and currently
 * blocked question (KEV-58/KEV-59): it needs an OAuth flow, a registered OAuth
 * client that does not exist, and an answer from RideWithGPS about whether a
 * distributed app is permitted at all. Nothing here presumes an answer.
 */
export function rwgpsAuth(request: Request, env: Env): RwgpsAuth {
  const header = (name: string) => request.headers.get(name)?.trim() ?? "";
  return {
    apiKey: header(RWGPS_KEY_HEADER) || env.RWGPS_API_KEY || "",
    authToken: header(RWGPS_TOKEN_HEADER) || env.RWGPS_AUTH_TOKEN || "",
  };
}

export function hasRwgpsAuth(auth: RwgpsAuth): boolean {
  return auth.apiKey.length > 0 && auth.authToken.length > 0;
}

async function sha256(text: string): Promise<Uint8Array> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return new Uint8Array(digest);
}

/**
 * A short, stable, non-reversible name for whoever this credential belongs to.
 *
 * Cached routes are keyed by it. Without that, the moment a second person's
 * token reaches this Worker they would be served the first person's route from
 * cache — a credential-scoped leak introduced by caching, not by per-user
 * tokens, and far easier to add now than to notice later.
 */
export async function accountFingerprint(auth: RwgpsAuth): Promise<string> {
  const bytes = await sha256(`${auth.apiKey}\n${auth.authToken}`);
  return Array.from(bytes.slice(0, 8), (b) => b.toString(16).padStart(2, "0")).join("");
}

/**
 * Compare two secrets in time that does not depend on either one.
 *
 * `given !== expected` gives up at the first differing character, and earlier
 * still if the lengths differ, which leaks both. Digesting first is what makes
 * this honest rather than merely careful-looking: SHA-256 output is always 32
 * bytes, so the loop runs the same number of times whatever was sent, and the
 * result is not observable before the end of it.
 *
 * This is not a high-value target and the previous comparison was fine for the
 * threat model. The comment above it claimed to avoid leaking length, though,
 * and it did not — so either the claim or the code had to go.
 */
export async function secretsMatch(given: string, expected: string): Promise<boolean> {
  // An unset PROXY_TOKEN is a misconfigured Worker, not a wrong guess: refuse
  // everything rather than letting "" match "".
  if (!expected) return false;

  const [a, b] = await Promise.all([sha256(given), sha256(expected)]);
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i]! ^ b[i]!;
  return diff === 0;
}
