# Glance-First: design rules for the Edge 540

Apple's HIG is written for a bright, high-DPI, touch-driven device held 30cm
from a stationary face. The Edge 540 is a 246x322 transflective panel,
button-only, read at arm's length, in sun or dusk, through sunglasses, while
moving over gravel, possibly gloved and at elevated heart rate.

Half of Apple's toolkit is unavailable — translucency, blur, depth, fluid
animation all render poorly on MIP and cost battery — and the other half assumes
an interaction model we do not have.

The right reference discipline is **instrument design**: automotive and aviation
HMI, organised around the same constraint we have, that information must
transfer in a glance stolen from a safety-critical task.

## The rules

1. **The 0.5-second rule.** Every screen answers its primary question in one
   glance under half a second. That means exactly *one* hero element. Garmin's
   failure is the uniform six-field grid: six items of equal weight means zero
   hierarchy, so you read all six every time.

2. **Tier by question, not by category.** Three tiers — *hero* (what you are
   asking right now), *monitoring* (sampled continuously and imprecisely: heart
   rate, gear, radar), *reference* (checked rarely: clock, elapsed time). Size
   and weight should differ by roughly 3x between tiers, not 20%.

3. **Encode monitoring metrics graphically, planning metrics numerically.** A
   zone bar reads pre-attentively; a three-digit number needs parsing. A
   cassette position tells you where you are in the range instantly; "17" needs
   arithmetic. Reserve precise digits for distance and time, where the exact
   value genuinely matters.

4. **Position constancy is sacred.** A metric never moves, resizes or reorders.
   Glance-reading is muscle memory for *location* — you look bottom-left because
   that is where heart rate lives, and only then read it. Switching the whole
   page on context is fine; rearranging within a page is not.

5. **Design for the panel.** Transflective MIP has low contrast, no illumination
   in daylight and muted colour. Carry contrast with weight and size, not
   colour. Colour is categorical signal only — never decoration, and never the
   sole carrier of meaning. No hairlines under 2px, no low-contrast greys on
   anything that must be read.

6. **Dark cockpit.** A quiet panel means all is well; anything abnormal
   announces itself. Off-course, a fast-approaching vehicle, a critical battery
   — these appear and are unmissable. Nothing is persistently shouting.

## What we keep from Apple

The typographic discipline: one type family, a small fixed size ramp, tabular
figures so numbers do not jitter as digits change, generous whitespace, and
total restraint on chrome. Kill every box, border and separator not doing
structural work. That part translates. The material, depth and motion part does
not.
