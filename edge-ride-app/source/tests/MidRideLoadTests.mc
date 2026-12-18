import Toybox.Lang;
import Toybox.Test;

//! Loading a route in the middle of a ride.
//!
//! The field test rides an out-and-back with no route on the way out, then
//! loads one at the turnaround for the way home. That is the geometry the
//! out-and-back guards are about, entered at the worst possible point: at the turnaround the two
//! legs are metres apart, and the first fix has no prior match to disambiguate
//! them.
//!
//! `preferEarliestTiedMinimum` breaks a tie toward the start of the route, on
//! the reasoning that a route starts at its start. That is right when you load
//! at a trailhead and wrong -- if it fires here -- when you load at the far end.

//! Load the whole out-and-back at the turnaround, then ride home.
//!
//! If the first fix takes the outbound leg, distance travelled goes *backwards*
//! as the rider comes home, and the cue sheet plays the outbound turns.
(:test)
function midride_loadingAtTheTurnaroundTracksTheWayHome(logger as Test.Logger) as Boolean {
    var n = 60;
    var s = new Core.RideState(false);
    s.loadRoute(fixtureOutAndBack(n, 0.00002d), {:tolerance => 0.0, :windowSize => 100});

    var total = s.routeTotalDistance();
    logger.debug("route total = " + total);

    // First fix at the turnaround: the far end, on the return leg's first
    // point. Fed several times, as a real first fix would be.
    for (var i = 0; i < 4; i++) {
        s.updateFrom(fixtureLatAt(n - 1), FIX_LON0 + 0.00002d, 8.0);
    }
    var atLoad = s.distanceRemaining();
    logger.debug("remaining at load = " + atLoad + " of " + total);

    // Ride home down the return leg.
    // On the return leg, distance remaining falls. On the outbound leg -- the
    // wrong match -- riding south walks back up the route and it rises.
    var last = atLoad;
    var wentBackwards = 0;
    for (var i = n - 2; i >= 0; i--) {
        s.updateFrom(fixtureLatAt(i), FIX_LON0 + 0.00002d, 8.0);
        var d = s.distanceRemaining();
        if (d != null && last != null && (d as Float) > (last as Float) + 1.0) {
            wentBackwards += 1;
        }
        if (d != null) { last = d; }
    }
    logger.debug("remaining at home = " + last + ", rising steps = " + wentBackwards);

    Test.assertMessage(atLoad != null, "a first fix at the turnaround must match something");
    Test.assertEqualMessage(wentBackwards, 0,
        "riding home must not make distance remaining grow -- that is the "
        + "signature of having matched the outbound leg");
    Test.assertMessage(
        (last as Float) < (total as Float) * 0.1,
        "and arriving home should read as nearly no distance remaining"
    );
    return true;
}

//! The same route loaded at the *start*, which is the safe way to do it.
(:test)
function midride_loadingAtTheStartIsUnambiguous(logger as Test.Logger) as Boolean {
    var n = 60;
    var s = new Core.RideState(false);
    s.loadRoute(fixtureOutAndBack(n, 0.00002d), {:tolerance => 0.0, :windowSize => 100});

    for (var i = 0; i < 4; i++) {
        s.updateFrom(fixtureLatAt(0), FIX_LON0, 8.0);
    }
    var atStart = s.distanceRemaining();
    logger.debug("remaining at start = " + atStart + " of " + s.routeTotalDistance());
    Test.assertMessage(atStart != null, "matched");
    Test.assertMessage((atStart as Float) > (s.routeTotalDistance() as Float) * 0.9,
                       "loading at the start leaves nearly the whole route to ride");
    return true;
}
