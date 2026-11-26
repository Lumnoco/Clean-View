import Toybox.Graphics;
import Toybox.Lang;

//! Clipping a street name to the space available.
//!
//! Split out of RideView so it can be driven by a test (KEV-95). It is the
//! prime suspect in a crash seen once on route load and never reproduced, and
//! it was unreachable from the suite: private, and only executed when a route
//! has cues *and* the current cue carries a name -- which is exactly "load a
//! route", and exactly why the crash did not reproduce on a second attempt
//! that drew no name at all.
//!
//! Tests can obtain a real `Dc` via `Graphics.createBufferedBitmap`, so this is
//! measured with the device's own font metrics rather than a stand-in.
module TextFit {

    //! `text` clipped to `avail` pixels, with an ellipsis when it does not fit.
    //!
    //! Returns "" rather than something unreadable when even one character plus
    //! the ellipsis will not fit: a name clipped past the point of meaning is
    //! worse than the space it occupies, and the distance beside it is the part
    //! a rider acts on.
    function clip(dc as Dc, text as String, avail as Number, font as Graphics.FontType) as String {
        if (avail <= 0) { return ""; }
        if (text.length() == 0) { return ""; }
        if (dc.getTextWidthInPixels(text, font) <= avail) { return text; }

        var n = text.length();
        while (n > 1) {
            n -= 1;
            var cut = text.substring(0, n);
            if (cut == null) { return ""; }
            // The same ellipsis the proxy uses when it shortens a name, so a
            // clipped name looks the same wherever it was clipped. Measured on
            // this device: 13 px against 15 for three periods, so it is also
            // two more pixels of street name.
            var out = (cut as String) + "\u2026";
            if (dc.getTextWidthInPixels(out, font) <= avail) { return out; }
        }
        return "";
    }
}
