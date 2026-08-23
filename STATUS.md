# Status

Last updated 2026-08-22. Read this first when picking the project back up.

## Immediate next action

**A build is staged at `~/Desktop/CleanView.prg` and has not been tested on the
device.** It fixes the watchdog crash that killed the app when loading a long
route. Drag it into `Garmin/Apps` with OpenMTP (Garmin Express must be quit
first) and load the 102 km metric century.

Expected: `ROUTE 1/3` → `2/3` → `3/3` → `BUILDING ROUTE` → the real route line,
`REMAINING / 101.7`, and a live turn banner with street names.

If it crashes, pull the log — it names the exact file and line:

```
/opt/homebrew/bin/mtp-getfile <id> /tmp/ciq.log     # id from mtp-files | grep CIQ_LOG
```

## What works

Verified on the physical Edge 540 unless noted.

- **Map** — Garmin cartography renders on device. This was the biggest risk of
  the device-app architecture and it is retired.
- Route polyline, metric strip, climb strip, radar ribbon, recording state.
- **Route ingestion end to end**: Cloudflare Worker → RideWithGPS → simplified,
  turn-mapped, base64 chunks → device decode. Verified against a live account;
  a decoded chunk checks out as correct coordinates.
- 83 device tests, 23 proxy tests, all passing.

## What is built but unproven

- Loading a **long** route on device (the staged build).
- Turn banner driven by real cues.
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

Tracked in Linear under **Garmin Ride App**. 15 of 19 issues closed. Remaining:

- **KEV-47** field test on the physical device (partly done)
- **KEV-44** off-course and climb alerts (gear and radar tones are done)
- **KEV-46** Venu 4 watch face — paused, see `venu-watchface/README.md`
- **KEV-39** recording lifecycle — built, never exercised on a real ride

## Known rough edges

- Demo scaffolding is extensive: fake radar, gear, heart rate, speed, a
  synthetic rider, and core's own demo stand-ins. It is what let the UI be built
  without a backend, but **almost nothing on screen is real data until a route
  loads**. Worth collapsing behind one explicit flag before it misleads someone.
- The Venu 4 face's current layout has never been seen, and its ambient mode has
  never been viewed at all.
- No settings UI on device. If a second rider wants a different layout, the
  options are a separate build or an on-device settings menu.
