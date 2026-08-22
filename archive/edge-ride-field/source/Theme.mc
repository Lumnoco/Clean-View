import Toybox.Graphics;
import Toybox.Lang;

//! Visual constants for the Ride View data field.
//! Tuned for the Edge 540's 246x322 transflective display: high contrast,
//! no thin hairlines, colour used only as categorical signal.
module Theme {
    const BG        = Graphics.COLOR_WHITE;
    const INK       = Graphics.COLOR_BLACK;
    const MUTED     = Graphics.COLOR_DK_GRAY;
    const RULE      = Graphics.COLOR_LT_GRAY;
    const ACCENT    = Graphics.COLOR_BLUE;
    const WARN      = Graphics.COLOR_ORANGE;

    const PAD       = 8;

    const F_LABEL   = Graphics.FONT_XTINY;
    const F_STRIP   = Graphics.FONT_MEDIUM;
    const F_PAIR    = Graphics.FONT_NUMBER_MEDIUM;
    const F_HERO    = Graphics.FONT_NUMBER_HOT;
}
