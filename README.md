# Garmin Ride

A custom Connect IQ ride experience for the Garmin Edge 540, plus a watch face
for the Venu 4.

Built because Garmin's information design is poor: uniform grids of equal-weight
numbers with no hierarchy, and turn guidance rendered too small to read at speed.

## Projects

| Directory | What | Status |
|---|---|---|
| `edge-ride-app/` | Edge 540 device app — map, navigation, metrics, radar | active |
| `venu-watchface/` | Venu 4 Modular-style watch face | paused |
| `archive/` | Superseded data field, plus the spikes that settled the architecture | reference |

## Quick start

Requires the Connect IQ SDK via `SdkManager.app`, with the `edge540` and
`venu445mm` device profiles installed, and a developer key at
`developer_key.der` (see below).

```
./dev.sh sim              # launch the simulator
./dev.sh run app          # build the ride app and load it
./dev.sh test app         # build with unit tests and run them
./dev.sh devices          # list installed device profiles
```

`dev.sh` always resolves the SDK from `current-sdk.cfg`, so a second SDK install
cannot be picked up by accident.

Generate a signing key (gitignored, never commit it):

```
openssl genrsa -out developer_key.pem 4096
openssl pkcs8 -topk8 -inform PEM -outform DER -in developer_key.pem -out developer_key.der -nocrypt
```

## Why a device app

Data fields cannot render Garmin cartography — proven by controlled experiment,
not assumed. That single finding drives the whole architecture, along with its
costs: we reimplement recording and alerts, and we cannot reroute.

Read [ARCHITECTURE.md](ARCHITECTURE.md) before changing anything structural.

## Two development tracks

They meet at exactly one interface, `Core.RideState`, so they can move
independently.

- **Core** — `edge-ride-app/source/core/`. Ride logic: route model, off-course
  detection, climbs, arrival estimates, radar. No UI, no drawing, unit tested.
- **UI** — `edge-ride-app/source/ui/`. Rendering only. Reads `Core.RideState`
  and never computes ride state itself.

See [docs/core-api.md](docs/core-api.md) for the contract and
[docs/design-principles.md](docs/design-principles.md) for the visual rules.

## Status and license

Personal project, verified mostly in the simulator: see [STATUS.md](STATUS.md)
for what has and hasn't been proven on a real ride. Garmin and RideWithGPS
are trademarks of their owners; this project is not affiliated with either.

Licensed under the [MIT License](LICENSE).
