# Status

Last updated 2026-08-23. Read this first when picking the project back up.

**Branch: `review-fixes-pre-ride`, pushed and in sync with origin.** Not merged
to `main`. 203 device tests and 75 proxy tests pass.

## Immediate next action

**The first field test happened on 2026-08-24 and both rides were lost.**
Saving crashed the app, twice; so did discarding. The trace named it:
telemetry (KEV-100) kept its `FitContributor` fields after the session closed,
and the tick a second later wrote into them. Fixed in `7a8f0d0` and `547e2e1`,
covered by tests that fail without the fix -- but **saving a ride has still
never worked on hardware**, so that is the first thing to prove next time out.

A route could not be loaded either (KEV-103) -- it stuck on `BUILDING ROUTE`.
Root cause found and fixed in `db51ace`: `RideApp.onTick` is the only caller of
`RouteLoader.applyPending()`, and that call had been deleted, so every download
was stashed for a tick that never came. Verified since against the 102 km route
in the account: 1702 points and 94 cues build in 149 ms. **Unproven on the
device**, which is exactly what was wrongly claimed before.


**Look at the ride menu's new Sport item before you ride** (KEV-55). It has
never been rendered -- screen capture went intermittent again before I could
catch it. Open the menu and check that `Sport` shows with `Road` beneath it,
that selecting it flips to `Gravel` in place, and that the item disappears once
a ride is recording. Two UI changes today compiled clean, reviewed clean, and
had defects that existed only on screen; assume this one does too.

**Then ride it.** The off-course band has now been rendered and checked (KEV-80),
which was the last thing gating this.

Two defects were found by looking at it that the compile and the code review
both missed: the bearing dart had its barbs at 0.98x the tip's length, so it
read as a trefoil with no discernible direction, and it clipped against the
screen edge at north-easterly bearings. Both fixed in `aec9bf7` and re-checked
at all eight compass points. **That is the argument for rendering a UI change
before trusting it**, and it is worth remembering the next time a change looks
too small to look at. Everything below the bench line is unproven, and the recording
lifecycle has still never recorded a real ride.

**Planned for 2026-08-24: an out-and-back, no route on the way out, route
loaded at the turnaround for the way home.** Two cautions, both measured rather
than guessed (see KEV-47):

- **Make the loaded route the homeward leg only, or load the full route before
  setting off.** Loading a whole out-and-back *at the turnaround* is the KEV-62
  geometry entered at its worst point. `midride_loadingAtTheTurnaroundTracksTheWayHome`
  says core handles it -- remaining fell 656 m to 0 with no step backwards --
  but that is a clean fixture with 1.6 m between the legs and no GPS noise.
- **Loading a route mid-ride is the heaviest work the app does**, and it is the
  path KEV-95's unexplained crash was on, with an hour of recording at stake.
  Safer: stop and save the outbound ride, load the route, start a second ride
  home. Two activities, nothing at risk.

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

## Left open, deliberately, with reasons

- **KEV-95 -- an unexplained crash on route load.** Seen once, not reproduced,
  no trace captured. `RideView._fit` was the prime suspect and has been
  hardened, but that is a plausible fix, not a confirmed one. **If it happens
  again, capture the trace before touching anything** (see below).
- **KEV-67 -- `locate()` is still 30 ms/call off course**, down from a measured
  67. The remaining waste is structural: the full scan reruns from scratch
  every tick even though the rider moved three metres and the previous match is
  still right. Fixing that changes *when* rescans happen, which touches the
  KEV-62 out-and-back guards, so it wants doing deliberately.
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
freely. 48 of 66 issues closed. Open, roughly in the order that matters:

- **KEV-47** field test -- gates almost everything else
- **KEV-96** no alert at a turn -- the cue sheet is silent, so a junction only
  reaches a rider who happens to be looking down. Split out of KEV-49; wants the
  field test first, to say whether 500 m is the right lead.
- **KEV-95** the unexplained route-load crash
- **KEV-39** recording lifecycle, **KEV-53** buttons -- built, never exercised
- **KEV-73/74** gear and heart rate behind `RideState`, and the `core-api.md`
  audit. A recovered starting point exists on
  `wip/kev-73-74-gear-hr-in-ridestate`; it needs re-applying, not merging.
  `RideView.mc` is free again, so this is the natural next piece of work.
- **KEV-67** the remaining `locate()` cost
- **KEV-75** Douglas-Peucker is dead on the production path
- **KEV-79** maintainability sweep; **KEV-54** on-device settings;
  **KEV-56** map zoom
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
