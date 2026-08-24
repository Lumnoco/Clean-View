import Toybox.Lang;
import Toybox.Test;

//! Tests for Core.Route -- decimation, distance, and window paging (KEV-34).

// -- empty and degenerate routes -----------------------------------------------

(:test)
function route_emptyRouteIsSafe(logger as Test.Logger) as Boolean {
    var r = new Core.Route(null);
    r.loadFlat([] as Array<Float>);

    Test.assertMessage(!r.isLoaded(), "an empty route must not report as loaded");
    Test.assertEqualMessage(r.pointCount(), 0, "no points");
    Test.assertEqualMessage(r.totalDistance(), 0.0, "no length");
    Test.assertEqualMessage(r.windowLocations().size(), 0, "empty window");

    // Locating against nothing must not throw, and must answer null.
    r.locate(FIX_LAT0, FIX_LON0);
    Test.assertMessage(r.distanceToRoute() == null, "no distance without a route");
    Test.assertMessage(r.distanceRemaining() == null, "no remaining without a route");
    Test.assertMessage(r.bearingToRoute(FIX_LAT0, FIX_LON0) == null, "no bearing without a route");
    return true;
}

(:test)
function route_singlePointRoute(logger as Test.Logger) as Boolean {
    // A one-point route has no segments at all, which is exactly the shape that
    // breaks naive nearest-segment code.
    var r = new Core.Route(null);
    r.loadFlat([FIX_LAT0, FIX_LON0] as Array<Float>);

    Test.assertMessage(r.isLoaded(), "one point is still a route");
    Test.assertEqualMessage(r.pointCount(), 1, "one point survives");
    Test.assertEqualMessage(r.totalDistance(), 0.0, "a single point has no length");
    Test.assertEqualMessage(r.windowLocations().size(), 1, "window holds the one point");

    r.locate(FIX_LAT0 + 0.001, FIX_LON0);
    logger.debug("single-point distance = " + r.distanceToRoute());
    Test.assertMessage(approx(r.distanceToRoute(), 111.19, 0.5), "distance to the only point");
    Test.assertMessage(approx(r.distanceRemaining(), 0.0, 0.01), "nothing remains of a point");
    Test.assertMessage(
        approx(r.bearingToRoute(FIX_LAT0 + 0.001, FIX_LON0), 180.0, 0.5),
        "the point is due south"
    );
    return true;
}

(:test)
function route_twoPointRoute(logger as Test.Logger) as Boolean {
    var r = new Core.Route(null);
    r.loadFlat([FIX_LAT0, FIX_LON0, FIX_LAT0 + 0.001, FIX_LON0] as Array<Float>);
    Test.assertEqualMessage(r.pointCount(), 2, "two points");
    Test.assertMessage(approx(r.totalDistance(), 111.19, 0.5), "length of one segment");

    r.locate(FIX_LAT0, FIX_LON0);
    Test.assertMessage(approx(r.distanceRemaining(), 111.19, 0.5), "all of it remains at the start");

    r.locate(FIX_LAT0 + 0.001, FIX_LON0);
    Test.assertMessage(approx(r.distanceRemaining(), 0.0, 0.5), "none of it remains at the end");
    return true;
}

// -- decimation ----------------------------------------------------------------

(:test)
function route_decimationDropsCollinearPoints(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 5.0});
    r.loadFlat(fixtureStraight(50));
    logger.debug("straight 50 -> " + r.pointCount() + " points");
    Test.assertEqualMessage(r.pointCount(), 2, "a straight line needs only its endpoints");
    // Length must survive decimation intact.
    Test.assertMessage(
        approx(r.totalDistance(), 49 * FIX_STEP_M, 1.0),
        "decimation must not change route length, got " + r.totalDistance()
    );
    return true;
}

(:test)
function route_decimationKeepsCorners(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 5.0});
    r.loadFlat(fixtureCorner(30));
    logger.debug("corner fixture -> " + r.pointCount() + " points");
    // Start, corner, end. Anything that drops the corner has lost the route.
    Test.assertEqualMessage(r.pointCount(), 3, "start, corner and end must survive");
    return true;
}

(:test)
function route_toleranceDecidesWhatSurvives(logger as Test.Logger) as Boolean {
    // A zigzag ~7.9 m wide (0.0001 deg lon at 45 N).
    var coarse = new Core.Route({:tolerance => 20.0});
    coarse.loadFlat(fixtureZigzag(41, 0.0001d));

    var fine = new Core.Route({:tolerance => 1.0});
    fine.loadFlat(fixtureZigzag(41, 0.0001d));

    logger.debug("zigzag coarse=" + coarse.pointCount() + " fine=" + fine.pointCount());
    Test.assertEqualMessage(coarse.pointCount(), 2, "a wiggle under tolerance is noise");
    Test.assertMessage(fine.pointCount() > 20, "a wiggle over tolerance is shape");
    return true;
}

(:test)
function route_zeroToleranceKeepsEverything(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 0.0});
    r.loadFlat(fixtureStraight(40));
    Test.assertEqualMessage(r.pointCount(), 40, "zero tolerance must decimate nothing");
    return true;
}

(:test)
function route_maxPointsIsRespected(logger as Test.Logger) as Boolean {
    // The memory backstop: whatever the tolerance says, the budget wins. This
    // is what keeps a dense gravel route inside the 1 MB app limit.
    var r = new Core.Route({:tolerance => 0.5, :maxPoints => 20});
    r.loadFlat(fixtureZigzag(201, 0.0002d));
    logger.debug("budgeted point count = " + r.pointCount());
    Test.assertMessage(
        r.pointCount() <= 20,
        "must not exceed the point budget, got " + r.pointCount()
    );
    Test.assertMessage(r.pointCount() >= 2, "but must keep a usable line");
    return true;
}

// -- windowing -----------------------------------------------------------------

(:test)
function route_windowStartsAtTheBeginning(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 0.0, :windowSize => 100, :windowMargin => 20});
    r.loadFlat(fixtureStraight(500));

    Test.assertEqualMessage(r.pointCount(), 500, "no decimation at zero tolerance");
    Test.assertEqualMessage(r.windowStart(), 0, "window starts at the route start");
    Test.assertEqualMessage(r.windowLocations().size(), 100, "window is the configured size");
    return true;
}

(:test)
function route_windowSmallerThanRouteIsWholeRoute(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 0.0, :windowSize => 100});
    r.loadFlat(fixtureStraight(10));
    Test.assertEqualMessage(r.windowLocations().size(), 10, "a short route is entirely visible");
    return true;
}

(:test)
function route_windowDoesNotChurnWhileTheRiderIsMidWindow(logger as Test.Logger) as Boolean {
    // The UI rebuilds its polyline on every version bump, so a version that
    // ticks every second would defeat the whole point of windowing.
    var r = new Core.Route({:tolerance => 0.0, :windowSize => 100, :windowMargin => 20});
    r.loadFlat(fixtureStraight(500));

    var v0 = r.windowVersion();
    for (var i = 0; i < 40; i++) {
        r.locate(fixtureLatAt(i), FIX_LON0);
    }
    logger.debug("version after 40 mid-window updates: " + v0 + " -> " + r.windowVersion());
    Test.assertEqualMessage(r.windowVersion(), v0, "version must not change mid-window");
    return true;
}

(:test)
function route_windowPagesForwardAtTheBoundary(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 0.0, :windowSize => 100, :windowMargin => 20});
    r.loadFlat(fixtureStraight(500));

    var v0 = r.windowVersion();
    r.locate(fixtureLatAt(10), FIX_LON0);
    Test.assertEqualMessage(r.windowVersion(), v0, "no page while comfortably inside");

    // Index 85 is inside the margin of the window's far edge (99 - 20 = 79).
    r.locate(fixtureLatAt(85), FIX_LON0);
    logger.debug("after paging: start=" + r.windowStart() + " count=" + r.windowCount());
    Test.assertMessage(r.windowVersion() > v0, "crossing the margin must page");
    Test.assertMessage(r.windowStart() > 0, "the window must have moved forward");
    Test.assertEqualMessage(r.windowCount(), 100, "window size is preserved when paging");

    // Most of the window should be ahead of the rider -- that is where you are going.
    var ahead = r.windowStart() + r.windowCount() - 1 - r.nearestIndex();
    var behind = r.nearestIndex() - r.windowStart();
    logger.debug("ahead=" + ahead + " behind=" + behind);
    Test.assertMessage(ahead > behind, "the window must favour the road ahead");
    return true;
}

//! Edge case named in KEV-34: paging at the route's own boundaries. The window
//! must clamp rather than run off either end.
(:test)
function route_windowClampsAtRouteEnd(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 0.0, :windowSize => 100, :windowMargin => 20});
    r.loadFlat(fixtureStraight(500));

    // Walk the whole route, checking the window stays in bounds throughout.
    for (var i = 0; i < 500; i += 5) {
        r.locate(fixtureLatAt(i), FIX_LON0);
        Test.assertMessage(r.windowStart() >= 0, "window start must never go negative");
        Test.assertMessage(
            r.windowStart() + r.windowCount() <= 500,
            "window must never run past the route end"
        );
        Test.assertEqualMessage(r.windowCount(), 100, "window size stays constant");
        Test.assertEqualMessage(
            r.windowLocations().size(), r.windowCount(),
            "the location cache must match the window"
        );
    }

    r.locate(fixtureLatAt(499), FIX_LON0);
    logger.debug("at end: start=" + r.windowStart() + " count=" + r.windowCount());
    Test.assertEqualMessage(r.windowStart() + r.windowCount(), 500, "window ends at the route end");
    Test.assertEqualMessage(r.windowStart(), 400, "and is pinned back from the end");
    return true;
}

(:test)
function route_windowVersionBumpsOnReset(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 0.0, :windowSize => 50});
    r.loadFlat(fixtureStraight(200));
    var v = r.windowVersion();
    r.reset();
    Test.assertMessage(r.windowVersion() > v, "clearing the route must invalidate the polyline");
    Test.assertEqualMessage(r.windowLocations().size(), 0, "and empty the window");
    Test.assertMessage(!r.isLoaded(), "and report no route");
    return true;
}

// -- progress ------------------------------------------------------------------

(:test)
function route_distanceRemainingFallsMonotonically(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 0.0, :windowSize => 100});
    r.loadFlat(fixtureStraight(200));

    var total = r.totalDistance();
    logger.debug("total = " + total + " m");
    Test.assertMessage(approx(total, 199 * FIX_STEP_M, 1.0), "expected ~" + (199 * FIX_STEP_M));

    var previous = total + 1.0;
    for (var i = 0; i < 200; i += 10) {
        r.locate(fixtureLatAt(i), FIX_LON0);
        var rem = r.distanceRemaining();
        Test.assertMessage(rem != null, "remaining must be known once located");
        Test.assertMessage(
            (rem as Float) <= previous,
            "remaining must not increase while riding forward"
        );
        previous = rem as Float;
    }

    r.locate(fixtureLatAt(199), FIX_LON0);
    var atEnd = r.distanceRemaining();
    logger.debug("remaining at the final vertex = " + atEnd);
    Test.assertMessage(approx(atEnd, 0.0, 1.0), "nothing left at the end, got " + atEnd);
    return true;
}

(:test)
function route_relocatesAfterALargeJump(logger as Test.Logger) as Boolean {
    // The nearest-segment search is local for speed; a big jump (a lost fix, or
    // starting mid-route) must still be found by the full rescan.
    var r = new Core.Route({:tolerance => 0.0, :windowSize => 100});
    r.loadFlat(fixtureStraight(500));

    r.locate(fixtureLatAt(5), FIX_LON0);
    Test.assertMessage(r.nearestIndex() <= 6, "starts near the beginning");

    r.locate(fixtureLatAt(450), FIX_LON0);
    logger.debug("after jump, nearest index = " + r.nearestIndex());
    Test.assertMessage(
        r.nearestIndex() >= 448 && r.nearestIndex() <= 450,
        "a full rescan must find the far position, got " + r.nearestIndex()
    );
    Test.assertMessage(approx(r.distanceToRoute(), 0.0, 0.5), "and it is on the line");
    return true;
}

(:test)
function route_offRouteDistanceIsPerpendicular(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 0.0, :windowSize => 100});
    r.loadFlat(fixtureStraight(200));

    // 0.001 deg of longitude at 45 N is ~78.6 m to the east of the line.
    r.locate(fixtureLatAt(50), FIX_LON0 + 0.001);
    logger.debug("perpendicular = " + r.distanceToRoute());
    Test.assertMessage(approx(r.distanceToRoute(), 78.6, 0.5), "expected ~78.6 m");
    Test.assertMessage(
        approx(r.bearingToRoute(fixtureLatAt(50), FIX_LON0 + 0.001), 270.0, 1.0),
        "the route is due west of us"
    );
    return true;
}


//! The failure this exists for: on an out-and-back the finish vertex sits a
//! couple of metres from the start, so an unconstrained nearest-point search
//! can match the *end* of the route on the first fix -- reporting the ride as
//! already complete, at the start line, with no turns left.
(:test)
function route_firstFixPrefersTheStartOfAnOutAndBack(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 0.0, :decimate => false, :windowSize => 100});
    r.loadFlat(fixtureOutAndBack(200, 0.00002d));
    var total = r.totalDistance();

    // Standing at the trailhead, dithering between the two legs.
    r.locate(FIX_LAT0, FIX_LON0 + 0.00001d);

    logger.debug("first-fix index = " + r.nearestIndex()
                 + ", remaining = " + r.distanceRemaining() + " of " + total);
    Test.assertMessage(
        r.nearestIndex() <= 1,
        "a route starts at its start, got index " + r.nearestIndex()
    );
    Test.assertMessage(
        approx(r.distanceRemaining(), total, 50.0),
        "the whole route is still ahead, got " + r.distanceRemaining()
    );
    return true;
}

//! Mid-ride, the same ambiguity is worse: a rescan that snaps to the opposing
//! leg is sticky, because the local search then tracks the wrong leg happily.
//! A rescan may not teleport the rider along the route.
(:test)
function route_rescanWillNotTeleportToTheOpposingLeg(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 0.0, :decimate => false, :windowSize => 100});
    r.loadFlat(fixtureOutAndBack(200, 0.00002d));

    // Established on the outbound leg.
    r.locate(fixtureLatAt(50), FIX_LON0);
    var before = r.distanceTravelled();
    Test.assertMessage(r.nearestIndex() <= 51, "established outbound");

    // Now well off the line, and marginally nearer the return leg than the one
    // we are actually on -- far enough out that the local search gives up.
    r.locate(fixtureLatAt(50), FIX_LON0 + 0.0026d);
    var after = r.distanceTravelled();

    logger.debug("index " + r.nearestIndex() + ", travelled "
                 + before + " -> " + after);
    Test.assertMessage(
        r.nearestIndex() <= 60,
        "must hold the outbound leg, got index " + r.nearestIndex()
    );
    Test.assertMessage(
        approx(after, before, 250.0),
        "progress must not jump, went " + before + " -> " + after
    );
    return true;
}

//! The guard must not block a genuine relocation. A rider who restarts the app
//! 5 km along, or whose fix was wildly wrong, has to be found.
(:test)
function route_rescanStillAcceptsADramaticallyCloserMatch(logger as Test.Logger) as Boolean {
    var r = new Core.Route({:tolerance => 0.0, :decimate => false, :windowSize => 100});
    r.loadFlat(fixtureStraight(500));

    r.locate(fixtureLatAt(5), FIX_LON0);
    r.locate(fixtureLatAt(450), FIX_LON0);

    logger.debug("relocated to index " + r.nearestIndex());
    Test.assertMessage(
        r.nearestIndex() >= 448 && r.nearestIndex() <= 450,
        "a far but exact match must still win, got " + r.nearestIndex()
    );
    Test.assertMessage(approx(r.distanceToRoute(), 0.0, 0.5), "and it is on the line");
    return true;
}

// -- KEV-67: how often the fallback full scan is allowed to run --------------
//
// The threshold on its own made the full scan fire every tick for as long as
// the rider stayed off the route, because its own result was also beyond the
// threshold, so nothing was ever cached. These three fix the *cadence*: hold
// the local match while it is holding up, rescan when it deteriorates, and
// rescan periodically regardless as the safety net.

//! Riding away from the route must not cost a whole-route scan every second.
(:test)
function route_offCourseHoldsTheLocalMatchInsteadOfRescanning(
    logger as Test.Logger
) as Boolean {
    var r = new Core.Route({:tolerance => 0.0, :decimate => false, :windowSize => 100});
    r.loadFlat(fixtureStraight(500));

    r.locate(fixtureLatAt(100), FIX_LON0);
    var before = r.fullScanCount();

    // ~434 m east of the line, and staying there.
    for (var i = 0; i < 9; i += 1) {
        r.locate(fixtureLatAt(100), FIX_LON0 + 0.005d);
    }
    var scans = r.fullScanCount() - before;

    logger.debug("nine off-course updates cost " + scans + " full scans, "
                 + "distance = " + r.distanceToRoute());
    Test.assertMessage(
        scans == 1,
        "only the first tick off course needs the whole route, got " + scans
    );
    // The point of holding the match is speed, not silence: the rider must
    // still be told how far off they are, every tick.
    Test.assertMessage(
        approx(r.distanceToRoute(), 434.0, 60.0),
        "distance off the route is still reported, got " + r.distanceToRoute()
    );
    return true;
}

//! ...but a match that deteriorates has to be rechecked, since that is what a
//! rider who has left the route behind entirely looks like.
(:test)
function route_aMateriallyWorseLocalMatchTriggersARescan(
    logger as Test.Logger
) as Boolean {
    // The safety net is turned off so this measures the worsening trigger and
    // nothing else.
    var r = new Core.Route({
        :tolerance => 0.0, :decimate => false, :windowSize => 100,
        :rescanPeriod => 1000
    });
    r.loadFlat(fixtureStraight(500));

    r.locate(fixtureLatAt(100), FIX_LON0);
    r.locate(fixtureLatAt(100), FIX_LON0 + 0.005d);   // off course, one scan
    var before = r.fullScanCount();

    r.locate(fixtureLatAt(100), FIX_LON0 + 0.005d);   // no worse: no scan
    Test.assertMessage(
        r.fullScanCount() == before,
        "standing still off course must not rescan"
    );

    // Four times as far out: this is no longer the same excursion.
    r.locate(fixtureLatAt(100), FIX_LON0 + 0.02d);
    logger.debug("after worsening, scans = " + (r.fullScanCount() - before)
                 + ", distance = " + r.distanceToRoute());
    Test.assertMessage(
        r.fullScanCount() == before + 1,
        "a match that got materially worse must be rechecked"
    );
    return true;
}

//! And the safety net catches what worsening cannot see: a rider who is no
//! worse off than they were, but is now beside a different part of the route.
(:test)
function route_theFullScanStillRunsPeriodicallyOffCourse(
    logger as Test.Logger
) as Boolean {
    // Worsening is disabled, so only the period can fire.
    var r = new Core.Route({
        :tolerance => 0.0, :decimate => false, :windowSize => 100,
        :rescanWorseFactor => 1000000.0, :rescanPeriod => 5
    });
    r.loadFlat(fixtureStraight(500));

    r.locate(fixtureLatAt(100), FIX_LON0);
    r.locate(fixtureLatAt(100), FIX_LON0 + 0.005d);   // off course, one scan
    var before = r.fullScanCount();

    for (var i = 0; i < 4; i += 1) {
        r.locate(fixtureLatAt(100), FIX_LON0 + 0.005d);
    }
    Test.assertMessage(
        r.fullScanCount() == before,
        "the net must not fire early, got " + (r.fullScanCount() - before)
    );

    r.locate(fixtureLatAt(100), FIX_LON0 + 0.005d);
    logger.debug("scans after the period elapsed = " + (r.fullScanCount() - before));
    Test.assertMessage(
        r.fullScanCount() == before + 1,
        "the whole route must be rechecked once the period elapses"
    );
    return true;
}
