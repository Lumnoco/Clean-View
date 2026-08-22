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

require_sim() {
  if ! pgrep -f "ConnectIQ.app/Contents/MacOS/simulator" >/dev/null; then
    echo "simulator not running — starting it"
    open "$BIN/ConnectIQ.app"
    sleep 5
  fi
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
    require_sim
    ( cd "$proj" && "$BIN/monkeydo" "bin/$2-$dev.prg" "$dev" )
    ;;
  test)
    proj="$(project_dir "${2:-app}")"; name="${2:-app}"; dev="${3:-$(default_device "${2:-app}")}"
    mkdir -p "$proj/bin"
    ( cd "$proj" && "$BIN/monkeyc" -o "bin/$name-test.prg" -f monkey.jungle -y "$KEY" -d "$dev" --unit-test )
    require_sim
    ( cd "$proj" && "$BIN/monkeydo" "bin/$name-test.prg" "$dev" -t )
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
  test  [app|face] [device]  compile with unit tests and run them
  devices                    list installed device profiles
USAGE
    exit 1
    ;;
esac
