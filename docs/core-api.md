# Core API contract

`Core.RideState` is the **only** interface between ride logic and rendering.
Both tracks depend on this file staying stable; changing a signature is a
cross-track change and should be agreed first.

Audited against `edge-ride-app/source/core/` on 2026-08-23 (KEV-74). Everything
below was read out of the source, not remembered; what was *not* verified is
called out at the end.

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
  `update()`, cache, and return the cached value. Every getter below is a read
  of a field cached by `update()`, with two exceptions noted in the table.
- **Null is a value, not a gap.** Read the nullability section before adding a
  caller. Collapsing "no idea" into "checked, fine" is what KEV-65 and KEV-66
  both were.

## Who is allowed to call this

Three consumers today, and only two of them are `ui`:

| Caller | What it reads |
|---|---|
| `ui/RideView.mc` | map window, turn banner, off-course, radar, the distance/time metrics |
| `ui/ClimbStrip.mc` | the climb getters and `Core.Climb` |
| `Alerts.mc` | `isOffCourse`, `offCourseDistance`, `inClimb`, `distanceToNextClimb`, `nextClimb`, `radarWorst` |

`Alerts` is **not** `ui` and **not** `core` — it is app-layer, it sits beside
`RideApp`, and it is a first-class consumer of this contract. A signature change
here breaks it just as hard as it breaks a view.

What is deliberately *not* behind `RideState` yet: gear position
(`rearDerailleurIndex`/`rearDerailleurMax`, read straight off `Activity.Info` in
`Alerts.update`) and heart-rate zones (`HrZones`, a module living at the bottom
of `ui/RideView.mc`). Both are ride logic outside core, and both are what KEV-73
is about. `Alerts.updateFrom` and `RideRecorder` are separate surfaces with their
own signatures — they are not documented here, because they are not this
interface.

## Lifecycle

```
new Core.RideState(demo)     // demo=true returns plausible values for UI work
state.update(info)           // once per second; typed Activity.Info or Null
```

`update(info)` is the production entry point, called from `RideApp.onTick()`. It
unpacks `Activity.Info` — probing optional fields with `has`, because reading an
absent one is a hard crash rather than a null — and hands plain numbers to
`updateFrom`.

### Route and cue loading

```
state.loadRoute(coords, options)               // [lat0, lon0, lat1, lon1, ...]
state.loadRouteWithElevation(coords, options)  // [lat0, lon0, ele0, lat1, ...]
state.loadCues(raw)                            // [{ "d" => m, "t" => TURN_*, "n" => name }, ...]
state.setRoute(route)                          // pre-built Core.Route
state.route()                                  // the Route model
```

Degrees and metres. `options` is passed through to `Route` (`:tolerance`,
`:windowSize`, `:decimate`, `:maxSamples`, ...).

`loadRouteWithElevation` is the one production uses: `RouteLoader.applyPending()`
calls it with `{ :decimate => false }` and then `loadCues`. **Without elevation
every climb getter answers null or false** — `loadRoute` gives you a map and a
turn banner and no climb panel. A route load resets off-course state, clears the
"ever located" flag and clears all cached climb state; it does *not* clear the
cue sheet, so `loadCues` must follow every `loadRoute*`.

### Test seams — do not "clean these up"

| Method | Why it exists | Callers today |
|---|---|---|
| `updateFrom(lat, lon, speed)` | A populated `Activity.Info` cannot be constructed in a test. The unpacking above it is the part that must run on a device. | `CoreTests`, `ClimbTests`, `OffCourseTests` — **and `RideApp.onTick()` for the demo rider**, so this is not test-only |
| `ingestRadar(raw, nowMs)` | `AntPlus.RadarTarget` cannot be constructed in a test, and the clock has to be injectable to test the 5 s staleness edge | **none** — the radar tests drive `Core.Radar.ingest` directly |
| `setRoute(route)` | Escape hatch for a pre-built `Route`, intended for the RideWithGPS ingestion path | **none** |
| `route()` | Reaches past the contract at the `Route` model | **none** |

The last three are dead as of this audit. They are documented rather than
removed because the reason each was added is still live; if you delete one,
delete the reason with it in the Linear issue.

### Demo mode

`demo` mode exists so the UI can be built before core lands. It should keep
working — it doubles as a way to exercise layouts without riding. Each getter's
demo behaviour is in the table; the rule is that a demo stand-in only appears
where the real answer is unavailable, and real data always wins.

Note that the shipped demo (`DemoRide`) calls `loadRoute` — a real route
*without* elevation — so the demo exercises the route and turn paths for real
and the climb stand-ins in parallel. See the caveats section.

## Surface

Ordered as the code is. "Demo" is what the getter returns in demo mode when the
real answer is unavailable; "—" means demo changes nothing.

### Route

| Getter | Returns | Null / false means | Demo |
|---|---|---|---|
| `hasRoute()` | Boolean | no route loaded | always true |
| `windowLocations()` | Array of `Position.Location` | empty until a route is loaded and paged | — |
| `windowVersion()` | Number | — | — |
| `distanceRemaining()` | Float or null | **no fix, on a route already started.** Never "you have arrived" | 38400.0 only when no route is loaded |
| `secondsRemaining()` | Number or null | no fix, **or** fewer than 5 moving speed samples so far | 6540 only when no route is loaded |
| `routeTotalDistance()` | Float or null | no route loaded | 42200.0 only when no route is loaded |

`windowVersion()` bumps when the window changes; the UI rebuilds its
`MapPolyline` only then, and must not rebuild every frame.

`distanceRemaining()` has the one asymmetry worth memorising. **Before the first
fix on a loaded route it returns the whole route length**, which is not a guess —
a route you have not started has all of itself remaining, and the number is the
route's own geometry. **Losing the fix later returns null**, because jumping from
20 km left back to 100 km would be a lie of the kind that gets believed. The
`_everLocated` flag is what separates the two, and it is reset by every route
load.

`routeTotalDistance()` comes from the route model's cumulative distance, so it is
right before the ride starts and cannot drift with GPS noise or a paused timer.
**The UI must not reconstruct it as remaining + elapsed**: elapsed distance is
odometer distance, a different quantity, and it is zero on the start line.

### Off course

| Getter | Returns | Null / false means | Demo |
|---|---|---|---|
| `isOffCourse()` | Boolean | on course, **or** nothing is known | — |
| `offCourseDistance()` | Float or null | no fix, or no route | — |
| `bearingToRoute()` | Float or null | no fix, or no route | — |

`offCourseDistance()` is metres to the nearest point on the route and
`bearingToRoute()` is the compass bearing back to it, degrees. **Null never
means "on the line"** — zero means that. Null means we could not ask.

`isOffCourse()` is deliberately not null-able: it is a Boolean because it drives
an alert, and hysteresis is applied so it must not flap. You go off at 25 m after
3 consecutive samples and come back on at 12 m after 2 — returning is made easier
than leaving on purpose, because a late "you are back" is annoying and a late
"you are off" means riding the wrong way. A null distance **clears** the state
rather than holding a stale alert: we cannot claim you are off a route we do not
have. Consequence for callers: `isOffCourse() == false` is not evidence you are
on course, only that nothing is currently arguing otherwise. Pair it with
`offCourseDistance() != null` if you need to know the difference.

### Climb

Climbs come from the route's elevation profile, not from live altitude: the
profile is known in advance, which is the only way to warn about a climb *before*
it starts.

| Getter | Returns | Null / false means | Demo |
|---|---|---|---|
| `hasElevationProfile()` | Boolean | the route carries no elevation | true only when no route is loaded |
| `inClimb()` | Boolean | not on a climb, or nothing known | true |
| `currentGrade()` | Float or null | no fix, or no elevation profile | 6.4 |
| `climbDistanceRemaining()` | Float or null | not in a climb | 1250.0 |
| `climbAscentRemaining()` | Float or null | not in a climb | 88.0 |
| `climbProgress()` | Float or null | not in a climb | 0.35 |
| `currentClimb()` | `Core.Climb` or null | not in a climb | the demo climb |
| `nextClimb()` | `Core.Climb` or null | no climb ahead | **null — no stand-in** |
| `distanceToNextClimb()` | Float or null | no climb ahead | **null — no stand-in** |
| `climbs()` | Array of `Core.Climb` | empty: no route, or no elevation | empty |

Units: percent, metres, metres, 0..1.

`hasElevationProfile()` lets the UI hide the climb panel outright rather than
paint a row of dashes.

`climbProgress()` is 0..1 through the current climb, given so **the UI does not
divide**. `climbs()` is every climb on the route in order and is available as
soon as the route is loaded, before the ride starts — that is the whole point of
detecting climbs from the profile rather than from live altitude.

`nextClimb()` and `distanceToNextClimb()` are the pair a "climb coming up"
warning is built from; `ClimbStrip._drawWarning` needs both non-null. A summit
belongs to its climb only when it is the finish line, so a summit finish still
reads as climbing as you cross it.

`Core.Climb` is part of this contract — `ClimbStrip` reads its fields directly:

| Field | Type | Meaning |
|---|---|---|
| `startDistance`, `endDistance` | Float | bounds, metres **along the route** |
| `startElevation`, `summitElevation` | Float | metres |
| `ascent` | Float | metres gained |
| `avgGrade`, `maxGrade` | Float | percent |
| `sampleStep` | Float | metres between profile samples |
| `grades` | Array of Float | percent, one per cell |
| `elevations` | Array of Float | metres; **one entry longer than `grades`** |
| `length()` | Float | `endDistance - startDistance`, floored above zero |
| `progressAt(d)` | Float | 0..1 |

### Next turn

| Getter | Returns | Null means | Demo |
|---|---|---|---|
| `hasCues()` | Boolean | no cue sheet loaded | — (no stand-in; false in demo) |
| `nextTurnDistance()` | Float or null | no turn ahead, **or** no fix to measure from | 300.0 |
| `nextTurnType()` | `Core.TURN_*` | never null; `TURN_NONE` when no cue is pending | `TURN_RIGHT` |
| `nextTurnName()` | String or null | no turn ahead, or the cue carried no name | "Rocky Ridge Rd" |
| `turnAfterNextDistance()` | Float or null | nothing beyond the next turn, or no fix | 1400.0 |
| `turnAfterNextType()` | `Core.TURN_*` | never null; `TURN_NONE` when nothing lies beyond | `TURN_LEFT` |

Cues come from RideWithGPS via the proxy, because **the Garmin SDK exposes no
turn manoeuvre type at all** — only `nameOfNextPoint` as a string. The demo
values are used whenever `hasCues()` is false, so a demo build shows a turn
banner without a cue sheet.

The turn-after-next exists because on gravel "left, then immediate right" is
common, and committing to a junction knowing only the first half is how you end
up on the wrong road.

`Core.TURN_*`: `TURN_NONE`, `TURN_LEFT`, `TURN_RIGHT`, `TURN_SLIGHT_LEFT`,
`TURN_SLIGHT_RIGHT`, `TURN_SHARP_LEFT`, `TURN_SHARP_RIGHT`, `TURN_STRAIGHT`,
`TURN_UTURN`, `TURN_ARRIVE`, `TURN_UNKNOWN`.

**`TURN_UNKNOWN` is the turn sheet's version of the radar's null.** It means a
cue exists here but its manoeuvre did not map to anything we recognise. It is
distinct from `TURN_NONE` (no cue pending at all) and *emphatically* distinct
from `TURN_STRAIGHT` — rendering an unmapped manoeuvre as "carry on" is a
confident instruction to ride past a junction you were supposed to turn at. A
cue with a missing or non-numeric type loads as `TURN_UNKNOWN`, never as
straight-on.

### Radar

| Getter | Returns | Null / empty means | Demo |
|---|---|---|---|
| `radarTargets()` | Array of `Core.Threat` | empty: nothing behind you **or** not reporting | — (no stand-in) |
| `radarWorst()` | `Core.THREAT_*` or null | **null means "no idea", `THREAT_NONE` means "checked, clear"** | — (no stand-in) |
| `radarAvailable()` | Boolean | not currently reporting | — (no stand-in) |

`radarTargets()` is sorted nearest first, so the UI can render by proximity
without sorting.

`Core.Threat`: `range` (m behind), `speed` (m/s closing), `level` (`THREAT_*`),
`onLeft`, `onRight`. `Core.THREAT_*`: `THREAT_NONE`, `THREAT_APPROACHING`,
`THREAT_FAST`.

There is no demo stand-in for radar. In a demo build all three getters answer as
if no sensor is present; `RideView` supplies its own `_fakeRadar` for layout
work.

## Radar liveness

An empty target list is ambiguous: a silent radar and a clear road look
identical. Since the UI paints green for "checked, clear", painting it when no
sensor is present would be false reassurance — worse than showing nothing.

So the radar model uses the `BikeRadarListener` callback as a **heartbeat**. Any
report, including an empty one, proves the radar is alive. Five seconds of
silence (`Core.Radar.STALE_MS`) marks it unavailable, and `radarWorst()` returns
null rather than `THREAT_NONE`. `radarTargets()` returns empty once stale rather
than the last known targets.

Never collapse null and `THREAT_NONE` in the UI. `RideView._worstThreat()` maps
null to `-1` and paints it grey; `Alerts._checkRadar` takes `Number or Null`
directly (KEV-49 changed it from a Boolean for exactly this reason) and will not
fire a "clear" transition off an absent sensor.

## Nullability, in one place

Every null on this interface means one of four things. If you are adding a
getter, say which:

1. **No fix.** `distanceRemaining` (once started), `secondsRemaining`,
   `offCourseDistance`, `bearingToRoute`, `currentGrade`, and every cue distance.
   A lost fix explicitly clears the route's fix rather than handing out the last
   projection — the turn banner used to freeze at "220 m — Rocky Ridge Rd" and
   stay there through the junction, and tree cover and bridges are exactly where
   fixes drop and exactly where junctions are.
2. **No route, or no such data on the route.** `routeTotalDistance`, everything
   climb-shaped without an elevation profile, everything cue-shaped without a
   cue sheet.
3. **Not applicable right now.** `climbDistanceRemaining` and friends when you
   are not on a climb; `turnAfterNextDistance` when nothing lies beyond the next
   turn.
4. **Sensor not reporting.** `radarWorst` only.

The UI renders `--` for all four. Anything that *acts* on a value — an alert, a
colour, a warning — must distinguish case 4 from `THREAT_NONE`, and should treat
case 1 as "say nothing" rather than "say clear".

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

## What this audit did not verify

Read from source only; **none of it was run**, in the simulator or otherwise:

- No build, no unit-test run, no simulator session was performed for this pass.
  Every claim above is source-reading, and the unit tests are the standing
  evidence for the behaviour — not this document.
- The **demo-mode climb columns are inconsistent in the shipped demo** and this
  was not confirmed on screen. `DemoRide` loads a route without elevation, so
  `hasElevationProfile()` answers false while `currentClimb()`, `inClimb()` and
  `currentGrade()` are simultaneously handing out demo values. A view that gated
  the climb panel on `hasElevationProfile()` would hide a panel the other getters
  are actively filling. `ClimbStrip` happens not to gate on it, so nothing is
  broken today.
- `nextClimb()` and `distanceToNextClimb()` have no demo stand-ins, so
  `ClimbStrip`'s "climb coming up" variant cannot be reached in demo mode at all.
  Believed from reading; not confirmed by running the demo.
- The 5 s radar staleness window and the off-course 25/12 m, 3/2-sample constants
  are covered by unit tests but have not been checked against a moving bike.
- `radarTargets()`, `radarWorst()` and `radarAvailable()` have never been driven
  by a real Varia through `RideState`; the radar tests exercise `Core.Radar`
  directly.
