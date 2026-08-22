# Ride View

A configurable full-screen Connect IQ data field for cycling, targeting the
Garmin Edge 540 (and later the Venu 4).

## Why a data field

Connect IQ offers three app types. A *device app* takes over the unit and would
cost us maps, turn-by-turn navigation and ClimbPro — non-negotiable for gravel
and unfamiliar cities. A *data field* keeps all native behaviour and, on the
Edge 540, can still render a real map via `WatchUi.MapTrackView`.

So this is a data field. Native navigation stays exactly as it is, and
RideWithGPS keeps syncing courses through Garmin Connect untouched.

## Design principles

Not Apple HIG — the 540 is a 246x322 transflective panel, button-only, read at
arm's length in sunlight while moving. The reference discipline is instrument
design:

1. One hero element per screen; answer the primary question in under half a second.
2. Tier by question (hero / monitoring / reference), with ~3x size steps between tiers.
3. Encode monitoring metrics graphically, planning metrics numerically.
4. Position constancy is sacred — a metric never moves, resizes or reorders.
5. Design for MIP: weight and size carry contrast, colour is categorical only.
6. Dark cockpit — a quiet screen means all is well.

## Customization

Every slot is a setting, not a constant, so two riders can share one build with
different screens. Edit in Garmin Connect Mobile under the field's settings:

| Setting | Slot |
|---|---|
| `slotHero` | Large hero metric |
| `slotPairL` / `slotPairR` | Upper pair |
| `slotStrip1..3` | Bottom strip |
| `showProgress` | Ride progress bar |
| `force24Hour` | Force 24-hour clock |

Available metrics: speed, heart rate, gear, distance remaining, distance
ridden, arrival time, time to go, time of day, elapsed time, gradient, net
climb to go.

Metric ids are persisted as numbers in `resources/properties/properties.xml`.
**Their values must stay stable** — inserting a new id in the middle would
silently rearrange everyone's screen. Append new metrics at the end.

## Data notes

Derived rather than read, because the SDK does not expose them:

- **Time to go / arrival** — `Activity.Info` has no `timeToDestination`. We
  compute `distanceToDestination / smoothed_speed`, smoothed with an EMA so the
  estimate doesn't swing on every rise.
- **Gradient** — no slope field. Derived from altitude delta over distance
  delta, sampled every 20 m to stay stable.
- **Net climb to go** — `elevationAtDestination - altitude`. This is *net*
  elevation change, not total climbing remaining; total climbing needs the
  route profile, which arrives with the map work.

Read directly, no ANT permission required:

- **Gear** — `Activity.Info.frontDerailleurSize` / `rearDerailleurSize` give
  real tooth counts, plus `*Index` and `*Max` for cassette position. SRAM and
  Campagnolo only; Garmin does not surface Shimano.

Known risk to verify on-device: there is a standing bug report that
`distanceToDestination` sometimes reflects distance to the next course point
rather than the course end. Fallback is course total minus `elapsedDistance`.

## Build

Requires the Connect IQ SDK and the `edge540` device profile from SdkManager.

```
monkeyc -o bin/rideview.prg -f monkey.jungle -y developer_key.der -d edge540
```

`developer_key.der` is generated locally and gitignored; regenerate with:

```
openssl genrsa -out developer_key.pem 4096
openssl pkcs8 -topk8 -inform PEM -outform DER -in developer_key.pem -out developer_key.der -nocrypt
```

## Roadmap

- **M1 (current)** — configurable slot layout, text metrics, progress bar.
- **M2** — graphical monitoring metrics: HR zone bar, cassette position indicator.
- **M3** — map pane via `MapTrackView`, route polyline overlay.
- **M4** — RideWithGPS route ingestion for the polyline and a real turn banner
  with maneuver types, which the Garmin SDK does not expose. Needs a small
  proxy to authenticate, simplify the polyline and window it to fit device memory.
