# Modular — Venu 4 watch face

Status as of 2026-08-22. Builds and runs clean in the simulator; layout
verified arithmetically, last visual check pending.

## What it is

A Modular-style face for the Venu 4 (454x454 and 390x390 AMOLED), using Apple's
Modular Ultra as a structural starting point rather than a template to copy.

## Current layout

Symmetric about the centre, all bands derived from measured font heights:

```
y  53..143   top row     2 complications   (127px per module)
y 151..303   time        FONT_NUMBER_MEDIUM, centred
y 311..401   bottom row  2 complications   (127px per module)
rim          seconds arc, accent colour, high power only
```

Ambient mode is a separate design, not a dimmed version of the above: time only
in light grey plus a single accent tick. Garmin allows one update per minute and
roughly 10% of display luminance in always-on, which no dimming of the full
layout can satisfy.

## Two structural cuts, and why

Both were forced by measurement, not preference:

- **No dedicated date band.** `DATE` is a complication instead, so it costs a
  slot rather than its own row. It is the default top-left.
- **No wide module.** There is no room. Date + two rows + a large time + a wide
  module came to ~430px of content on a 454px circle.

The binding constraint is that a round display's usable width collapses near the
top and bottom — at y=10 the chord is only 58px wide. Anything placed there
cannot hold text, whatever the vertical budget says.

## Measured font metrics (venu445mm, 454x454)

Reported heights, which include substantial internal leading — `FONT_NUMBER_THAI_HOT`
reports 209px but its glyphs occupy roughly 88px. Layout must use the reported
figure, since that is what `drawText` positions against.

| Font | Height | "00:00" width |
|---|---|---|
| NUMBER_THAI_HOT | 209 | 364 |
| NUMBER_HOT | 171 | 298 |
| NUMBER_MEDIUM | 152 | 264 |
| NUMBER_MILD | 112 | 197 |
| LARGE | 71 | 151 |
| MEDIUM | 61 | 129 |
| SMALL | 53 | 111 |
| TINY | 47 | 98 |
| XTINY | 37 | 76 |

Re-probe on `venu441mm` before shipping there — the layout adapts, but it has
not been checked on the 390px screen.

## Customization

Four complication slots plus accent colour and a seconds toggle, all editable in
Garmin Connect Mobile:

| Setting | Default |
|---|---|
| `slotTopL` | Date |
| `slotTopR` | Battery |
| `slotBotL` | Heart rate |
| `slotBotR` | Steps |
| `accent` | Blue |
| `showSeconds` | On |

Complications: steps, heart rate, battery, calories, floors, active minutes,
distance, date, empty. Ids are stable numbers — append new ones at the end.

## Memory

9.5 kB of a 123.8 kB budget. Not a constraint here.

## Next time

- Visual check of the current symmetric layout (last screenshot was the previous
  revision, which had the time overlapping the top row).
- Ambient mode has never been seen — trigger sleep in the simulator and confirm
  it stays inside the luminance budget.
- Verify on `venu441mm` (390x390).
- Goal-progress rings for complications that have goals; the code for progress
  values exists in `FaceData.progress()` but nothing draws it since the wide
  module was removed.
