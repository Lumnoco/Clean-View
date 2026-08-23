import Toybox.Lang;
import Toybox.Test;

//! Tests for core ride logic. Run with:  ./dev.sh test
//!
//! Core is deliberately free of UI so it can be tested without rendering.
//! Every new core behaviour should arrive with a test here.
//!
//! One harness gotcha, learned the hard way: `Test.assertEqual` takes
//! `Lang.Object`, so passing `null` to it is a runtime error ("Failed invoking
//! <symbol>"), not a failed comparison. The compiler only catches it for a
//! literal null; a value *typed* `Float or Null` slips through and blows up in
//! the simulator. Assert nullness with `Test.assert(x == null)` instead.

(:test)
function rideState_reportsNoRouteByDefault(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    Test.assertEqualMessage(s.hasRoute(), false, "expected no route without demo data");
    Test.assertMessage(s.distanceRemaining() == null, "expected null distance without a route");
    return true;
}

(:test)
function rideState_isSafeBeforeAnyUpdate(logger as Test.Logger) as Boolean {
    // The UI calls every getter each frame, including before the first update.
    var s = new Core.RideState(false);
    Test.assertEqualMessage(s.isOffCourse(), false, "off-course must default false");
    Test.assertEqualMessage(s.nextTurnType(), Core.TURN_NONE, "turn type must default to none");
    Test.assertEqualMessage(s.radarTargets().size(), 0, "radar must default to empty");
    Test.assertEqualMessage(s.windowLocations().size(), 0, "window must default to empty");
    Test.assertMessage(s.offCourseDistance() == null, "off-course distance defaults null");
    Test.assertMessage(s.bearingToRoute() == null, "bearing defaults null");
    Test.assertMessage(s.secondsRemaining() == null, "arrival defaults null");
    return true;
}

(:test)
function rideState_demoModeFeedsTheUi(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(true);
    logger.debug("demo distanceRemaining = " + s.distanceRemaining());
    Test.assert(s.hasRoute());
    Test.assert(s.distanceRemaining() != null);
    Test.assert(s.nextTurnName() != null);
    return true;
}

//! Demo mode has to keep working after core lands -- the UI uses it to exercise
//! layouts without riding -- but a real route must take precedence over it.
(:test)
function rideState_realRouteBeatsDemoValues(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(true);
    Test.assertEqualMessage(s.distanceRemaining(), 38400.0, "demo value before a route");

    s.loadRoute(fixtureStraight(200), {:tolerance => 0.0, :windowSize => 100});
    s.updateFrom(fixtureLatAt(0), FIX_LON0, 8.0);

    logger.debug("real distanceRemaining = " + s.distanceRemaining());
    Test.assertMessage(
        approx(s.distanceRemaining(), 199 * FIX_STEP_M, 1.0),
        "a loaded route must override the demo value"
    );
    return true;
}

(:test)
function rideState_updateSurvivesNullInfo(logger as Test.Logger) as Boolean {
    // Info is null before the activity exists, and every field on it is
    // optional. None of that may throw.
    var s = new Core.RideState(false);
    s.update(null);
    s.update(null);
    Test.assertMessage(s.distanceRemaining() == null, "null info yields null distance");
    Test.assertMessage(!s.isOffCourse(), "and no off-course alert");
    Test.assertEqualMessage(s.windowLocations().size(), 0, "and an empty window");
    return true;
}

(:test)
function rideState_updateSurvivesMissingPosition(logger as Test.Logger) as Boolean {
    // A loaded route but no GPS fix yet: the common state at the start of a ride.
    var s = new Core.RideState(false);
    s.loadRoute(fixtureStraight(50), {:tolerance => 0.0});
    s.updateFrom(null, null, null);
    Test.assertMessage(s.hasRoute(), "the route is loaded");

    // Distance is the exception: the route's own length is known without a fix,
    // and all of it remains. See rideState_reportsTheWholeRouteBeforeTheFirstFix.
    Test.assertEqualMessage(s.distanceRemaining(), s.routeTotalDistance(),
                            "the whole route remains before the first fix");

    // Everything that genuinely needs a position still reports nothing.
    Test.assertMessage(s.offCourseDistance() == null, "no off-course distance without a position");
    Test.assertMessage(!s.isOffCourse(), "and no alert on a route we cannot locate against");
    Test.assertMessage(s.secondsRemaining() == null, "nor an arrival time");
    return true;
}

//! End to end: ride the route, then leave it, and check the pieces agree.
(:test)
function rideState_endToEndRideThenStray(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRoute(fixtureStraight(300), {:tolerance => 0.0, :windowSize => 100});

    Test.assertMessage(s.hasRoute(), "route loaded");
    Test.assertEqualMessage(s.windowLocations().size(), 100, "window populated at load");

    // Ride the first third on the line at 8 m/s.
    for (var i = 0; i < 100; i++) {
        s.updateFrom(fixtureLatAt(i), FIX_LON0, 8.0);
        Test.assertMessage(!s.isOffCourse(), "on the line is never off course, at i=" + i);
    }

    var remaining = s.distanceRemaining();
    var secs = s.secondsRemaining();
    logger.debug("remaining=" + remaining + " m, secs=" + secs);
    Test.assertMessage(remaining != null, "remaining is known");
    Test.assertMessage(secs != null, "and so is the arrival estimate");
    Test.assertMessage(
        approx(secs, (remaining as Float) / 8.0, 20),
        "arrival should agree with distance / 8 m/s, got " + secs
    );

    // Now stray 200 m east of the line and stay there.
    var strayLon = FIX_LON0 + 0.00254;   // ~200 m at 45 N
    for (var i = 0; i < 5; i++) {
        s.updateFrom(fixtureLatAt(100), strayLon, 8.0);
    }
    logger.debug("stray distance = " + s.offCourseDistance() + " bearing = " + s.bearingToRoute());
    Test.assertMessage(s.isOffCourse(), "200 m off is off course");
    Test.assertMessage(approx(s.offCourseDistance(), 200.0, 5.0), "and reported as ~200 m");
    Test.assertMessage(approx(s.bearingToRoute(), 270.0, 2.0), "with the route due west");

    // Return to the line and the alert clears.
    for (var i = 0; i < 5; i++) {
        s.updateFrom(fixtureLatAt(100), FIX_LON0, 8.0);
    }
    Test.assertMessage(!s.isOffCourse(), "back on the line clears the alert");
    return true;
}

(:test)
function rideState_windowVersionDrivesPolylineRebuilds(logger as Test.Logger) as Boolean {
    // The UI only rebuilds its polyline when this number changes, so it has to
    // change exactly when the window does -- no more, no less.
    var s = new Core.RideState(false);
    s.loadRoute(fixtureStraight(400), {:tolerance => 0.0, :windowSize => 100, :windowMargin => 20});

    var v = s.windowVersion();
    var bumps = 0;
    for (var i = 0; i < 400; i++) {
        s.updateFrom(fixtureLatAt(i), FIX_LON0, 8.0);
        if (s.windowVersion() != v) {
            bumps += 1;
            v = s.windowVersion();
            Test.assertEqualMessage(
                s.windowLocations().size(), 100,
                "every rebuild must hand the UI a full window"
            );
        }
    }
    logger.debug("polyline rebuilds over a 400 point route: " + bumps);
    Test.assertMessage(bumps > 0, "the window must page at least once over 400 points");
    Test.assertMessage(bumps < 20, "but must not rebuild constantly, got " + bumps);
    return true;
}

//! Loading a route and then staring at "--" was the first thing a real ride
//! showed. Before the first fix the answer is known exactly: all of it.
(:test)
function rideState_reportsTheWholeRouteBeforeTheFirstFix(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRoute(fixtureStraight(200), {:tolerance => 0.0, :windowSize => 100});

    var total = s.routeTotalDistance();
    Test.assertMessage(total != null, "a loaded route knows its own length");
    logger.debug("before any fix, remaining = " + s.distanceRemaining());
    Test.assertEqualMessage(s.distanceRemaining(), total,
                            "before the first fix, all of the route remains");

    // A tick with no position must not change that.
    s.updateFrom(null, null, null);
    Test.assertEqualMessage(s.distanceRemaining(), total, "and a tick without a fix holds it");
    return true;
}

//! The opposite case, and the reason the two are distinguished: once you are
//! 20 km in, losing the fix must not jump the number back to the full route.
(:test)
function rideState_lostFixDoesNotResetTheDistance(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRoute(fixtureStraight(200), {:tolerance => 0.0, :windowSize => 100});

    // Ride to the middle.
    s.updateFrom(fixtureLatAt(100), FIX_LON0, 8.0);
    var midway = s.distanceRemaining();
    Test.assertMessage(midway != null, "a fix gives a real answer");
    Test.assertMessage((midway as Float) < (s.routeTotalDistance() as Float),
                       "and it is less than the whole route");

    // Now lose it.
    s.updateFrom(null, null, 8.0);
    logger.debug("after losing the fix, remaining = " + s.distanceRemaining());
    Test.assertMessage(s.distanceRemaining() == null,
                       "a lost fix reports nothing, never the full route again");
    return true;
}
