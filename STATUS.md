# Status

Last updated 2026-08-22. Read this first when picking the project back up.

## Immediate next action

**Ride it.** Everything works at the bench; nothing has been tested in motion.

Do a short there-and-back first and confirm the FIT saves, reaches Garmin
Connect and forwards to Strava, *before* trusting it with a ride you care about.
The recording lifecycle has never recorded a real ride.

Then watch for, in rough order of how likely they are to disappoint:

- GPS quality against the route line, and whether off-course fires sensibly.
  Deliberately ride off the route to hear it: TONE_ALARM, then again each time
  the error doubles, then TONE_START when you are back. The pill on the map
  says how far off and which way the route lies.
- The turn banner at an actual junction — is 500 m the right lead, is the arrow
  readable at speed
- Whether the climb tones land where you would want them: one before the climb
  at the "warn before a climb" distance, one at the summit
- Varia radar with the real sensor; SRAM AXS gear index with the real groupset
- Battery drain over hours, since map rendering is not free
- Whether the climb strip's segmentation matches what the road actually does

If it crashes, pull the log — it names the exact file and line:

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
- 102 device tests, 23 proxy tests, all passing.

## What is built but unproven

Everything remaining is a question only a moving bike answers.

- Anything in motion: GPS quality, off-course behaviour, the turn banner at a
  real junction.
- Every alert as a *sound*. The decisions are tested; which tone comes out, and
  whether it is audible over wind at 40 km/h, is not.
- The pill stack's layout on a real screen: the off-course and DEMO pills have
  never been seen, only compiled.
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

Tracked in Linear under **Garmin Ride App**. 17 of 20 issues closed. Remaining:

- **KEV-47** field test on the physical device — *in progress*, bench work done
- **KEV-39** recording lifecycle — *in progress*: built, never exercised on a
  real ride
- **KEV-49** alert vibration, and radar tones that track threat level. Split out
  of KEV-44, which shipped tones only. Vibration is the one that matters before
  a long ride: every alert is audible-only today, and the moment each exists for
  is the moment audio is worst.
- **KEV-46** Venu 4 watch face — paused, see `venu-watchface/README.md`

## Known rough edges

- With the demo off and no proxy configured, the ride screen is mostly dashes
  until a route loads. That is the intended reading now — a dash is honest —
  but it does mean a first run against a broken proxy looks empty rather than
  broken. The status pill is the only thing that says which.
- The Venu 4 face's current layout has never been seen, and its ambient mode has
  never been viewed at all.
- No settings UI on device. If a second rider wants a different layout, the
  options are a separate build or an on-device settings menu.
