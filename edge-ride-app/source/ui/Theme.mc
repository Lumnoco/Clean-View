import Toybox.Graphics;
import Toybox.Lang;

//! Visual constants for the Edge 540's 246x322 transflective display.
//! High contrast, no hairlines under 2px, colour as categorical signal only.
module Theme {
    const INK    = Graphics.COLOR_BLACK;
    const PAPER  = Graphics.COLOR_WHITE;
    const MUTED  = Graphics.COLOR_DK_GRAY;
    const RULE   = Graphics.COLOR_LT_GRAY;
    const ROUTE  = Graphics.COLOR_RED;
    const ACCENT = Graphics.COLOR_BLUE;
    const WARN   = Graphics.COLOR_ORANGE;
    const DANGER = Graphics.COLOR_RED;

    const PAD = 6;

    // Vertical bands. Tuned against the mockup: a turn banner that earns its
    // pixels, a map big enough to read the next junction, and a metric strip
    // with real hierarchy.
    // Vertical bands, top to bottom. Radar is a stoplight ribbon at the very
    // top edge: readable in peripheral vision, costs no map width, and never
    // moves. Green means "checked, clear" -- a positive signal, so its absence
    // is meaningful rather than ambiguous.
    const RADAR_H  = 6;
    const BANNER_H = 52;
    const STRIP_H  = 90;

    const MAP_TOP    = RADAR_H + BANNER_H;
    const MAP_BOTTOM = 322 - STRIP_H;

    const CLEAR = Graphics.COLOR_DK_GREEN;

    const F_LABEL = Graphics.FONT_XTINY;
    const F_VALUE = Graphics.FONT_MEDIUM;
    const F_BIG   = Graphics.FONT_NUMBER_MEDIUM;
}
