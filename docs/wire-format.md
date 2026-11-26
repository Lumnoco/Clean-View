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
and loads the result into `Core.Route`.

Every request is retried twice before the download gives up, and the chunks
already fetched survive a retry (KEV-69).

## The cache

A start with no signal has to work — on gravel that is the normal case, not the
exception. So a completed download is written to `Application.Storage`, and the
app replays it on the next start with no network, no phone and **no proxy
configured at all** (KEV-68).

For a long time this section claimed the cache existed when it did not, which is
why it now says exactly what is stored:

| Key | Value |
|---|---|
| `rc.m` | manifest: `{ id, name, chunks, cues }` |
| `rc.c0` … `rc.cN` | the base64 chunk strings, exactly as they arrived |

**Base64 chunks, not decoded coordinates.** A 102 km route is ~24,000 `Double`s
once decoded; storing that array means materialising all of it in one callback
on the way back out, which is the shape the watchdog kills — the same reason
`RouteLoader.applyPending` exists. Replaying the chunks instead goes back
through the same `decodeInto`, **one chunk per timer callback**, so a cached
load has the watchdog profile the network path already has and that a real
102 km route is known to survive. The cache is a recording of the wire, not a
second representation of a route that could drift from it.

**The manifest is written last**, after every chunk. A download interrupted
half way therefore leaves chunks with no manifest, and a chunk with no manifest
is never read: nobody sets off on the first third of a route.

**One route, and starting a new download drops the old one first.** Connect IQ
does not expose how much room is left, so an eviction policy across several
routes would be guesswork whose failure arrives mid-download at a trailhead. The
cost is real and deliberate: a download that dies at chunk 3 leaves no cache at
all rather than yesterday's route. The alternative — new chunks under a manifest
still describing the old route — is a route spliced from two downloads, which
looks plausible on the map and is wrong everywhere.

**Invalidation is the rider, not a timestamp.** A route edited in RideWithGPS
after it was cached cannot be detected without asking the proxy, and if the
proxy can be asked then this is not the case the cache exists for. So a fresh
download always wins, and while a cached route is the one being ridden the
status pill says `CACHED ROUTE` rather than clearing — "this may be yesterday's
line" belongs on screen, not inferred.

Storage refusing a write never fails a download: the ride works either way, only
the next start is poorer.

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
