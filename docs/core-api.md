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
state.update(info)           // once per second with Activity.Info (may be null)
```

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
| `radarTargets()` | Array of `Core.Threat` | sorted nearest first |

`Core.Threat`: `range` (m), `speed` (m/s closing), `level` (`THREAT_*`),
`onLeft`, `onRight`.

## Units

Core works in **SI throughout** — metres, m/s, seconds, degrees, percent. Unit
conversion and formatting are the UI's job. Mixing units across the boundary is
how these codebases rot.
