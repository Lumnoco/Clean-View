# Status

This is a personal project, built for one rider on one Garmin Edge 540. Almost
everything here has been verified in the simulator, and very little on a moving
bike. This file says which is which.

## Where it stands

The first field test (two rides, 2026-08-24) found two crashes. Both are fixed
and covered by tests that fail without the fix, but **neither fix has been
ridden yet**:

- **Saving or discarding a ride crashed on the next tick.** Telemetry kept
  writing to its `FitContributor` fields after the session had closed, which
  raises `Error: Invalid Value`. The FIT files themselves were saved intact.
- **Routes stuck on `BUILDING ROUTE`.** A refactor deleted the one call in
  `RideApp.onTick` that applies a downloaded route.

What the next ride needs to prove, in order: a ride saves (wait a full minute
after pressing save), a route reaches the map, and a ride can be discarded.

## What works

Verified on the physical Edge 540 unless noted.

- **Map**: Garmin cartography renders on the device. This was the biggest risk
  of the device-app architecture, and it is retired.
- **A real 102 km route loads on the device**: downloaded in chunks, decoded,
  built and rendered, with the cue sheet driving the turn banner.
- **Route ingestion end to end**: Worker → RideWithGPS → simplified,
  turn-mapped base64 chunks → device decode, verified against a live account.
- **The wire format is pinned from both ends** by one shared literal. The proxy
  asserts that the encoder emits it, and the device asserts that it decodes to
  the same coordinates.
- **Units follow the device** and round rather than truncate.
- **Rides record as road cycling**, and heart-rate zones come out right on real
  hardware.
- **The Varia radar reports** into the ride telemetry.
- **Telemetry**: five channels a second go into the FIT as developer fields
  (`off_course_m`, `gps_quality`, `radar_threat`, `hr_zone`, `core_ms`), plus
  session totals and an event timeline in `CIQ_LOG`.
- **One demo flag.** `DemoRide.enabled()` arms every piece of fake data, and
  nothing else does. It is off by default and shows a DEMO pill while on.

Reading the FIT: `radar_threat` is **255** when the radar is silent, not 0,
because "said nothing" is not "the road is clear". `off_course_m` is **-1** for
unknown, and `next_turn_m` is **65535** when no cue is pending.

## Built but unproven

Each of these is a question that only a moving bike answers.

- Anything in motion: GPS quality, off-course behaviour, the turn banner at a
  real junction, and a there-and-back route (the matcher must not lock onto the
  far leg at the start).
- Every alert as a *sound*. The decisions are tested. Whether a tone is audible
  over wind at 40 km/h is not.
- **The route cache.** A finished download is saved to `Application.Storage`
  and replayed at the next start with no network (the trailhead case). It has
  been replayed in the simulator. Whether a 102 km route fits in the device's
  store, and whether replaying it stays under the watchdog, is still open.
- **`locate()` off course**: 5.7 ms per call in the simulator, but it has never
  run on the Edge with a route loaded.
- Every button; SRAM AXS gear index with the real groupset.
- FIT save → Garmin Connect → Strava, including whether the developer fields
  survive the sync.
- Battery drain over a multi-hour ride.

## Architecture, in one paragraph

A Connect IQ **device app**, not a data field: data fields cannot render
cartography, as a controlled experiment showed (see `ARCHITECTURE.md`). It
replaces the native ride, so recording, alerts and the climb tool are ours.
Rerouting is impossible, because no routing engine is exposed, and that was
accepted on purpose: off-course detection plus a line back, on a real map.
Routes and the cue sheet come from RideWithGPS through a Cloudflare Worker,
because the Garmin SDK exposes no turn manoeuvre types at all.

## Hard-won constraints: do not relearn these

- **`./dev.sh build app edge540` does not compile the tests.** A deliberately
  broken `(:test)` function still reports BUILD SUCCESSFUL. The check that does
  compile them needs no simulator:

  ```
  monkeyc -o bin/verify.prg -f monkey.jungle -y ../developer_key.der \
          -d edge540 --unit-test        # from edge-ride-app/
  ```

- **The Edge cannot vibrate, and the device settings lie about it.** On the
  `edge540` profile, `Attention has :vibrate` is false, and *no* Edge device in
  the SDK exposes `VibeProfile`, while every watch does. Yet `monkeyc` compiles
  `Attention.vibrate(...)` for edge540 without complaint, and
  `DeviceSettings.vibrateOn` reads **true**. Only the runtime `has` check tells
  the truth. Sound and the backlight are the only alert channels, which is why
  the visual off-course band matters so much.
- **Custom tone patterns do work on the Edge.** `Attention.playTone({:toneProfile
  => [...]})` plays, so urgency can be carried by rhythm and pitch.
- **`RideApp.onTick` is not covered by any test.** It is an `AppBase` driven by
  a `Timer` with no seam, so the per-tick wiring is guaranteed by reading alone.
  Losing one line there cost the field test its route while every test passed.
  **Diff `onTick` deliberately after touching it.**
- **Do not remove scaffolding by slicing between markers.** That is how the line
  above was lost. Delete by exact string, and read the diff before committing.
- **`try`/`catch` does not make a call safe.** Monkey C distinguishes
  `Exception` from `Error`, and a bare `catch (e)` catches only the first.
  `setData` on a dead `FitContributor.Field` raises an Error that goes straight
  through. **The only reliable guard is not making the call**: check the
  precondition rather than catching the consequence.
- **Never call `WatchUi.requestUpdate()` on a MapView.** The SDK already drives
  `onUpdate()` at 1 Hz. A second repaint exhausts the tile pipeline, and the map
  silently paints its empty state over everything.
- **Connect IQ cannot receive binary HTTP responses**, only JSON, text/plain and
  file types. Chunks travel as base64.
- **The response ceiling is ~8–32 kB**, varying by device *and* paired phone,
  and decoding needs ~2× that in memory.
- **`Float` is 32-bit.** Coordinates must be `Double`: 32-bit degrees quantise
  to ~0.1 m and measured an 11 m segment 0.8% short.
- **The watchdog kills long callbacks.** Measure with `PerfTests`, which has a
  1000 ms regression guard on the route build. Douglas-Peucker on the device
  took 5270 ms and caused a crash that looked like it came from the climb
  profile.
- **`Test.assertEqual*` cannot take null.** A literal null is a compile error,
  and a nullable-typed value compiles, then crashes. Use
  `Test.assert(x == null)`.
- Monkey C has **no `interface` keyword**, and **no `private` on module-level
  functions**.
- **`format("%d")` truncates; it does not round.** 152.4 m is 500.00 ft and
  printed as "499 ft". `Units` rounds, and picks the unit from the rounded value
  so the number and unit cannot disagree at a crossover.
- **There is no map zoom API.** Zoom is the size of the rectangle passed to
  `setMapVisibleArea`, and the cost of changing it is tile rasterisation.
- **Measure font metrics at runtime.** `FONT_NUMBER_THAI_HOT` reports 209 px on
  a 454 px screen, while its glyphs occupy ~88 px.

## Environment gotchas

- **`./dev.sh` is the only sane entry point.** It resolves the SDK from
  `current-sdk.cfg` and restarts the simulator on every run, because the
  simulator degrades after repeated loads and starts rendering nothing,
  silently.
- Do **not** install the Homebrew `connectiq` cask; it breaks the simulator.
- `pgrep -f simulator` matches unrelated host processes. Match the full path.
- **Sideloading:** quit Garmin Express first (it holds the USB interface), then
  drag the `.prg` into `Garmin/Apps` with **OpenMTP**. `libmtp`'s CLI can read
  files but cannot write into a subfolder.
- **Pulling logs and rides over MTP** works without Garmin Express:
  `mtp-files` to list, `mtp-getfile <id> <path>` to fetch. `CIQ_LOG.BAK` holds
  the most recent crash with an exact file and line, and rides are under
  `GARMIN/Activity/`. `fitparse` reads the developer fields.
- **A test can get a real `Dc`.**
  `Graphics.createBufferedBitmap({...}).get().getDc()` works in the simulator
  with real device font metrics, so anything the app draws can be measured in a
  test. `TextFitTests` does this.
- **`edge-ride-app/source/Config.mc` holds the proxy URL and token.** Keep it
  `skip-worktree` and install the pre-commit hook (`git config core.hooksPath
  tools`) so a real token is never committed. See `CONTRIBUTING.md`.

## Layout of the ride screen

```
 12px  radar band      reserved always; fill grows inside it, so nothing below
                       ever shifts. 4px solid clear / outlined 8px approaching /
                       outlined 12px closing / broken dashes = no sensor
 52px  direction band  present whenever a route is loaded, absent when not.
                       Quiet ink-on-paper far out, inverted inside 500 m.
                       NEXT TURN · arrow · distance · street (clipped) · THEN
142px  map             cartography, route line (purple), position
                       climb strip overlays the lower 44px when climbing
116px  metric strip    SPEED hero + unit    |  HEART · Zn + zone bar
                       DISTANCE ridden/total|  GEAR
                       ----------------------------------------
                       TO GO · ARRIVE · clock, dropping words to fit
```

Tier ramp, measured from `Devices/edge540/simulator.json`: hero
`FONT_NUMBER_THAI_HOT` 26.50, monitoring `FONT_NUMBER_MILD` 13.90, reference
`FONT_MEDIUM` 8.54, labels `FONT_XTINY` 4.88. **Nothing a rider reads as a
value goes in the label tier.**

Every offset in the strip was tuned against a rendered screenshot, not
computed. Do not try to re-derive them from font metrics: that is what produced
the collisions.

## Known rough edges

- With the demo off and no proxy configured, the ride screen is mostly dashes
  until a route loads. A first run against a broken proxy looks empty rather
  than broken. The status pill is the only thing that says which.
- The map never moves to the route. `setMapVisibleArea` is called once, in the
  `RideView` constructor, with a hard-coded box, and the map then follows the
  rider. Load a route you are not standing on and you see an empty map.
- An unexplained crash on route load was seen once and never reproduced. If it
  happens again, pull `CIQ_LOG.BAK` before touching anything.
- The Venu 4 watch face's current layout has never been seen on a screen.
- There is no settings UI on the device. The config is compiled in, because
  sideloaded apps do not get settings through Garmin Connect Mobile.
- Publishing to the Connect IQ Store is not a goal. Where a store requirement
  and a personal-use requirement disagree, personal use wins. For example, the
  layout is tuned to the Edge 540's 246×322 panel.
