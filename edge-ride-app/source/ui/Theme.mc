import Toybox.Graphics;
import Toybox.Lang;

//! Visual constants for the Edge 540's 246x322 transflective display.
//! High contrast, no hairlines under 2px, colour as categorical signal only.
module Theme {
    const INK    = Graphics.COLOR_BLACK;
    const PAPER  = Graphics.COLOR_WHITE;
    const MUTED  = Graphics.COLOR_DK_GRAY;
    const RULE   = Graphics.COLOR_LT_GRAY;
    // Not red. DANGER is red, so the route and a threat shared a colour --
    // and red is a Garmin basemap road colour, so the line competed with the
    // cartography under it. Garmin's own courses render magenta for exactly
    // this reason.
    const ROUTE  = Graphics.COLOR_PURPLE;
    const ACCENT = Graphics.COLOR_BLUE;
    const WARN   = Graphics.COLOR_ORANGE;
    const DANGER = Graphics.COLOR_RED;


    // Vertical bands. Tuned against the mockup: a turn banner that earns its
    // pixels, a map big enough to read the next junction, and a metric strip
    // with real hierarchy.
    // Vertical bands, top to bottom. Radar is a stoplight ribbon at the very
    // top edge: readable in peripheral vision, costs no map width, and never
    // moves. Green means "checked, clear" -- a positive signal, so its absence
    // is meaningful rather than ambiguous.
    // Reserved permanently, and the fill grows inside it. If the band's own
    // height tracked the threat level, the banner, the map and the whole strip
    // below would shift by up to 8px at exactly the moment a vehicle is
    // closing -- a position-constancy break triggered by the one event you
    // least want the screen moving during.
    const RADAR_H  = 12;
    const BANNER_H = 52;
    const STRIP_H  = 116;

    const MAP_TOP    = RADAR_H + BANNER_H;
    const MAP_BOTTOM = 322 - STRIP_H;

    const CLEAR = Graphics.COLOR_DK_GREEN;

    // The tier ramp, measured from Devices/edge540/simulator.json rather than
    // guessed. Glyph heights: 26.50 / 13.90 / 8.54 / 4.88. Hero to reference is
    // 3.1x, which is what rule 2 asks for.
    //
    // F_LABEL is the only tier a rider never reads a *value* in. A label may
    // carry a name and a unit; the moment it carries a number, that number is
    // unreadable and you have hidden it while believing you showed it.
    const F_HERO  = Graphics.FONT_NUMBER_THAI_HOT;
    const F_MON   = Graphics.FONT_NUMBER_MILD;
    const F_REF   = Graphics.FONT_MEDIUM;
    const F_LABEL = Graphics.FONT_XTINY;

    // Heart rate zones, following Garmin Connect so the colours read the same
    // as every other screen the rider already knows. Colour reinforces the
    // zone; the zone number in the label carries it, because MIP mutes all
    // five in daylight.
    const HR_ZONE = [
        Graphics.COLOR_LT_GRAY,   // 1 warm up
        Graphics.COLOR_BLUE,      // 2 easy
        Graphics.COLOR_GREEN,     // 3 aerobic
        Graphics.COLOR_ORANGE,    // 4 threshold
        Graphics.COLOR_RED        // 5 maximum
    ];
}
