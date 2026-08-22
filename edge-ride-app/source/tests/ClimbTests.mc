import Toybox.Lang;
import Toybox.Test;

//! Tests for climb detection and the route-total getter (KEV-36, KEV-48).
//!
//! The fixtures in RouteFixtures.mc all carry synthetic altitude noise, because
//! a clean profile hides the failure that actually matters: rolling ground
//! being reported as a string of climbs.
//!
//! Remember `Test.assertEqual*` cannot take null -- assert nullness with
//! `Test.assert(x == null)`.

// -- degenerate input ----------------------------------------------------------

(:test)
function climb_routeWithoutElevationDegradesGracefully(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRoute(fixtureStraight(200), {:tolerance => 0.0});
    s.updateFrom(fixtureLatAt(10), FIX_LON0, 8.0);

    Test.assertMessage(!s.hasElevationProfile(), "a route without altitude has no profile");
    Test.assertMessage(!s.inClimb(), "and cannot be in a climb");
    Test.assertMessage(s.currentGrade() == null, "no gradient without altitude");
    Test.assertMessage(s.climbDistanceRemaining() == null, "no summit to be short of");
    Test.assertMessage(s.climbAscentRemaining() == null, "nor any ascent left");
    Test.assertMessage(s.distanceToNextClimb() == null, "nor a next climb");
    Test.assertMessage(s.currentClimb() == null, "nor a current climb");
    Test.assertEqualMessage(s.climbs().size(), 0, "and no climbs at all");
    return true;
}

(:test)
function climb_emptyRouteIsSafe(logger as Test.Logger) as Boolean {
    var r = new Core.Route(null);
    r.loadFlatWithElevation([] as Array<Float>);
    var p = r.climbProfile();

    Test.assertMessage(!r.hasElevation(), "nothing loaded, nothing to profile");
    Test.assertEqualMessage(p.climbCount(), 0, "no climbs");
    Test.assertMessage(p.currentGrade() == null, "no gradient");
    Test.assertMessage(p.elevationAt(0.0) == null, "no altitude anywhere");
    Test.assertMessage(p.gradeAt(0.0) == null, "nor a gradient anywhere");

    // Locating against nothing, with and without a position, must not throw.
    p.locate(null);
    p.locate(500.0);
    Test.assertMessage(!p.inClimb(), "still not climbing");
    Test.assertMessage(p.climbAscentRemaining() == null, "still nothing to climb");
    return true;
}

(:test)
function climb_gettersAreSafeBeforeAnyUpdate(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRouteWithElevation(fixtureRouteWithProfile(fixtureEleSingleClimb()), null);

    // No fix yet: nothing about the *rider* is known...
    Test.assertMessage(!s.inClimb(), "no position, no climb");
    Test.assertMessage(s.currentGrade() == null, "no position, no gradient");
    Test.assertMessage(s.climbDistanceRemaining() == null, "no position, no summit distance");
    Test.assertMessage(s.distanceToNextClimb() == null, "no position, no warning distance");

    // ...but the route's climbs are known the moment it loads, which is the
    // point of detecting them from the profile rather than from live altitude.
    Test.assertMessage(s.hasElevationProfile(), "the profile exists before the ride starts");
    Test.assertEqualMessage(s.climbs().size(), 1, "and its climbs are already known");
    return true;
}

// -- segmentation --------------------------------------------------------------

(:test)
function climb_flatProfileHasNoClimbs(logger as Test.Logger) as Boolean {
    var r = new Core.Route(null);
    r.loadFlatWithElevation(fixtureRouteWithProfile(fixtureEleFlat(400)));
    logger.debug("flat profile climbs: " + r.climbProfile().climbCount());
    Test.assertMessage(r.hasElevation(), "the profile loaded");
    Test.assertEqualMessage(r.climbProfile().climbCount(), 0, "level ground has no climbs");
    return true;
}

(:test)
function climb_findsOneCleanClimbWithCorrectBounds(logger as Test.Logger) as Boolean {
    // 1 km flat, 2 km at 6 % (120 m of ascent), 1 km flat.
    var r = new Core.Route(null);
    r.loadFlatWithElevation(fixtureRouteWithProfile(fixtureEleSingleClimb()));
    var climbs = r.climbProfile().climbs();

    Test.assertEqualMessage(climbs.size(), 1, "exactly one climb, got " + climbs.size());
    var c = climbs[0];
    logger.debug("climb " + c.startDistance + " -> " + c.endDistance
        + " ascent " + c.ascent + " avg " + c.avgGrade + "%");

    // Smoothing rounds the shoulders of the climb, so the bounds land within
    // about a smoothing window of the true 1000 m / 3000 m.
    Test.assertMessage(approx(c.startDistance, 1000.0, 120.0), "starts near 1 km");
    Test.assertMessage(approx(c.endDistance, 3000.0, 120.0), "ends near 3 km");
    Test.assertMessage(approx(c.ascent, 120.0, 15.0), "about 120 m of ascent, got " + c.ascent);
    Test.assertMessage(approx(c.avgGrade, 6.0, 1.0), "averaging about 6 %, got " + c.avgGrade);
    Test.assertMessage(c.maxGrade >= c.avgGrade, "the steepest sample is at least the average");

    // The gradient profile the UI draws: one gradient per step, one altitude per
    // fence post.
    Test.assertMessage(c.sampleStep > 0.0, "a sample step is published");
    Test.assertMessage(c.grades.size() > 0, "with gradient samples to draw");
    Test.assertEqualMessage(
        c.elevations.size(), c.grades.size() + 1,
        "one more altitude than gradient"
    );
    return true;
}

(:test)
function climb_rollingTerrainIsNotOverSegmented(logger as Test.Logger) as Boolean {
    // Six kilometres of genuine undulation with no net gain. Naive thresholding
    // finds a dozen "climbs" here.
    var r = new Core.Route(null);
    r.loadFlatWithElevation(fixtureRouteWithProfile(fixtureEleRolling()));
    logger.debug("rolling climbs: " + r.climbProfile().climbCount());
    Test.assertEqualMessage(r.climbProfile().climbCount(), 0, "rollers are not climbs");
    return true;
}

(:test)
function climb_bigRollersAreStillNotClimbs(logger as Test.Logger) as Boolean {
    // Harder case: eight rises of ~29 m at ~7 % over 400 m. Each passes a
    // length-and-gradient test on its own; the difficulty score is what
    // rejects them.
    var r = new Core.Route(null);
    r.loadFlatWithElevation(fixtureRouteWithProfile(fixtureEleBigRollers()));
    var n = r.climbProfile().climbCount();
    logger.debug("big roller climbs: " + n);
    Test.assertMessage(n <= 1, "8 km of rollers must not shatter into climbs, got " + n);
    return true;
}

(:test)
function climb_falseFlatMergesIntoOneClimb(logger as Test.Logger) as Boolean {
    // 800 m at 6 %, a 60 m false flat, 800 m at 6 %. One climb.
    var r = new Core.Route(null);
    r.loadFlatWithElevation(fixtureRouteWithProfile(fixtureEleFalseFlat()));
    var climbs = r.climbProfile().climbs();
    Test.assertEqualMessage(climbs.size(), 1, "a two-step climb is one climb, got " + climbs.size());

    var c = climbs[0];
    logger.debug("merged climb " + c.startDistance + " -> " + c.endDistance + " ascent " + c.ascent);
    Test.assertMessage(c.length() > 1500.0, "spanning both steps, got " + c.length());
    Test.assertMessage(approx(c.ascent, 96.0, 15.0), "with both steps' ascent, got " + c.ascent);
    return true;
}

(:test)
function climb_survivesDecimation(logger as Test.Logger) as Boolean {
    // Douglas-Peucker judges shape in plan view only: this route is dead
    // straight, so it decimates to two points and every intermediate summit
    // would be lost if the profile were built from the decimated vertices.
    var r = new Core.Route({:tolerance => 8.0});
    r.loadFlatWithElevation(fixtureRouteWithProfile(fixtureEleSingleClimb()));
    logger.debug("decimated to " + r.pointCount() + " points, climbs " + r.climbProfile().climbCount());
    Test.assertEqualMessage(r.pointCount(), 2, "a straight line keeps only its endpoints");
    Test.assertEqualMessage(r.climbProfile().climbCount(), 1, "the climb survives anyway");
    return true;
}

// -- riding the climb ----------------------------------------------------------

(:test)
function climb_warnsBeforeTheClimbStarts(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRouteWithElevation(fixtureRouteWithProfile(fixtureEleSingleClimb()), null);
    s.updateFrom(fixtureLatAt(0), FIX_LON0, 8.0);

    Test.assertMessage(!s.inClimb(), "the first kilometre is flat");
    Test.assertMessage(s.climbDistanceRemaining() == null, "so nothing to the summit");
    var toNext = s.distanceToNextClimb();
    logger.debug("distance to next climb from the start: " + toNext);
    Test.assertMessage(toNext != null, "but the climb ahead is known");
    Test.assertMessage(approx(toNext, 1000.0, 150.0), "about a kilometre away, got " + toNext);

    var next = s.nextClimb();
    Test.assertMessage(next != null, "and the climb itself is available to preview");
    Test.assertMessage(
        approx((next as Core.Climb).ascent, 120.0, 15.0),
        "with the ascent it will cost"
    );

    // Past the summit there is nothing left to warn about.
    s.updateFrom(fixtureLatAt(340), FIX_LON0, 8.0);
    Test.assertMessage(!s.inClimb(), "past the summit and back on the flat");
    Test.assertMessage(s.nextClimb() == null, "with no further climb on this route");
    Test.assertMessage(s.distanceToNextClimb() == null, "and no distance to one");
    return true;
}

(:test)
function climb_remainingAscentFallsMonotonically(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRouteWithElevation(fixtureRouteWithProfile(fixtureEleSingleClimb()), null);

    var lastAscent = null;
    var lastDistance = null;
    var samplesInClimb = 0;
    var maxAscent = 0.0;

    for (var i = 0; i < 361; i++) {
        s.updateFrom(fixtureLatAt(i), FIX_LON0, 8.0);
        if (!s.inClimb()) {
            lastAscent = null;
            lastDistance = null;
            continue;
        }
        samplesInClimb += 1;

        var asc = s.climbAscentRemaining();
        var dist = s.climbDistanceRemaining();
        Test.assertMessage(asc != null, "ascent remaining is known while climbing, i=" + i);
        Test.assertMessage(dist != null, "so is distance to the summit, i=" + i);
        var a = asc as Float;
        var d = dist as Float;
        Test.assertMessage(a >= 0.0, "ascent remaining never goes negative, i=" + i);
        Test.assertMessage(d >= 0.0, "nor distance to the summit, i=" + i);
        if (a > maxAscent) { maxAscent = a; }

        if (lastAscent != null) {
            Test.assertMessage(
                a <= (lastAscent as Float) + 0.01,
                "ascent remaining must not rise while climbing, i=" + i
                    + ": " + lastAscent + " -> " + a
            );
            Test.assertMessage(
                d <= (lastDistance as Float) + 0.01,
                "nor distance to the summit, i=" + i
            );
        }
        lastAscent = a;
        lastDistance = d;
    }

    logger.debug("samples in climb: " + samplesInClimb + ", peak ascent remaining " + maxAscent);
    Test.assertMessage(samplesInClimb > 100, "the 2 km climb should span many samples");
    Test.assertMessage(approx(maxAscent, 120.0, 15.0), "the whole climb at its foot, got " + maxAscent);
    return true;
}

(:test)
function climb_gradeTracksTheRoad(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRouteWithElevation(fixtureRouteWithProfile(fixtureEleSingleClimb()), null);

    // 400 m in: flat ground.
    s.updateFrom(fixtureLatAt(36), FIX_LON0, 8.0);
    var flatGrade = s.currentGrade();
    logger.debug("grade on the flat: " + flatGrade);
    Test.assertMessage(flatGrade != null, "gradient is derived, not read from Activity.Info");
    Test.assertMessage(approx(flatGrade, 0.0, 1.5), "about level, got " + flatGrade);

    // 2 km in: mid-climb.
    s.updateFrom(fixtureLatAt(180), FIX_LON0, 8.0);
    var climbGrade = s.currentGrade();
    logger.debug("grade mid-climb: " + climbGrade);
    Test.assertMessage(approx(climbGrade, 6.0, 1.5), "about 6 %, got " + climbGrade);
    Test.assertMessage(s.inClimb(), "and we are in the climb");

    // 3.6 km in: over the top, back on the flat.
    s.updateFrom(fixtureLatAt(324), FIX_LON0, 8.0);
    logger.debug("grade past the summit: " + s.currentGrade());
    Test.assertMessage(approx(s.currentGrade(), 0.0, 1.5), "level again past the summit");
    Test.assertMessage(!s.inClimb(), "and out of the climb");
    return true;
}

(:test)
function climb_progressRunsFromZeroToOne(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRouteWithElevation(fixtureRouteWithProfile(fixtureEleSingleClimb()), null);

    s.updateFrom(fixtureLatAt(0), FIX_LON0, 8.0);
    Test.assertMessage(s.climbProgress() == null, "no progress through a climb we are not on");

    s.updateFrom(fixtureLatAt(180), FIX_LON0, 8.0);
    var p = s.climbProgress();
    logger.debug("progress mid-climb: " + p);
    Test.assertMessage(p != null, "progress is known while climbing");
    Test.assertMessage((p as Float) > 0.2 && (p as Float) < 0.8, "and is mid-climb, got " + p);
    return true;
}

// -- route edges ---------------------------------------------------------------

(:test)
function climb_routeThatStartsOnAClimb(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRouteWithElevation(fixtureRouteWithProfile(fixtureEleStartsOnClimb()), null);
    Test.assertEqualMessage(s.climbs().size(), 1, "one climb from the start line");

    s.updateFrom(fixtureLatAt(0), FIX_LON0, 0.0);
    logger.debug("at the start: inClimb=" + s.inClimb()
        + " ascent=" + s.climbAscentRemaining() + " progress=" + s.climbProgress());
    Test.assertMessage(s.inClimb(), "the ride begins on the climb");
    Test.assertMessage(approx(s.climbProgress(), 0.0, 0.05), "at the very foot of it");
    Test.assertMessage(
        approx(s.climbAscentRemaining(), 105.0, 15.0),
        "with all of its ascent to come, got " + s.climbAscentRemaining()
    );
    return true;
}

(:test)
function climb_routeThatEndsMidClimb(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRouteWithElevation(fixtureRouteWithProfile(fixtureEleEndsOnClimb()), null);
    Test.assertEqualMessage(s.climbs().size(), 1, "one climb to the finish");

    s.updateFrom(fixtureLatAt(249), FIX_LON0, 4.0);
    logger.debug("at the finish: inClimb=" + s.inClimb()
        + " toSummit=" + s.climbDistanceRemaining()
        + " ascent=" + s.climbAscentRemaining());
    Test.assertMessage(s.inClimb(), "a summit finish is still a climb at the line");
    Test.assertMessage(
        approx(s.climbDistanceRemaining(), 0.0, 30.0),
        "with nothing left to it, got " + s.climbDistanceRemaining()
    );
    Test.assertMessage(
        approx(s.climbAscentRemaining(), 0.0, 5.0),
        "nor any ascent, got " + s.climbAscentRemaining()
    );
    return true;
}

// -- demo mode -----------------------------------------------------------------

(:test)
function climb_demoModeStillFeedsTheUi(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(true);
    Test.assertMessage(s.inClimb(), "demo mode claims a climb so layouts can be built");
    Test.assertMessage(s.currentGrade() != null, "with a gradient");
    Test.assertMessage(s.climbAscentRemaining() != null, "and an ascent");
    var c = s.currentClimb();
    Test.assertMessage(c != null, "and a climb object to draw a profile from");
    Test.assertMessage((c as Core.Climb).grades.size() > 0, "which carries gradient samples");
    Test.assertMessage(s.routeTotalDistance() != null, "and a plausible route length");
    return true;
}

(:test)
function climb_realProfileBeatsDemoValues(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(true);
    s.loadRouteWithElevation(fixtureRouteWithProfile(fixtureEleFlat(400)), null);
    s.updateFrom(fixtureLatAt(10), FIX_LON0, 8.0);

    Test.assertMessage(!s.inClimb(), "a real flat profile overrides the demo climb");
    Test.assertMessage(s.climbDistanceRemaining() == null, "and its demo distance");
    Test.assertMessage(s.currentClimb() == null, "and its demo climb object");
    Test.assertMessage(s.currentGrade() != null, "but the real gradient is still reported");
    return true;
}

// -- KEV-48: route total -------------------------------------------------------

(:test)
function route_totalDistanceIsKnownBeforeTheRideStarts(logger as Test.Logger) as Boolean {
    // The UI used to derive this as remaining + elapsed, which is wrong on the
    // start line (elapsed is zero, so "total" collapsed to "remaining") and
    // drifts afterwards, because elapsed is odometer distance.
    var s = new Core.RideState(false);
    Test.assertMessage(s.routeTotalDistance() == null, "no route, no total");

    s.loadRoute(fixtureStraight(200), {:tolerance => 0.0});
    var total = s.routeTotalDistance();
    logger.debug("route total before any update: " + total);
    Test.assertMessage(total != null, "the total is known as soon as the route loads");
    Test.assertMessage(
        approx(total, 199 * FIX_STEP_M, 1.0),
        "and equals the route length, got " + total
    );

    // It must not move while riding, even as remaining falls.
    for (var i = 0; i < 100; i++) {
        s.updateFrom(fixtureLatAt(i), FIX_LON0, 8.0);
    }
    logger.debug("after riding: total " + s.routeTotalDistance() + " remaining " + s.distanceRemaining());
    Test.assertMessage(
        approx(s.routeTotalDistance(), (total as Float), 0.01),
        "the total is fixed by the route, not by progress"
    );
    Test.assertMessage(
        (s.distanceRemaining() as Float) < (total as Float),
        "while the remaining distance has fallen"
    );
    return true;
}
