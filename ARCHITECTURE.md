# Architecture findings

Recorded 2026-08-22, after direct experiment plus SDK and community research.

## Data fields cannot render maps

Established three independent ways.

**1. Controlled experiment (`spike-map/` and `spike-app/`).** Identical map code
— same `MapView` subclass, same Olathe coordinates from the SDK's MapSample,
same red 4-point polyline, same `setMapVisibleArea` and
`setScreenVisibleArea(0,0,246,200)`, same simulator session:

| App type | Result | Memory |
|---|---|---|
| `datafield` | blank white, nothing drawn | 8.0 / 124.4 kB |
| `watch-app` | full cartography, street names, polyline drawn | 7.5 / 1019.4 kB |

The data field's `MapView` constructs, accepts a polyline, and runs
`onLayout` / `onShow` / `onUpdate` every cycle without throwing. It simply
rasterises nothing. Driving the full View lifecycle and using an explicit
bounding box (removing any dependence on a GPS fix) changed nothing.

**2. The API docs are misleading.** `MapView` and `MapTrackView` both list
"Data Field" under supported app types. That listing is wrong in practice.

**3. Community and product corroboration.** The Connect IQ forums state plainly
that "data fields unfortunately do not have the ability to display a MapView or
a MapTrackView". More tellingly, dynamicWatch ships both architectures and the
split falls exactly on this line:

- **mapField** (a *data field*) — draws your route line and an off-track
  breadcrumb. **No basemap.** Their docs note data fields "are not allowed to do
  as much as full apps".
- **dwMap Premium** (a *device app*) — draws a background basemap *and* the
  route line.

That is the same fork we face, resolved the same way by someone who has shipped
both.

## Consequences

A data field can still draw a route line, position and turn cues itself with
plain `dc` primitives. What it cannot do is put Garmin's cartography underneath.

## Memory (edge540)

| App type | Limit |
|---|---|
| datafield | 131,072 B (128 kB) |
| glance | 65,536 B |
| watchApp | 1,048,576 B (1 MB) |
| background | 32,768 B |

Our rendering code is cheap — the full metric field runs at 10.0 kB — so
essentially the whole budget is available for route data.

## MapPolyline

- No hard cap on point count; memory and render performance are the limits, and
  **the app is responsible for trimming**. Decimation and windowing are on us.
- Only one polyline may be displayed per view.
- Historical simulator bugs with polylines over 10 and over 20 vertices are
  fixed in current SDKs, but they signal that long polylines are not a
  well-trodden path.

## Reliability risk with MapView

An open bug reports maps sporadically failing to render on real devices, either
at app start or when moving into a new area, persisting for the whole session.
The workaround is opening the native Map app first, which is useless mid-ride.
Garmin closed it unreproducible roughly seven years ago; it is not fixed.

This matters: it is a risk taken on only by the device-app path, and it bites
hardest in exactly our use case — unfamiliar gravel, far from home.

## Open decision

- **A — data field.** Native map page and turn-by-turn stay intact; we own the
  metrics screen and may draw our own breadcrumb. 128 kB. No custom cartography.
- **B — device app.** Real basemap with our own polyline, turn banner and
  layout. 1 MB. Costs: reimplement recording via `ActivityRecording`, lose
  ClimbPro, Strava live segments, native rerouting and alerts, and inherit the
  rendering bug above.

---

# Device app plan (decision: option B, 2026-08-22)

## Confirmed available

**Ride recording** — `ActivityRecording.createSession({:sport=>Activity.SPORT_CYCLING})`
with `start()` / `stop()` / `save()` / `discard()` / `addLap()`. Produces a normal
FIT file that syncs to Garmin Connect and onward to Strava like any other ride.
Requires the `Fit` and `Positioning` permissions.

**Alerts** — `Attention.vibrate()` takes an array of `VibeProfile` (duty cycle
and duration), and `Attention.playTone()` accepts either a preset or a custom
`toneProfile` array. The full preset set is available (`TONE_ALERT_HI`,
`TONE_LAP`, `TONE_DISTANCE_ALERT`, ...). We can build better alerting than
native, since we control what triggers it.

**Varia radar** — `AntPlus.BikeRadar` with a `BikeRadarListener`, returning
`RadarTarget` objects:

| Field | Meaning |
|---|---|
| `range` | metres behind |
| `speed` | closing speed, m/s |
| `threat` | `THREAT_LEVEL_NO_THREAT` / `VEHICLE_APPROACHING` / `VEHICLE_FAST_APPROACHING` |
| `threatSide` | `THREAT_SIDE_LEFT` / `RIGHT` / `NO_SIDE` |

Edge 540 is explicitly supported. Multiple targets are reported, so a proper
radar column with per-vehicle range and closing speed is possible — considerably
more than the native thin strip conveys.

**Climb tool** — nothing to check: we hold the route's elevation profile from
RideWithGPS, so climb detection, gradient, distance to summit and remaining
ascent are all ours to compute. This is the one area where beating Garmin is
straightforward, since ClimbPro's weakness is presentation, not data.

## The real casualty: rerouting

There is **no routing engine exposed to Connect IQ**. The module list contains
no navigation or routing module of any kind — `Position` is the only
location-related module. A device app cannot compute a new route when you leave
the course.

What we *can* do, holding the route ourselves:

- Detect off-course precisely, and immediately — distance to the nearest point
  on the polyline.
- Show bearing and distance back to the line, with the route and your position
  drawn over real cartography. On a map this is genuinely usable for getting
  back on.
- Alert on it properly, which native does poorly.

What we cannot do is compute a path back along actual roads.

**Escape hatch.** `System.exitTo()` can launch a *native* app with a
`PersistedContent.Course` / `Route` / `Track` via `toIntent()`. So a "hand me to
native navigation" action is possible — but `exitTo` exits our app, which ends
our recording. It is a one-way door, not a blend.

## New risks we take on

- The unresolved sporadic map-tile rendering bug (see above).
- We own the entire activity lifecycle: GPS acquisition, start/stop/save/discard
  prompts, auto-pause, laps, low-battery behaviour.
