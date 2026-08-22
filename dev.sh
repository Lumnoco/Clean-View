#!/usr/bin/env bash
# Build/run/test helper.
#
# Always resolves the SDK that the SDK Manager currently points at, so a stray
# second install can't be picked up (a Homebrew copy symlinks ConnectIQ.app into
# /Applications, which breaks the simulator's relative lookup of version.txt).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SDK="$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")"
BIN="${SDK}bin"
KEY="$ROOT/developer_key.der"

project_dir() {
  case "$1" in
    app|ride)  echo "$ROOT/edge-ride-app" ;;
    face)      echo "$ROOT/venu-watchface" ;;
    *) echo "unknown project: $1 (try: app, face)" >&2; exit 1 ;;
  esac
}

default_device() {
  case "$1" in
    app|ride) echo "edge540" ;;
    face)     echo "venu445mm" ;;
  esac
}

sim_running() {
  # Match the full path: a bare "simulator" pattern also matches unrelated
  # host processes and gives false positives.
  pgrep -f "ConnectIQ.app/Contents/MacOS/simulator" >/dev/null
}

# The simulator degrades after repeated app loads and starts rendering nothing
# — a blank grey screen with no error and onUpdate still running. Restarting it
# for every run costs a few seconds and removes a whole class of phantom bug.
sim_count() {
  pgrep -f "ConnectIQ.app/Contents/MacOS/simulator" | wc -l | tr -d ' '
}

fresh_sim() {
  # Kill *all* instances. Two simulators running at once causes runs to emit
  # nothing or truncate partway, because monkeydo may attach to the wrong one.
  while sim_running; do
    pkill -f "ConnectIQ.app/Contents/MacOS/simulator" || true
    sleep 1
  done

  ( "$BIN/ConnectIQ.app/Contents/MacOS/simulator" >/tmp/ciq-sim.log 2>&1 & )

  for _ in $(seq 1 25); do
    sleep 1
    if sim_running; then break; fi
  done

  # The process appears well before it accepts connections; there is no
  # readiness signal to poll, so wait, then assert we ended up with exactly one.
  sleep 6
  local n
  n="$(sim_count)"
  if [ "$n" != "1" ]; then
    echo "warning: $n simulator processes running (expected 1)" >&2
  fi
}

require_sim() {
  sim_running || fresh_sim
}

cmd="${1:-}"
case "$cmd" in
  sim)
    open "$BIN/ConnectIQ.app"
    echo "simulator launched"
    ;;
  build)
    proj="$(project_dir "$2")"; dev="${3:-$(default_device "$2")}"
    mkdir -p "$proj/bin"
    ( cd "$proj" && "$BIN/monkeyc" -o "bin/$2-$dev.prg" -f monkey.jungle -y "$KEY" -d "$dev" )
    echo "built $proj/bin/$2-$dev.prg"
    ;;
  run)
    proj="$(project_dir "$2")"; dev="${3:-$(default_device "$2")}"
    "$0" build "$2" "$dev"
    if [ "${FRESH_SIM:-1}" = "1" ]; then fresh_sim; else require_sim; fi
    ( cd "$proj" && "$BIN/monkeydo" "bin/$2-$dev.prg" "$dev" )
    ;;
  test)
    proj="$(project_dir "${2:-app}")"; name="${2:-app}"; dev="${3:-$(default_device "${2:-app}")}"
    mkdir -p "$proj/bin"
    ( cd "$proj" && "$BIN/monkeyc" -o "bin/$name-test.prg" -f monkey.jungle -y "$KEY" -d "$dev" --unit-test )
    if [ "${FRESH_SIM:-1}" = "1" ]; then fresh_sim; else require_sim; fi

    # monkeydo exits non-zero even when every test passes, so the suite's own
    # RESULTS line is the source of truth. Without this, `set -e` would report
    # a green run as a failure and break CI.
    out="$( cd "$proj" && "$BIN/monkeydo" "bin/$name-test.prg" "$dev" -t 2>&1 || true )"
    echo "$out"
    if [ -z "$out" ]; then
      echo "ERROR: no test output — simulator likely not ready" >&2
      exit 1
    fi
    if echo "$out" | grep -qE "FAILED|failures=[1-9]|errors=[1-9]"; then
      exit 1
    fi
    if ! echo "$out" | grep -q "PASSED"; then
      echo "ERROR: test run did not complete (no PASSED summary)" >&2
      exit 1
    fi
    ;;
  devices)
    ls "$HOME/Library/Application Support/Garmin/ConnectIQ/Devices"
    ;;
  *)
    cat <<'USAGE'
usage: ./dev.sh <command>

  sim                        launch the simulator
  build <app|face> [device]  compile
  run   <app|face> [device]  compile and load into the simulator
                             (restarts the simulator first; FRESH_SIM=0 to reuse)
  test  [app|face] [device]  compile with unit tests and run them
  devices                    list installed device profiles
USAGE
    exit 1
    ;;
esac
