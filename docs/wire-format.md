# Route wire format

How a RideWithGPS route reaches the Edge 540.

## Why not just fetch JSON

Connect IQ's `makeWebRequest` has a hard practical ceiling of roughly **8–32 kB**
per response, varying by device *and* by the paired phone's OS. The payload is
also inflated into Monkey C objects, needing about **twice** its size in memory
while decoding. Over the limit returns `-402 NETWORK_RESPONSE_TOO_LARGE`;
running out of room returns `-403`.

A 2000-point route as JSON is roughly 60 kB. It does not fit, and no amount of
trimming field names changes that.

So the proxy emits **binary**, and the device fetches it in **chunks**.

**Connect IQ cannot receive a binary HTTP response.** `makeWebRequest` offers
JSON, text/plain and file types only; there is no ByteArray response type. (The
`ByteArray (Since 6.0.0)` note in the Communications docs refers to
`TransmitType`, which is for sending data to a companion phone app.)

So chunks travel as **base64 over text/plain**, and the device converts with
`StringUtil.convertEncodedString(..., REPRESENTATION_STRING_BASE64 ->
REPRESENTATION_BYTE_ARRAY)` before reading them with `decodeNumber`. Base64
costs 33% inflation, which is why chunks are 400 points rather than the raw byte
ceiling would suggest — still far cheaper than JSON numbers at 3-5x.

## Endpoints

| Endpoint | Returns | Size |
|---|---|---|
| `GET /routes` | JSON list of your recent routes | small |
| `GET /route/{id}/meta` | JSON manifest: name, totals, chunk count, cue sheet | few kB |
| `GET /route/{id}/points/{n}` | base64 chunk of track points | ~5.4 kB |

The device fetches `meta`, then each `points` chunk in order, assembles them,
loads the result into `Core.Route`, and caches it so a start with no signal
still works — which on gravel is the normal case, not the exception.

## Point encoding

Absolute `int32` coordinates rather than deltas. Deltas would halve the size,
but Douglas–Peucker can leave multi-kilometre gaps on a straight road, which
overflows an `int16` delta and needs an escape hatch. Absolute values are
larger, simpler, and cannot silently corrupt a route.

Big-endian, 10 bytes per point:

| Offset | Type | Meaning |
|---|---|---|
| 0 | `int32` | latitude × 1e7 |
| 4 | `int32` | longitude × 1e7 |
| 8 | `int16` | elevation, metres |

1e-7 degrees is ~11 mm, far finer than needed, but it keeps decoding to a plain
`decodeNumber` with no scaling decisions on-device.

**Coordinates become `Double` on arrival.** Monkey C's `Float` is 32-bit and
quantises degrees to about 0.1 m, which measured an 11 m segment 0.8 % short.

## Cue sheet

Carried in `meta`, not a separate fetch — a long route has a few hundred cues at
most, which stays inside the JSON ceiling once notes are dropped.

```json
{ "d": 12450.0, "t": 2, "n": "Rocky Ridge Rd" }
```

`d` is metres along the route, `t` is a `Core.TURN_*` value, `n` is the street.

Turn types are mapped **in the proxy**, not on the device, so adapting to a
RideWithGPS change is a Worker deploy rather than a firmware sideload. An
unreadable navigational cue degrades to `TURN_UNKNOWN` (10) rather than being
dropped, and the device draws it as a ringed question mark: the junction is
real, the manoeuvre is not, and the rider looks up.

It used to degrade to `TURN_STRAIGHT`, which was worse than a missing turn
rather than better -- a straight-on arrow is not a vaguer instruction, it is a
confident instruction to ride past the junction you meant to turn at (KEV-84).
Non-navigational course points -- food, water, summits -- are still dropped
outright; they are not turns.

This is the whole reason the proxy exists. The Garmin SDK exposes **no** turn
maneuver type — only `nameOfNextPoint` as a string — so our turn banner can only
come from RideWithGPS.
