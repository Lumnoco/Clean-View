# Working on this

## Setup

1. Install the Connect IQ SDK through `SdkManager.app` (a Garmin account is
   required). Install the SDK **and** the `edge540` and `venu445mm` device
   profiles — device profiles are a separate download and are not included by
   default.
2. Do **not** install the Homebrew `connectiq` cask. It moves `ConnectIQ.app`
   into `/Applications`, and the simulator resolves `version.txt`, fonts and
   `api.db` relative to its own parent directory — so it fails to start with
   `can't open file /Applications/version.txt`.
3. Generate a signing key (see README). It is gitignored; never commit it.
4. **Install the hooks:** `git config core.hooksPath tools`

   `edge-ride-app/source/Config.mc` carries the proxy URL and token and is kept
   out of commits with `git update-index --skip-worktree`. That bit is
   **per-clone and is not preserved by git**, so a fresh clone, the token typed
   back in, and one `git add -A` puts a live credential in history -- where
   removing it means rewriting history *and* rotating the token.

   `tools/pre-commit` refuses any commit that adds a non-empty `PROXY_TOKEN` or
   `PROXY_URL`. Empty placeholders still commit normally. If you genuinely mean
   to change them, `--no-verify` and say why in the message.

## Loop

```
./dev.sh run app     # build + load into the simulator
./dev.sh test app    # build with --unit-test and run the suite
```

The simulator must be running for `run` and `test`; `dev.sh` starts it if not.

To check whether the simulator is alive, match the full path — `pgrep -f
simulator` also matches unrelated host processes:

```
pgrep -f "ConnectIQ.app/Contents/MacOS/simulator"
```

## Tests

Core logic is unit tested. Tests live in `edge-ride-app/source/tests/`, are
annotated `(:test)`, take a `Test.Logger`, and return true for pass.

Anything in `source/core/` should arrive with tests. Anything in `source/ui/` is
verified visually in the simulator instead — rendering is not usefully unit
tested, which is exactly why core is kept free of UI.

## Conventions

- Core is SI units throughout; the UI converts and formats.
- Core imports no `Graphics` or `WatchUi`.
- Guard every optional `Activity.Info` field with `has` — accessing an absent
  field is a hard crash, not a null, and fields differ between devices.
- Persisted setting ids are stable numbers. Append new ones; never renumber, or
  you silently rearrange someone's screen.
- **Never call `WatchUi.requestUpdate()` on a `MapView`/`MapTrackView`.** The SDK
  already drives `onUpdate()` at 1 Hz for map views. Forcing a second repaint
  exhausts the tile pipeline: the map renders for a few seconds, then paints its
  empty state over the whole screen — silently, with no error, while `onUpdate`
  keeps running. Drive state from a timer; let the SDK own the render cadence.
- Measure font metrics at runtime rather than assuming. Reported heights include
  large internal leading — `FONT_NUMBER_THAI_HOT` reports 209px on a 454px
  screen while its glyphs occupy about 88px.

## Before changing anything structural

Read `ARCHITECTURE.md`. Several decisions there were settled by experiment
(notably that data fields cannot render maps) and should not be reopened without
new evidence.

## Issues and pull requests

This is a personal project built for one rider's hardware, so it isn't set up
for outside contributions. Bug reports and questions are welcome as GitHub
Issues. If you open a pull request, say what you measured: in this project, a
claim backed by a number beats a claim backed by an argument.
