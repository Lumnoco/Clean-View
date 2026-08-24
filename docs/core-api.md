# Core API contract

`Core.RideState` is the **only** interface between ride logic and rendering.
Both tracks depend on this file staying stable; changing a signature is a
cross-track change and should be agreed first.

## Rules

- **The UI never computes ride state.** If the UI needs a number, core exposes
  it. No distance maths, no smoothing, no threshold logic in a view.
- **Core never draws and never imports `Graphics` or `WatchUi`.** `Position` is
  allowed, because locations are data. This is what makes core unit-testable —
  tests run headless.
- **Every getter is safe to call at any time**, including before the first
  `update()` and with no route loaded. Return `null`, `false` or an empty array
  rather than throwing. The UI renders `--` for null and must never crash on
  missing data.
- **Getters are cheap.** They are called every frame at 1 Hz. Compute in
  `update()`, cache, and return the cached value.

## Lifecycle

```
new Core.RideState(demo)     // demo=true returns plausible values for UI work
state.update(info)           // once per second; typed Activity.Info or Null
```

Route loading and the test seam, which the UI does not call but should know
exist: `loadRoute(coords, options)`, `setRoute(route)`, `route()`, and
`updateFrom(lat, lon, speed)` — the last because a populated `Activity.Info`
cannot be constructed inside a test.

`demo` mode exists so the UI can be built before core lands. It should keep
working — it doubles as a way to exercise layouts without riding.

## Surface

| Getter | Returns | Notes |
|---|---|---|
| `hasRoute()` | Boolean | |
| `windowLocations()` | Array of `Position.Location` | decimated, windowed near the rider |
| `windowVersion()` | Number | bump when the window changes; UI rebuilds its polyline only then |
| `distanceRemaining()` | Float or null | metres to the end of the route |
| `secondsRemaining()` | Number or null | computed; the SDK has no `timeToDestination` |
| `isOffCourse()` | Boolean | hysteresis applied, must not flap |
| `offCourseDistance()` | Float or null | metres to the nearest point on the route |
| `bearingToRoute()` | Float or null | degrees |
| `inClimb()` | Boolean | |
| `currentGrade()` | Float or null | percent; derived, no SDK field exists |
| `climbDistanceRemaining()` | Float or null | metres to the summit |
| `climbAscentRemaining()` | Float or null | metres of ascent left |
| `nextTurnDistance()` | Float or null | metres |
| `nextTurnType()` | `Core.TURN_*` | from the RideWithGPS cue sheet |
| `nextTurnName()` | String or null | |
| `turnAfterNextDistance()` | Float or null | metres; null when there is no turn beyond the next one |
| `turnAfterNextType()` | `Core.TURN_*` | `TURN_NONE` when nothing lies beyond the next turn |
| `radarTargets()` | Array of `Core.Threat` | sorted nearest first; empty when not reporting |
| `radarWorst()` | `Core.THREAT_*` or null | **null means "no idea", `THREAT_NONE` means "checked, clear"** |
| `radarAvailable()` | Boolean | true only while the radar is actively reporting |

`Core.Threat`: `range` (m), `speed` (m/s closing), `level` (`THREAT_*`),
`onLeft`, `onRight`.

## Radar liveness

An empty target list is ambiguous: a silent radar and a clear road look
identical. Since the UI paints green for "checked, clear", painting it when no
sensor is present would be false reassurance — worse than showing nothing.

So the radar model uses the `BikeRadarListener` callback as a **heartbeat**. Any
report, including an empty one, proves the radar is alive. Five seconds of
silence marks it unavailable, and `radarWorst()` returns null rather than
`THREAT_NONE`.

Never collapse null and `THREAT_NONE` in the UI.

## Coordinates must be Double

Monkey C's `Float` is 32-bit. `45.0001` stores as `45.000099182`, which measured
an 11 m segment 0.8% short — an error that feeds straight into route length and
arrival time. **All latitude/longitude values are `Double`.** Distances and
bearings stay `Float`. Anyone writing the RideWithGPS ingestion path needs to
know this before it silently skews every distance in the app.

## Units

Core works in **SI throughout** — metres, m/s, seconds, degrees, percent. Unit
conversion and formatting are the UI's job. Mixing units across the boundary is
how these codebases rot.
