# Status

Last updated 2026-08-24. Read this first when picking the project back up.

**Branch: `review-fixes-pre-ride`.** Not merged to `main`. 234 device tests and
75 proxy tests pass.

## Immediate next action

### Ride it again. That is the only thing that moves this forward now.

**The first field test happened on 2026-08-24.** Both rides crashed on save,
and no route could be loaded. Both causes are found, fixed and covered by
tests that fail without the fix -- and **neither fix has been on a bike**.

**The rides were not lost.** `save()` writes the FIT before the crashing tick;
both are on the device (9.12 km and 16.27 km) and carry full telemetry. An
earlier note here said they were lost; that was wrong.

What the two crashes were:

- **Save and discard both crashed** (KEV-102, KEV-101). Telemetry kept its
  `FitContributor` fields after the session closed, and the tick a second later
  wrote into them: `Error: Invalid Value` from `RideLog._set`. Fixed in
  `7a8f0d0` and `547e2e1`.
- **The route stuck on `BUILDING ROUTE`** (KEV-103). `RideApp.onTick` is the
  only caller of `RouteLoader.applyPending()` and that call had been deleted, so
  every download was stashed for a tick that never came. Fixed in `db51ace`.

### The three things to prove on the next ride, in order

1. **Save a ride.** Press save, then wait a full minute without touching
   anything -- the crash fired on the *next tick*, not on the press.
2. **Load a route.** It should reach the map, not stop at `BUILDING ROUTE`.
3. **Discard a ride**, once you have a saved one you do not mind keeping.

Then pull both logs. `CIQ_LOG.BAK` over MTP gave an exact file and line within
minutes last time, and the FIT carries the telemetry (see below).

### Things built since that ride and never seen on a screen

Screen capture worked for part of one session and has refused since, so these
merged on a compile and a review. **Two of the last three UI changes checked
this way turned out to have defects only a screen could show.** Assume these do
too:

- the ride menu's **Sport** item (KEV-55) -- should read `Road`, flip to
  `Gravel` in place, and vanish once a ride is recording;
- the **status pill colours** (KEV-90) -- progress blue, ready green, failure
  red. Dark green on paper at pill size is the one to doubt;
- the **RoutePicker subtitle** (KEV-79), now using `Units` rather than its own
  arithmetic, and route names now clipped with an ellipsis rather than by the
  SDK at the pixel edge (KEV-107);
- **HEART and GEAR** reading from core rather than the SDK (KEV-73).

Do a short there-and-back first and confirm the FIT saves, reaches Garmin
Connect and forwards to Strava, *before* trusting it with a ride you care about.

**Pull both logs afterwards** (KEV-100). This build records telemetry: five
channels a second into the FIT itself -- `off_course_m`, `gps_quality`,
`radar_threat`, `hr_zone`, `core_ms` -- plus session totals for alerts, chunk
retries and worst threat, and an event timeline in `CIQ_LOG`. That is what
turns "the banner felt late" into a distance and a timestamp.

Two conventions when reading it: `radar_threat` is **255** when the radar is
silent, not 0, because "said nothing" is not "the road is clear"; and
`off_course_m` is **-1** for unknown. `core_ms` is the whole core update, not
`locate()` alone.

Export the FIT from Garmin Connect and check the developer fields survived the
sync -- that is the one part of this nobody has been able to verify. If they
are missing, `CIQ_LOG` will say `fit fields unavailable` and why.

**Confirm the right build before setting off:** the metric strip is a 2x2 grid
-- speed and heart on top, distance and gear below -- over one thin rail
carrying the times, with `0.0 MPH` reading as a number and its unit alongside.
Anything showing three columns of numbers is an old build.

**The proxy is deployed** (2026-08-23, version `2af3ea87`). All four Worker
changes are live -- cue-frame correction (KEV-63), 400-point chunks (KEV-71),
route caching (KEV-70), the course-point ordering fix (KEV-78) -- and three of
them were measured against the live Worker and a real RideWithGPS account:

- a chunk is **exactly 400 points, 4000 bytes, 5336 base64 characters**, which
  is the number `docs/wire-format.md` reasons for and comfortably under the
  8 kB floor of the response ceiling;
- `meta` cold 148 ms, warm 51 ms, so the prepared route is being cached rather
  than re-fetched and re-simplified per request;
- on a 44 km route the last cue sits at 44,215 m against a total of 44,234 m --
  cues are inside our own distance frame, not RideWithGPS's longer one.

KEV-78 is live but **not** verified in production: proving it needs a route
containing a non-navigational course point whose type contains "right".

## What happened in the 2026-08-23 session

A principal-engineering review and a UI/UX design review produced 34 issues
(KEV-62 to KEV-95). Most of the design set and a good part of the engineering
set is now built. Three revisions of mockups are in an artifact; the design
decisions that came out of them are recorded on the issues, not in the mockups.

**Seen rendering in the simulator** (this is new -- the strip had never been on
a screen before this session):

- The 2x2 metric strip with the real tier ramp: hero at `FONT_NUMBER_THAI_HOT`,
  3.1x to the reference tier. It was 1.18x.
- Distance always means *ridden*; a loaded route adds `/ total` beside it. It
  used to mean remaining-with-a-route and ridden-without, in the same slot.
- Heart rate as a number with a Garmin-coloured zone bar **beside** it.
- The direction band, present whenever a route is loaded, quiet far out and
  inverted inside 500 m, carrying the turn after next.
- The route picker no longer ambushes the launch: `ROUTES READY` on the pill,
  and "Load route" in the ride menu.

**Three things found by rendering it that the arithmetic had missed**, all
fixed: a 26.5 px hero and a label row do not both fit (the unit moved beside
the number), `TEXT_JUSTIFY_VCENTER` centres the text *box* so measured gaps
render as collisions, and the rail did not fit at 246 px and was silently
clipping the clock.

## What the 2026-08-24 screenshot pass found

Three of the four never-rendered changes were fine on a screen. The pass paid
for itself anyway, which is the argument for doing it every time:

- **KEV-105, fixed.** With a route loaded and no fix yet the band drew
  `NEXT TURN -- Wall Street`: no arrow, no distance, a confident street name.
  `CueSheet.nextName()` guarded on `_idx` alone while its two siblings also
  guarded on `_travelled`. Fixed and confirmed on a screen.
- **KEV-107, fixed.** `Menu2` clipped a long route name mid-word at the pixel
  edge with nothing to say it continued. Names now go through `TextFit`.
- **KEV-106, measured and closed.** The picker says 10.6 MI for a route the
  ride screen calls 10.5, because three totals describe one route: RideWithGPS's
  original track, the proxy's simplified sum (**the frame every cue distance
  lives in**), and the device's own sum. All three are now logged at load, and
  a real download settled it: **proxy and device agree to 0.25 m over 48.8 km**,
  so turn distances and rider progress are on the same ruler. The picker keeps
  RideWithGPS's number deliberately -- it is the one the rider knows from their
  own route library, and the 0.27% gap is simplification, not error.

Also confirmed on that pass: the **AUTO PAUSE pill renders**, having been
unreachable code until this build, and a whole route **replayed out of a real
`Application.Storage`** (KEV-68) -- `CACHED ROUTE` on the pill, 10.5 mi of
route, with no network. The device questions (does 102 km fit, does replaying
~30 chunks stay under the watchdog) are still open.

## Left open, deliberately, with reasons

- **KEV-95 -- an unexplained crash on route load.** Seen once, not reproduced,
  no trace captured. `RideView._fit` was the prime suspect and has been
  hardened, but that is a plausible fix, not a confirmed one. **If it happens
  again, capture the trace before touching anything** (see below).
- **KEV-73/74 were not done**, but there *is* something to start from. The
  agent hit the spend limit before committing; its uncommitted work was
  recovered onto `wip/kev-73-74-gear-hr-in-ridestate` (see below). This file
  previously said "nothing to salvage", which was wrong.
- **Heart-rate zones on real hardware** (KEV-99, closed). The simulator's
  cycling profile returns an incoherent array -- `[128, 153, 179, 204, 230, 185]`,
  bounds above its own max -- so the app now falls back to the generic zones and
  reads `Z4` at 148. If a real Edge returns a sane cycling array the fallback
  never fires; worth one glance on the ride.

## Things to check on the first ride, roughly by likelihood of disappointing

- The buttons. START starts and stops, LAP adds a lap, back with a ride open
  offers to save. Confirm START does not double-toggle.
- **The AUTO PAUSE pill, which has never been visible.** `isRecording()`
  returned true while auto-paused, and `RideView` only draws the pill when
  `!isRecording()`, so that branch was unreachable code. Now fixed, so the pill
  appears for the first time.
- GPS quality against the route line, and off-course behaviour. Ride off route
  deliberately: TONE_ALARM, again each time the error doubles, TONE_START when
  back on. Then ride off-route into tree cover -- the "back on course" chime
  must **not** play (KEV-65).
- A there-and-back specifically, watching the first fix: the old code could
  match the far leg and report the route complete at the start line (KEV-62).
- The turn banner at a real junction -- is 500 m the right lead, is the arrow
  readable at speed, does the turn-after-next line help or clutter.
- The climb tones; Varia radar with the real sensor; SRAM AXS with the real
  groupset. **New in KEV-49: a car closing fast should now make a fast rising
  triple beep, and only a *fast* one -- ordinary traffic stays silent by
  design.** Nothing has ever driven this path from a real sensor.
- Battery over hours, since map rendering is not free.

If it crashes, pull the log -- it names the exact file and line:

```
/opt/homebrew/bin/mtp-getfile <id> /tmp/ciq.log     # id from mtp-files | grep CIQ_LOG
```

## Rendered for the first time on 2026-08-23

Every one of these had been built, reviewed and merged without anyone seeing
it. Two of the four carried defects that only a screen could show, which is the
argument for this section existing.

- **The off-course band** (KEV-80). Two defects found: the bearing dart had its
  barbs at 0.98x the tip's length and read as a trefoil pointing nowhere, and it
  clipped the screen edge at north-easterly bearings.
- **The heart-rate zone bar** (KEV-99). Found drawn across the digits of a
  three-digit heart rate.
- **The ringed `?`** for an unreadable manoeuvre (KEV-84). Correct as drawn --
  but unreachable end to end until the proxy learned to send `TURN_UNKNOWN`
  instead of a confident go-straight.
- **All four radar ribbon states** (KEV-86), including the per-target marks and
  the no-sensor dashes, neither of which had ever executed. The greyscale test
  the issue asked for passes: clear is an unbroken bar, no sensor is broken
  dashes, distinguishable with no colour at all.

**The demo can now reach every one of these states**, which is the durable half
of the work: `DemoRide.RadarWalk` drives real radar ingestion, and the demo no
longer paints a threat level over the ribbon.

## What the first ride actually proved (2026-08-24)

The telemetry (KEV-100) worked, so the "failed" field test produced real data.
Both FITs carry all developer fields. Read them with `fitparse`; the two rides
are on the device as `2026-08-24-06-51-27.fit` and `2026-08-24-07-25-34.fit`.

Settled on hardware, not in a simulator:

- **Rides record as road, not gravel** (KEV-55). `sub_sport = road` in both.
- **Heart-rate zones are right** (KEV-99). `hr_zone` spanned Z1-Z4 with a
  sensible distribution, so the real cycling zone array is coherent and the
  generic-zone fallback never fired.
- **The Varia reported for the first time ever.** `radar_threat` showed clear
  2094, approaching 638, **fast 8** on the longer ride; worst threat 2.
- `chunk_retries = 0` both rides -- the download needed no retries.

Conventions when reading the FIT: `radar_threat` is **255** when the radar is
silent, not 0, because "said nothing" is not "road is clear"; `off_course_m` is
**-1** for unknown; `next_turn_m` is **65535** when no cue is pending.

**`core_ms` does not answer KEV-67.** No route was loaded on either ride, so
`locate()` never ran -- 1 ms is the cost of a tick with *no route*. The
expensive path is still unmeasured on hardware.

## What works

Verified on the physical Edge 540 unless noted.

- **Map** — Garmin cartography renders on device. The biggest risk of the
  device-app architecture, retired.
- **A real 102 km route loads on device**: downloaded in chunks, decoded, built
  and rendered, with the cue sheet driving the turn banner.
- **Units follow the device**, rounding rather than truncating.
- **One demo flag.** `DemoRide.enabled()` arms every piece of fake data and
  nothing else does; off by default, DEMO pill while on. Setting `ENABLED = true`
  locally is the only way to see the sensor-dependent paths in the simulator.
- **Route ingestion end to end**: Worker → RideWithGPS → simplified, turn-mapped,
  base64 chunks → device decode, verified against a live account.
- **The wire format is now pinned from both ends** by one shared literal: the
  proxy asserts it is what the encoder emits, the device asserts it decodes to
  the same coordinates. A byte-order regression on either side used to pass both
  suites.

## What is built but unproven

Everything here is a question only a moving bike answers.

- Anything in motion: GPS quality, off-course behaviour, the banner at a real
  junction.
- Every alert as a *sound*. The decisions are tested; whether a tone is audible
  over wind at 40 km/h is not. **Every alert is audible-only and always will
  be** -- the Edge has no vibration motor (see the constraints above). A car
  closing fast now has its own tone (KEV-49); whether its rhythm reads as
  different from the off-course tone at speed is a question for the road.
- **The route cache (KEV-68).** A completed download is now written to
  `Application.Storage` as its base64 chunks and replayed on the next start with
  no network and no proxy configured — the trailhead case, which the docs
  claimed for months and the code never did. Unit tests cover the save/replay
  logic against a fake store; **nothing has yet round-tripped through a real
  `Application.Storage`, on the simulator or on device.** The two questions a
  bike answers: does a 102 km route actually fit in the store, and does
  replaying ~30 chunks at 50 ms each stay under the watchdog on real hardware.
- **`locate()` off course (KEV-67), now 5.7 ms/call** in the simulator, down
  from 67.1 and then 30.4. The full scan no longer reruns every tick: it fires
  when the local match gets 1.5x worse than its best since the last scan, and
  once every ten off-course updates as the safety net. Every number is host
  timing -- no ride has loaded a route yet, so `locate()` has never run on the
  Edge at all. `core_ms` on a ride that goes off a loaded route is what settles
  it.
- The off-course band as a *sound* and on a real ride. It renders correctly
  (KEV-80) but has never been triggered by an actual departure from a route.
- Every button.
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

- **`./dev.sh build app edge540` does not compile the tests.** Proven: a
  deliberately broken `(:test)` function still reports BUILD SUCCESSFUL. So
  "it builds" says nothing about test code. The check that does compile them
  needs no simulator:

  ```
  monkeyc -o bin/verify.prg -f monkey.jungle -y ../developer_key.der \
          -d edge540 --unit-test        # from edge-ride-app/
  ```

  This matters when several agents are working at once, because
  `./dev.sh test app` kills and restarts the single shared simulator and they
  will fight over it.

- **The Edge cannot vibrate, and the device settings lie about it.** Measured
  on the `edge540` profile: `Attention has :vibrate` is false, and *no* Edge
  device in the SDK exposes `VibeProfile` while every watch does. Two traps:
  `monkeyc` compiles `Attention.vibrate(...)` for edge540 with no complaint, and
  `DeviceSettings.vibrateOn` reads **true**. Only the runtime `has` check tells
  the truth. Sound and the backlight are the only alert channels this hardware
  has -- which is why the *visual* channel (KEV-80) matters so much.
- **Custom tone patterns do work on the Edge.** `Attention.playTone({:toneProfile
  => [...]})` plays, so urgency can be carried by rhythm and pitch. `Alerts`
  uses three: two slow falling pulses off course, three when it worsens, a fast
  rising triple for a vehicle closing. Distinguishable in principle; nobody has
  heard them at 40 km/h.

- **`RideApp.onTick` is not covered by any test, and a deleted line there is
  invisible.** It is an `AppBase` driven by a `Timer` with no seam, so the whole
  per-tick wiring -- applying a downloaded route, feeding core, the recorder,
  alerts and telemetry -- is guaranteed by reading alone. Losing one line cost
  the field test its route (KEV-103) while 203 tests passed. **Diff `onTick`
  deliberately after touching it.**
- **Do not remove scaffolding by slicing between markers.** That is how the line
  above was lost: the slice took whatever a later edit had put between them.
  Delete by exact string, and read the diff before committing.
- **`try`/`catch` does not make a call safe.** Monkey C distinguishes
  `Exception` from `Error`, and a bare `catch (e)` catches only the first.
  `setData` on a dead `FitContributor.Field` raises **Error: Invalid Value**,
  which sailed straight through the `try/catch` written specifically to contain
  it and took two rides with it (KEV-102). Anywhere the code says "wrapped, so
  it can never hurt the ride", that claim is only true for Exceptions. **The
  only reliable guard is not making the call** -- check the precondition rather
  than catching the consequence.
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

## The build on the Desktop

`~/Desktop/GarminRide-edge540-<date>-<sha>.prg` is built from the branch tip
with the demo off and the proxy config compiled in. Rebuild after any change:

```
./dev.sh build app edge540      # then copy edge-ride-app/bin/app-edge540.prg
```

Sideload: quit Garmin Express first (it holds the USB interface), then drag the
`.prg` into `Garmin/Apps` with **OpenMTP**. `libmtp`'s CLI reads files and logs
but cannot write into a subfolder.

**Install the pre-commit hook in every clone:** `git config core.hooksPath tools`.
`Config.mc` is `skip-worktree`, but that bit is per-clone and not preserved by
git, so a fresh clone plus one `git add -A` would put a live proxy token in
history. `tools/pre-commit` refuses that.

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
computed. Do not try to re-derive them from font metrics -- that is what
produced the collisions.

## Two tracks

They meet at one interface, `Core.RideState` (see `docs/core-api.md`).

- **core** — `edge-ride-app/source/core/`. UI-free, unit tested.
- **ui** — `edge-ride-app/source/ui/`. Rendering only; never computes ride state.

Backend agents have been given `source/core/**` and `source/tests/**` exclusively
while UI work proceeded in parallel. That boundary has held.

## Open work

Tracked in Linear under **Garmin Ride App**, a personal task list -- edit it
freely. 58 of 72 issues closed. Open, roughly in the order that matters:

- **KEV-47** field test -- now gates almost everything, and three fixes are
  waiting on it (KEV-101, KEV-102, KEV-103 stay open until a ride proves them)
- **KEV-39** recording lifecycle, **KEV-53** buttons -- built, never exercised
- **KEV-96** the turn alert -- **built** (`955d651`), never heard. One tone at
  `bannerLeadAt`, two level notes at 2400 Hz. The field decides whether one
  tone is enough and whether 500 m is the right lead; `next_turn_m` in the FIT
  is recorded to argue with it.
- **KEV-100** telemetry -- working and proven on hardware; open only because
  `gps_quality` saturates and might be worth replacing with something that
  varies
- **KEV-67** the remaining `locate()` cost. **Measured on a 1135-point route:
  2.94 ms/call on course, 30.06 ms/call off.** The local search already does
  its job; what is left is structural -- the full scan reruns from scratch
  every tick even though the rider moved three metres. Changing *when* rescans
  happen touches the KEV-62 out-and-back guards, which is the risky part, and
  the numbers above are simulator numbers on a path no ride has yet exercised.
- **KEV-95** the unexplained route-load crash -- suspect (`TextFit.clip`) now
  under test with real cue names and ruled out; needs a recurrence with a trace
  or a deliberate decision to call it fixed
- **KEV-90** dead sensor cells -- gated on an unmeasured grace period; better
  answered by a ride with no strap than by argument
- **KEV-54** on-device settings; **KEV-56** map zoom
- **KEV-46** Venu 4 watch face -- paused

### Parked (2026-08-23)

**KEV-57 and all its sub-issues -- KEV-58, KEV-59, KEV-60, KEV-61 -- are parked
indefinitely at No priority.** Publishing to the Connect IQ Store is not a goal
for the foreseeable future. They are deferred rather than cancelled; the
analysis in them stands if it is ever picked up.

Two consequences worth having written down:

- **No email to RideWithGPS is needed.** KEV-58 only ever gated the publishing
  branch, so nothing is now waiting on it.
- **This app is a personal tool, and where a store requirement and a
  personal-use requirement disagree, personal use wins.** KEV-60 in particular
  -- a layout not nailed to 246x322 -- is now the *right* call rather than a
  debt: the strip offsets were tuned against rendered screenshots on this exact
  panel, and generalising would throw that away to serve hardware nobody rides.

KEV-59's **Worker half is built and merged** (`58e6649`) and stays: a request
may carry its own RideWithGPS credential and falls back to the compiled-in one,
with the route cache keyed per account. The sideloaded app is unaffected. Only
the device-side consent flow is parked, so the door is open at no ongoing cost
and nothing needs undoing.

### Recovered agent work, not yet applied

Two agents died on the account spend limit mid-task on 2026-08-23, and both had
uncommitted work in their worktrees. **"It committed nothing" is not the same as
"there is nothing there" -- check before deleting a worktree.**

- **`wip/kev-55-activity-type`** (`543adaa`) -- merged and finished (`c6cdba0`).
  It did not compile as recovered: `_subSport` was typed `Number` where
  `createSession()` wants `Activity.SubSport`. The branch can be deleted.
- **`wip/kev-99-hr-zone-probe`** (`4a0cc5b`) -- superseded. Its probe was run and
  its findings shipped in `7686546`; the branch can be deleted.

### Tooling learned on 2026-08-24, worth not rediscovering

- **A test can get a real `Dc`.** `Graphics.createBufferedBitmap({...}).get().getDc()`
  works in the simulator, with real device font metrics. Anything this app
  draws can be measured in a test -- `TextFitTests` does it. In a project whose
  last three defects were all visual, this is the most useful thing here.
- **The device log and the ride FITs can both be pulled over MTP** without
  Garmin Express: `mtp-files` to list, `mtp-getfile <id> <path>` to fetch.
  `CIQ_LOG.BAK` holds the most recent crash with an exact file and line.
  Activities are `GARMIN/Activity/YYYY-MM-DD-HH-MM-SS.fit`.
- **`fitparse` in a venv reads the developer fields.** That is how the ride
  data above was read.
- **Screen capture and Accessibility are unreliable in an agent session.**
  Capture worked briefly and then refused for the rest of the day, and
  Accessibility was never granted -- so no button can be pressed in the
  simulator. Consequence: **anything needing a button press (START, the ride
  menu) cannot be verified by an agent**, and unrendered UI piles up. Grant
  both before a session that expects to check the screen.

### Worktrees — cleaned up 2026-08-23

All seven `agent-*` worktrees are gone, audited by content rather than by
commit subject first. Two of them turned out to hold *uncommitted* work, which
is why "it committed nothing" is not the same as "there is nothing there":

- **`wip/kev-73-74-gear-hr-in-ridestate`** (`8b3424a`) — the KEV-73/74 attempt
  this file previously wrote off as "nothing to salvage". It was 375
  insertions across four files. Based on `3613a1c`, so it will not replay:
  KEV-49 changed the `updateFrom` signature and KEV-80/81/87 rebuilt the view.
  Re-apply the intent, do not merge the diff.
- **`wip/kev-67-projected-frame-helpers`** (`1fa1d78`) — a redundant second take
  on the cosine removal, kept only for its projected-frame helpers.

Both are pushed. `ui-ride-screen` (branch `route-ingestion`) was left alone: its
content is merged, but it was not agent-created.

**The lesson worth keeping:** a stale worktree handed an agent a base 33 commits
old today, and its work would have silently reverted the metric-strip rebuild
had it been merged unread. Check `git merge-base --is-ancestor` before trusting
any branch an agent hands back.

## Known rough edges

- With the demo off and no proxy configured, the ride screen is mostly dashes
  until a route loads. That is the intended reading -- a dash is honest -- but a
  first run against a broken proxy looks empty rather than broken. The status
  pill is the only thing that says which, and `NO ROUTE PROXY` and
  `LOADING ROUTES` are still styled identically (KEV-90).
- The map never moves to the route. `setMapVisibleArea` is called once in the
  `RideView` constructor with a hard-coded Olathe box and never again; the map
  follows the *rider*. On a real ride you start at the trailhead so it does not
  show, but load a route you are not standing on and you see empty map. Not
  filed -- it is the overview half of KEV-56.
- The Venu 4 face's current layout has never been seen, and its ambient mode has
  never been viewed at all.
- No settings UI on device. If a second rider wants a different layout, the
  options are a separate build or an on-device settings menu.
