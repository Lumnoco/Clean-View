import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Test;

//! Street-name clipping (KEV-95), against a real Dc.
//!
//! Tests get device font metrics from `Graphics.createBufferedBitmap`, so these
//! measure what the panel measures rather than a stand-in.
//!
//! The names are the real ones from a 102 km route in the account, including
//! the case that matters: **RideWithGPS names arrive already shortened by the
//! proxy with a U+2026 ellipsis**, so the device is clipping text that contains
//! a multi-byte UTF-8 character. `substring` cutting one of those in half is
//! the most plausible unreproduced crash on this path.

function _dc() as Graphics.Dc {
    var bmp = Graphics.createBufferedBitmap({:width => 246, :height => 60});
    return (bmp.get() as Graphics.BufferedBitmap).getDc();
}

//! A name containing the proxy's ellipsis, clipped at every width from nothing
//! to more than it needs. Any width that splits the multi-byte character must
//! still produce a usable string rather than taking the app down.
(:test)
function textfit_survivesAMultiByteEllipsis(logger as Test.Logger) as Boolean {
    var dc = _dc();
    var name = "Lake Washington Boulevard…";
    var full = dc.getTextWidthInPixels(name, Graphics.FONT_MEDIUM);
    logger.debug("full width of the real name = " + full);

    for (var avail = 0; avail <= full + 10; avail += 1) {
        var out = TextFit.clip(dc, name, avail, Graphics.FONT_MEDIUM);
        Test.assertMessage(out != null, "never null at avail=" + avail);
        Test.assertMessage(
            dc.getTextWidthInPixels(out, Graphics.FONT_MEDIUM) <= avail || out.length() == 0,
            "what comes back must fit, at avail=" + avail);
    }
    logger.debug("clipped every width from 0 to " + (full + 10) + " without throwing");
    return true;
}

//! Every named cue on the real route, at the width the band actually gives it.
(:test)
function textfit_clipsEveryRealCueName(logger as Test.Logger) as Boolean {
    var dc = _dc();
    var names = [
        "Northeast 58th Street", "Latona Avenue Northeast", "Northeast 50th Street",
        "Fuhrman Avenue East", "Boyer Avenue East", "Lake Washington Boulevard…",
        "Keep right and drive toward…", "36th Avenue Northeast",
        "Sand Point Way Northeast", "Northeast Blakeley Street"
    ] as Array<String>;

    // 120 px is about what the band leaves once the distance and THEN are drawn.
    for (var i = 0; i < names.size(); i += 1) {
        for (var avail = 0; avail <= 160; avail += 7) {
            var out = TextFit.clip(dc, names[i], avail, Graphics.FONT_MEDIUM);
            Test.assertMessage(out != null, "null for " + names[i] + " at " + avail);
            Test.assertMessage(
                dc.getTextWidthInPixels(out, Graphics.FONT_MEDIUM) <= avail || out.length() == 0,
                names[i] + " overflowed at avail=" + avail);
        }
    }
    return true;
}

//! The degenerate inputs, which is where an unbounded loop would show.
(:test)
function textfit_handlesTheDegenerateCases(logger as Test.Logger) as Boolean {
    var dc = _dc();
    Test.assertEqualMessage(TextFit.clip(dc, "", 100, Graphics.FONT_MEDIUM), "",
        "an empty name is empty, not an ellipsis");
    Test.assertEqualMessage(TextFit.clip(dc, "Main St", 0, Graphics.FONT_MEDIUM), "",
        "no room means no text");
    Test.assertEqualMessage(TextFit.clip(dc, "Main St", -20, Graphics.FONT_MEDIUM), "",
        "negative room too -- the band can compute one when the distance is wide");
    Test.assertEqualMessage(TextFit.clip(dc, "M", 2, Graphics.FONT_MEDIUM), "",
        "one character that does not fit cannot be clipped any further");

    var wide = TextFit.clip(dc, "Main St", 500, Graphics.FONT_MEDIUM);
    Test.assertEqualMessage(wide, "Main St", "room to spare returns the name untouched");
    return true;
}

//! A name far longer than any street, to bound the loop.
(:test)
function textfit_boundsAVeryLongName(logger as Test.Logger) as Boolean {
    var dc = _dc();
    var long = "";
    for (var i = 0; i < 40; i += 1) { long += "Northeast "; }
    Test.assertEqualMessage(long.length(), 400, "a 400-character name");

    var out = TextFit.clip(dc, long, 120, Graphics.FONT_MEDIUM);
    Test.assertMessage(out.length() < 400, "it must be clipped");
    Test.assertMessage(dc.getTextWidthInPixels(out, Graphics.FONT_MEDIUM) <= 120, "and fit");
    return true;
}

// -- KEV-107: the route picker clips names too ------------------------------

//! `Menu2` clips a long row label itself, mid-word and hard against the pixel
//! edge, so nothing says the name continues -- a real row read `Hilary has
//! Stupid Work but we rid`. The picker now clips through TextFit first.
//!
//! These assert behaviour, not pixels. The row's true width and font belong to
//! the SDK and cannot be read from here, so the width RoutePicker uses is an
//! estimate; what must hold is that a long name comes back shortened and
//! marked, a short one comes back untouched, and neither ever comes back empty.
(:test)
function picker_clipsALongRouteNameWithAnEllipsis(logger as Test.Logger) as Boolean {
    var dc = _dc();
    var long = "Hilary has Stupid Work but we ride anyway and it is lovely";

    var out = RoutePicker.fit(dc, long);
    logger.debug("clipped to: " + out);

    Test.assertMessage(out.length() > 0, "a row the rider cannot read is not a fix");
    Test.assertMessage(out.length() < long.length(), "a name that long has to be cut");
    Test.assertMessage(
        out.substring(out.length() - 1, out.length()).equals("…"),
        "and the cut has to say so, got: " + out
    );
    return true;
}

//! A name that fits is passed through character for character. The ellipsis is
//! for names that were going to be truncated anyway -- it must never appear on
//! a row that had room.
(:test)
function picker_leavesAShortRouteNameAlone(logger as Test.Logger) as Boolean {
    var dc = _dc();
    Test.assertEqualMessage(RoutePicker.fit(dc, "test home"), "test home",
        "a short name is not the SDK's problem or ours");
    return true;
}

//! Without buffered bitmaps there is no Dc to measure in, and the honest
//! answer is the unclipped name and the SDK's own behaviour -- not a crash and
//! not an empty row.
(:test)
function picker_withoutADcTheNameGoesThroughUntouched(logger as Test.Logger) as Boolean {
    var name = "Hilary has Stupid Work but we ride anyway";
    Test.assertEqualMessage(RoutePicker.fit(null, name), name,
        "no measuring surface means no clipping, not no name");
    return true;
}
