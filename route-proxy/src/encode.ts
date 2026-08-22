import type { Point } from "./geo";

/** Bytes per encoded point: int32 lat, int32 lon, int16 elevation. */
export const POINT_BYTES = 10;

const COORD_SCALE = 1e7;

function clampInt16(v: number): number {
  if (!Number.isFinite(v)) return 0;
  if (v > 32767) return 32767;
  if (v < -32768) return -32768;
  return Math.round(v);
}

/**
 * Encode a slice of points, big-endian.
 *
 * Absolute coordinates rather than deltas. Deltas would halve the payload, but
 * simplification can leave multi-kilometre gaps on a straight road, which
 * overflows an int16 delta and needs an escape hatch. Absolute values are
 * bigger, simpler, and cannot silently corrupt a route.
 */
export function encodePoints(points: Point[]): Uint8Array {
  const out = new Uint8Array(points.length * POINT_BYTES);
  const view = new DataView(out.buffer);

  points.forEach((p, i) => {
    const at = i * POINT_BYTES;
    view.setInt32(at, Math.round(p.lat * COORD_SCALE), false);
    view.setInt32(at + 4, Math.round(p.lon * COORD_SCALE), false);
    view.setInt16(at + 8, clampInt16(p.ele), false);
  });

  return out;
}

/**
 * Base64, because Connect IQ cannot receive a binary HTTP response.
 *
 * `makeWebRequest` offers JSON, text/plain and file types only — there is no
 * ByteArray response type. So the device fetches text/plain and converts with
 * `StringUtil.convertEncodedString(..., REPRESENTATION_STRING_BASE64 ->
 * REPRESENTATION_BYTE_ARRAY)`, then reads it with `decodeNumber`.
 *
 * Costs 33% inflation, which is why chunks are smaller than the raw byte
 * ceiling would suggest. Still far cheaper than JSON numbers, which run 3-5x.
 */
export function toBase64(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]!);
  }
  return btoa(binary);
}
