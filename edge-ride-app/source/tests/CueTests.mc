import Toybox.Lang;
import Toybox.Test;

//! Cue sheet tests.
//!
//! Note: Test.assertEqual* takes Lang.Object, so null is not a valid argument.
//! Assert nullness with Test.assert(x == null).

function _cue(d as Float, t as Number, n as String) as Dictionary {
    return { "d" => d, "t" => t, "n" => n };
}

function _sheet() as Core.CueSheet {
    var s = new Core.CueSheet();
    s.load([
        _cue(100.0, Core.TURN_RIGHT, "First Street"),
        _cue(500.0, Core.TURN_LEFT, "Second Street"),
        _cue(900.0, Core.TURN_SLIGHT_RIGHT, "")
    ] as Array);
    return s;
}

(:test)
function cues_emptyIsSafe(logger as Test.Logger) as Boolean {
    var s = new Core.CueSheet();
    s.locate(50.0);
    Test.assertEqualMessage(s.isLoaded(), false, "no cues loaded");
    Test.assert(s.nextDistance() == null);
    Test.assertEqualMessage(s.nextType(), Core.TURN_NONE, "no turn without cues");
    Test.assert(s.nextName() == null);
    return true;
}

(:test)
function cues_ignoresMalformedEntries(logger as Test.Logger) as Boolean {
    // A proxy change or a partial response must not take the ride down.
    var s = new Core.CueSheet();
    s.load([
        _cue(100.0, Core.TURN_RIGHT, "Good"),
        { "t" => Core.TURN_LEFT, "n" => "no distance" },
        "not a dictionary"
    ] as Array);
    Test.assertEqualMessage(s.size(), 1, "only the well-formed cue survives");
    return true;
}

(:test)
function cues_reportsTheNextTurnAhead(logger as Test.Logger) as Boolean {
    var s = _sheet();
    s.locate(0.0);
    Test.assertEqualMessage(s.nextDistance().toNumber(), 100, "100 m to the first turn");
    Test.assertEqualMessage(s.nextType(), Core.TURN_RIGHT, "first turn is right");
    Test.assertEqualMessage(s.nextName(), "First Street", "name carried through");
    return true;
}

(:test)
function cues_advancesPastTurnsTaken(logger as Test.Logger) as Boolean {
    var s = _sheet();
    s.locate(0.0);
    s.locate(150.0);
    Test.assertEqualMessage(s.nextType(), Core.TURN_LEFT, "moved on to the second cue");
    Test.assertEqualMessage(s.nextDistance().toNumber(), 350, "350 m to it");
    return true;
}

(:test)
function cues_returnsNullPastTheLastTurn(logger as Test.Logger) as Boolean {
    var s = _sheet();
    s.locate(1000.0);
    Test.assert(s.nextDistance() == null);
    Test.assertEqualMessage(s.nextType(), Core.TURN_NONE, "nothing left to turn at");
    return true;
}

(:test)
function cues_rewindsWhenTheRiderGoesBackwards(logger as Test.Logger) as Boolean {
    // Rejoining the route behind where you left it must not leave the banner
    // pointing at a turn already taken.
    var s = _sheet();
    s.locate(600.0);
    Test.assertEqualMessage(s.nextType(), Core.TURN_SLIGHT_RIGHT, "third cue while at 600 m");

    s.locate(50.0);
    Test.assertEqualMessage(s.nextType(), Core.TURN_RIGHT, "rewound to the first cue");
    Test.assertEqualMessage(s.nextDistance().toNumber(), 50, "50 m to it again");
    return true;
}

(:test)
function cues_emptyNameReadsAsNull(logger as Test.Logger) as Boolean {
    // The proxy blanks bare manoeuvres like "Turn right", since the arrow says
    // it. The UI needs null, not an empty string it would draw as whitespace.
    var s = _sheet();
    s.locate(600.0);
    Test.assert(s.nextName() == null);
    return true;
}

//! A cue whose manoeuvre we could not map must not become a straight-on.
//!
//! It used to. `TURN_STRAIGHT` was the ingest default for a missing or
//! non-numeric type, so an unmapped manoeuvre arrived at the banner as a
//! confident instruction to carry on -- indistinguishable from a correct one,
//! at a junction where you were supposed to turn. That is the worst available
//! failure mode: a rider who has learned to trust the banner rides past.
(:test)
function cues_unmappedTypeIsUnknownNotStraight(logger as Test.Logger) as Boolean {
    var s = new Core.CueSheet();
    s.load([
        { "d" => 100.0, "n" => "No Type Here" },
        { "d" => 200.0, "t" => "left", "n" => "String Type" },
        { "d" => 300.0, "t" => Core.TURN_STRAIGHT, "n" => "Genuinely Straight" }
    ] as Array);
    s.locate(0.0);

    Test.assertEqualMessage(s.nextType(), Core.TURN_UNKNOWN,
        "a missing type is unknown, not straight");

    s.locate(150.0);
    Test.assertEqualMessage(s.nextType(), Core.TURN_UNKNOWN,
        "a non-numeric type is unknown, not straight");

    // And a real straight-on still reads as one, so the honesty above did not
    // cost us the manoeuvre it is easily confused with.
    s.locate(250.0);
    Test.assertEqualMessage(s.nextType(), Core.TURN_STRAIGHT,
        "a genuine straight-on survives");
    return true;
}
