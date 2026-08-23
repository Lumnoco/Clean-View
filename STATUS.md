# Status

Last updated 2026-08-22 (evening). Read this first when picking the project back up.

## Immediate next action

**Ride it.** Field test is planned for the next daylight hours. Everything below
the bench line is unproven, and the recording lifecycle has never recorded a
real ride.

Do a short there-and-back first and confirm the FIT saves, reaches Garmin
Connect and forwards to Strava, *before* trusting it with a ride you care about.

**Confirm the right build is on the device before setting off:** this build is
unmistakable -- the metric strip is a 2x2 grid (speed / heart, distance / gear)
over a single thin rail carrying the times. Anything showing three columns of
numbers is an old build.

## Read this first: what is new, and what has never been seen

Two sessions of review produced 33 Linear issues (KEV-62 to KEV-94) and seven
commits on `review-fixes-pre-ride`. What is in this build:

**Correctness, bench-verified only:**

- **KEV-62** the nearest-point search can no longer match the far leg of an
  out-and-back. It used to be able to report "0.0 remaining, no turns" at the
  start line. Ride a there-and-back and watch the first fix.
- **KEV-65** losing GPS while off course no longer plays the "back on course"
  chime. Ride off route, then into tree cover.
- **KEV-64** `onStop` now saves an open ride. Untestable at a bench and it has
  no test -- confirm a FIT survives an exit that does not go through the back
  button.
- **KEV-93/91** the route picker no longer pushes itself on top of the ride
  screen. Launch, press START immediately, and confirm nothing steals the
  press. Loading a route is now under the ride menu.

**The strip has never been rendered.** The layout was written against measured
font metrics but the simulator would not load the app for a look -- `monkeydo`
returned nothing and the window would not capture. So the 2x2 grid, the heart
zone bar and the rail are **unproven at the pixel level**. Expect to need offset
tweaks. Check in particular:

- Does the speed hero (`FONT_NUMBER_THAI_HOT`) fit, or does it overflow its
  quadrant? This is the single most likely thing to be wrong.
- Do the heart zone bar and the gear digit collide?
- Does the rail text fit on one line at 246 px, or does it clip?
- Does the map still render? `STRIP_H` went 90 to 116, so `MAP_BOTTOM` moved.

**Not in this build:** KEV-63 (cue distances in the wrong frame) is a Cloudflare
Worker change and needs `npm run deploy` in `route-proxy/` before it does
anything. Turns still announce up to ~200 m late on a long route until then.

Then watch for, in rough order of how likely they are to disappoint:

- The buttons (`799015c`, never pressed on hardware). START should start and
  stop, LAP should add a lap, and back with a ride open should offer to save
  rather than exiting. Confirm START does not double-toggle.
- GPS quality against the route line, and whether off-course fires sensibly.
  Deliberately ride off the route: TONE_ALARM, again each time the error
  doubles, TONE_START when back on. The pill says how far off and which way.
- The turn banner at an actual junction -- is 500 m the right lead, is the arrow
  readable at speed
- The climb tones: one before the climb at the warn distance, one at the summit
- Varia radar with the real sensor; SRAM AXS gear index with the real groupset
- Battery drain over hours, since map rendering is not free
- Whether the climb strip's segmentation matches what the road actually does

If it crashes, pull the log -- it names the exact file and line:

```
/opt/homebrew/bin/mtp-getfile <id> /tmp/ciq.log     # id from mtp-files | grep CIQ_LOG
```

## What works

Verified on the physical Edge 540 unless noted.

- **Map** — Garmin cartography renders on device. This was the biggest risk of
  the device-app architecture and it is retired.
- **A real 102 km route loads on device**: downloaded in chunks, decoded, built
  and rendered, with the cue sheet driving the turn banner. This exercises the
  entire pipeline and was the last bench milestone.
- Route polyline, metric strip, climb strip, radar ribbon, recording state.
- **Alerts for off-course, climbs, gear limits and radar** (KEV-44), each
  individually switchable. Verified by unit test, never heard on a road.
- **Units follow the device**: distance and speed from `distanceUnits`,
  elevation from `elevationUnits`, falling back to statute if a device will not
  say. See `edge-ride-app/source/ui/Units.mc`.
- **One demo flag.** `DemoRide.enabled()` arms every piece of fake data in the
  app and nothing else does; it is off by default, and while it is on the ride
  screen carries a DEMO pill.
- **Route ingestion end to end**: Cloudflare Worker → RideWithGPS → simplified,
  turn-mapped, base64 chunks → device decode. Verified against a live account;
  a decoded chunk checks out as correct coordinates.
- **The ride screen has now been seen**, in the simulator, with a real route
  loaded: cartography, route line, position marker, the metric strip in statute
  units, dashes where nothing real is reporting, and the recording pill
  responding to the buttons. First visual confirmation of any of it.
- 104 device tests, 23 proxy tests, all passing.

## What is built but unproven

Everything remaining is a question only a moving bike answers.

- Anything in motion: GPS quality, off-course behaviour, the turn banner at a
  real junction.
- Every alert as a *sound*. The decisions are tested; which tone comes out, and
  whether it is audible over wind at 40 km/h, is not.
- The off-course pill and the DEMO pill. The pill stack renders (the recording
  pill was seen in the simulator) but neither of those two conditions is
  reachable without a position feed, so both are still unseen.
- Every button. Wired against the SDK's device profile, never pressed on
  hardware. Including whether back really would have exited without saving --
  the guard is built on reading the lifecycle, not on watching it fail.
- Varia radar with a real sensor; SRAM AXS gear index with the real groupset.
- FIT save → Garmin Connect → Strava.
- Battery drain over a multi-hour ride.

## Architecture, in one paragraph

A Connect IQ **device app** (not a data field: data fields cannot render
cartography — proven by controlled experiment, see `ARCHITECTURE.md`). It
replaces the native ride, so recording, alerts and the climb tool are ours.
Rerouting is impossible — no routing engine is exposed — and that was accepted
deliberately: off-course detection plus a line back, on a real map. Routes and
the cue sheet come from RideWithGPS through a Cloudflare Worker, because the
Garmin SDK exposes no turn manoeuvre types at all.

## Hard-won constraints — do not relearn these

- **Never call `WatchUi.requestUpdate()` on a MapView.** The SDK drives
  `onUpdate()` at 1 Hz already; forcing a second repaint exhausts the tile
  pipeline and the map silently paints its empty state over everything.
- **Connect IQ cannot receive binary HTTP responses.** JSON, text/plain and file
  types only. Chunks travel as base64.
- **Response ceiling is ~8–32 kB**, varying by device *and* paired phone, and
  decoding needs ~2× that in memory.
- **`Float` is 32-bit.** Coordinates must be `Double` — 32-bit degrees quantise
  to ~0.1 m and measured an 11 m segment 0.8% short.
- **The watchdog kills long callbacks.** Measure with `PerfTests`; there is a
  1000 ms regression guard on the route build. Douglas-Peucker on device cost
  5270 ms and caused a crash that looked like it came from the climb profile.
- **`Test.assertEqual*` cannot take null.** A literal null is a compile error; a
  nullable-typed value compiles then crashes. Use `Test.assert(x == null)`.
- Monkey C has **no `interface` keyword**, and **no `private` on module-level
  functions**.
- **`format("%d")` truncates, it does not round.** 152.4 m is 500.00 ft and
  printed itself as "499 ft" -- an error always in the same direction, which is
  the kind riders learn to distrust. `Units` rounds, and picks the unit from the
  rounded value so number and unit cannot disagree at a crossover.
- **There is no map zoom API.** Nothing in the 9.2.0 API matches `zoom`. Zoom is
  the size of the rectangle passed to `setMapVisibleArea`, and the cost of
  changing it is tile rasterisation, not arithmetic.
- Measure font metrics at runtime. `FONT_NUMBER_THAI_HOT` reports 209 px on a
  454 px screen while its glyphs occupy ~88 px.

## Environment gotchas

- **`./dev.sh` is the only sane entry point.** It resolves the SDK from
  `current-sdk.cfg` and restarts the simulator every run — the simulator
  degrades after repeated loads and starts rendering nothing, silently.
- Do **not** install the Homebrew `connectiq` cask; it breaks the simulator.
- `pgrep -f simulator` matches unrelated host processes. Match the full path.
- **Sideloading:** quit Garmin Express (it holds the USB interface), then use
  **OpenMTP** to drag the `.prg` into `Garmin/Apps`. `libmtp`'s CLI can read
  files and logs but cannot write into a subfolder.
- **Screenshot the simulator window, never the display.** Full-screen capture
  takes in whatever else is open. Get the window id and capture only it:

  ```
  swift tools/simulator-window-id.swift     # filters CGWindowList for the sim
  screencapture -x -o -l <id> out.png
  ```

  Needs Screen Recording permission for the terminal, which is granted.
- **`edge-ride-app/source/Config.mc` holds the proxy URL and token** and is
  marked `skip-worktree`, so local edits stay local. Sideloaded apps do not get
  settings through Garmin Connect Mobile, which is why the config is compiled in.

## Layout of the ride screen

```
 6px   radar ribbon    green clear / amber approaching / red closing / grey no sensor
52px   turn banner     arrow + distance + street, hidden beyond 500 m
174px  map             cartography, route line, position
                       climb strip overlays the lower 44px when climbing
90px   metric strip    REMAINING/total · HEART · SPEED
                       ARRIVE · 24h TIME · GEAR
```

## Two tracks

They meet at one interface, `Core.RideState` (see `docs/core-api.md`).

- **core** — `edge-ride-app/source/core/`. UI-free, unit tested.
- **ui** — `edge-ride-app/source/ui/`. Rendering only; never computes ride state.

Backend agents have been given `source/core/**` and `source/tests/**` exclusively
while UI work proceeded in parallel. That boundary has held.

## Open work

Tracked in Linear under **Garmin Ride App**, which is a personal task list --
edit it freely. 17 of 26 issues closed. Open, roughly in the order that matters:

- **KEV-47** field test -- *in progress*, bench work done, nothing ridden
- **KEV-39** recording lifecycle -- *in progress*: built, never exercised
- **KEV-53** buttons -- *in progress*: implemented in `799015c`, unverified on
  hardware. Three specific checks are listed in its comment.
- **KEV-49** alert vibration, and radar tones that track threat level. Split out
  of KEV-44, which shipped tones only. Vibration matters most: every alert is
  audible-only, and the moment each exists for is the moment audio is worst.
- **KEV-54** on-device settings, since a sideloaded app never sees Connect
  Mobile's
- **KEV-55** every ride records as gravel, road rides included. Wants a
  road/gravel setting with an override at start -- the sport is fixed when the
  session is created and cannot be corrected mid-ride.
- **KEV-56** map zoom, manual on up/down and automatic with speed. There is no
  zoom API at all; zoom is the size of the rectangle given to
  `setMapVisibleArea`. Cheap to compute, expensive to *render* -- the design
  constraint is how rarely the visible area may change.
- **KEV-46** Venu 4 watch face -- paused, see `venu-watchface/README.md`
- **KEV-57** someday: publish to the Connect IQ Store. Deliberately not
  scheduled. Four sub-issues; the first (KEV-58, asking RideWithGPS whether a
  distributed app is even allowed) gates the rest.

## Known rough edges

- With the demo off and no proxy configured, the ride screen is mostly dashes
  until a route loads. That is the intended reading now — a dash is honest —
  but it does mean a first run against a broken proxy looks empty rather than
  broken. The status pill is the only thing that says which.
- The Venu 4 face's current layout has never been seen, and its ambient mode has
  never been viewed at all.
- No settings UI on device. If a second rider wants a different layout, the
  options are a separate build or an on-device settings menu.
