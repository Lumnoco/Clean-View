import Toybox.Lang;
import Toybox.Test;

//! Tests for Core.OffCourse (KEV-35). The point of this class is that it does
//! *not* react to every sample, so most of these tests are about what should
//! not happen.

(:test)
function offCourse_startsOnCourse(logger as Test.Logger) as Boolean {
    var oc = new Core.OffCourse(null);
    Test.assertMessage(!oc.isOffCourse(), "must start on course");
    Test.assertMessage(oc.distance() == null, "with no distance known");
    return true;
}

(:test)
function offCourse_nullClearsRatherThanHolds(logger as Test.Logger) as Boolean {
    // Losing the fix or the route must not leave a stale "off course" alert up.
    var oc = new Core.OffCourse({:enterDistance => 25.0, :enterSamples => 2});
    oc.update(40.0);
    oc.update(40.0);
    Test.assertMessage(oc.isOffCourse(), "should be off course after two far samples");

    oc.update(null);
    Test.assertMessage(!oc.isOffCourse(), "a lost fix must clear the alert");
    Test.assertMessage(oc.distance() == null, "and clear the distance");
    return true;
}

(:test)
function offCourse_requiresConsecutiveSamples(logger as Test.Logger) as Boolean {
    // One wild GPS fix must not trigger anything on its own.
    var oc = new Core.OffCourse({:enterDistance => 25.0, :enterSamples => 3});

    oc.update(100.0);
    Test.assertMessage(!oc.isOffCourse(), "one far sample is not enough");
    oc.update(2.0);
    Test.assertMessage(!oc.isOffCourse(), "and the run resets when it comes back");
    oc.update(100.0);
    oc.update(100.0);
    Test.assertMessage(!oc.isOffCourse(), "two is still not enough");
    oc.update(100.0);
    Test.assertMessage(oc.isOffCourse(), "three consecutive is the threshold");
    return true;
}

//! Edge case named in KEV-35: hysteresis crossing the threshold repeatedly.
//! A position dithering around the entry threshold must not toggle the alert.
(:test)
function offCourse_doesNotFlapAroundTheThreshold(logger as Test.Logger) as Boolean {
    var oc = new Core.OffCourse({
        :enterDistance => 25.0, :exitDistance => 12.0,
        :enterSamples => 3, :exitSamples => 2
    });

    // Dither either side of 25 m, as GPS noise does on a road that runs close
    // to the route. Never three in a row above, so never off course.
    var flips = 0;
    var last = oc.isOffCourse();
    for (var i = 0; i < 40; i++) {
        oc.update((i % 2 == 0) ? 26.0 : 24.0);
        if (oc.isOffCourse() != last) { flips += 1; }
        last = oc.isOffCourse();
    }
    logger.debug("flips while dithering at the threshold: " + flips);
    Test.assertEqualMessage(flips, 0, "dithering at the entry threshold must not toggle");
    Test.assertMessage(!oc.isOffCourse(), "and must leave us on course");
    return true;
}

//! The harder flap case: genuinely off course, then dithering just under the
//! *entry* threshold. Without split thresholds this would toggle every sample;
//! with them, nothing happens until we get properly close again.
(:test)
function offCourse_staysOffUntilProperlyBack(logger as Test.Logger) as Boolean {
    var oc = new Core.OffCourse({
        :enterDistance => 25.0, :exitDistance => 12.0,
        :enterSamples => 3, :exitSamples => 2
    });

    oc.update(60.0);
    oc.update(60.0);
    oc.update(60.0);
    Test.assertMessage(oc.isOffCourse(), "off course after three far samples");

    // 20 m is inside the entry threshold but outside the exit threshold.
    for (var i = 0; i < 20; i++) {
        oc.update(20.0);
        Test.assertMessage(oc.isOffCourse(), "20 m is not back on course");
    }

    oc.update(8.0);
    Test.assertMessage(oc.isOffCourse(), "one close sample is not enough to clear");
    oc.update(8.0);
    Test.assertMessage(!oc.isOffCourse(), "two close samples clears it");
    return true;
}

(:test)
function offCourse_returningIsEasierThanLeaving(logger as Test.Logger) as Boolean {
    // A late "you are back" is an annoyance; a late "you are off" sends you the
    // wrong way. So the return path must not be slower than the exit path.
    var oc = new Core.OffCourse(null);
    var samples = 0;
    while (!oc.isOffCourse() && samples < 20) {
        oc.update(200.0);
        samples += 1;
    }
    var toLeave = samples;

    samples = 0;
    while (oc.isOffCourse() && samples < 20) {
        oc.update(0.0);
        samples += 1;
    }
    var toReturn = samples;

    logger.debug("samples to leave=" + toLeave + " to return=" + toReturn);
    Test.assertMessage(toLeave < 20 && toReturn < 20, "both transitions must happen");
    Test.assertMessage(toReturn <= toLeave, "returning must not be slower than leaving");
    return true;
}

(:test)
function offCourse_degenerateThresholdsAreCorrected(logger as Test.Logger) as Boolean {
    // An exit threshold at or above the entry threshold is not hysteresis; the
    // constructor should quietly repair it rather than ship a flapping alert.
    var oc = new Core.OffCourse({
        :enterDistance => 20.0, :exitDistance => 50.0,
        :enterSamples => 1, :exitSamples => 1
    });
    oc.update(30.0);
    Test.assertMessage(oc.isOffCourse(), "30 m is past the 20 m entry threshold");
    oc.update(15.0);
    Test.assertMessage(oc.isOffCourse(), "15 m must not clear a repaired 10 m exit threshold");
    oc.update(5.0);
    Test.assertMessage(!oc.isOffCourse(), "5 m does clear it");
    return true;
}


//! The contract Alerts depends on, pinned end to end.
//!
//! `Alerts` suppresses the back-on-course chime on a null distance, and that is
//! only correct if core really does report (off = false, distance = null) when
//! the fix drops while off course -- not (true, null). An alert test alone
//! cannot prove that; this drives the real path through RideState.
(:test)
function offCourse_lostFixReportsNotOffWithNoDistance(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(true);
    s.loadRoute(fixtureStraight(200), {:tolerance => 0.0, :windowSize => 100});

    // Well off the line, for long enough to trip the hysteresis.
    for (var i = 0; i < 6; i++) {
        s.updateFrom(fixtureLatAt(50), FIX_LON0 + 0.001d, 8.0);
    }
    Test.assertMessage(s.isOffCourse(), "should be off course after a run of far samples");
    Test.assertMessage(s.offCourseDistance() != null, "with a distance to show");

    // Fix drops.
    s.updateFrom(null, null, 8.0);
    logger.debug("after dropout: off = " + s.isOffCourse()
                 + ", distance = " + s.offCourseDistance());
    Test.assertMessage(
        !s.isOffCourse(),
        "core clears the flag on a null -- Alerts must not read that as a return"
    );
    Test.assertMessage(s.offCourseDistance() == null, "and reports no distance");
    return true;
}

//! A lost fix must stop the turn banner, not freeze it.
//!
//! `Route._hasFix` was only ever cleared by `reset()`, so `distanceTravelled()`
//! kept returning the last projection and the cue sheet kept reporting a
//! distance to a turn the rider might already have ridden through. The screen
//! was honest everywhere except the one panel a rider acts on.
(:test)
function route_lostFixStopsTheTurnBanner(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRoute(fixtureStraight(200), {:tolerance => 0.0, :windowSize => 100});
    s.loadCues([
        { "d" => 1200.0, "t" => Core.TURN_RIGHT, "n" => "Rocky Ridge Rd" }
    ] as Array);

    s.updateFrom(fixtureLatAt(50), FIX_LON0, 8.0);
    var before = s.nextTurnDistance();
    logger.debug("with a fix, next turn = " + before);
    Test.assertMessage(before != null, "a located rider has a turn distance");

    s.updateFrom(null, null, 8.0);
    logger.debug("after the fix drops, next turn = " + s.nextTurnDistance());
    Test.assertMessage(s.nextTurnDistance() == null,
        "a lost fix must clear the turn distance, not hold the last one");
    Test.assertMessage(s.distanceRemaining() == null, "and distance remaining stays null");

    // And it comes back when the fix does.
    s.updateFrom(fixtureLatAt(50), FIX_LON0, 8.0);
    Test.assertMessage(s.nextTurnDistance() != null, "recovers when the fix returns");
    return true;
}

// -- KEV-98: does being *far* off still report as off course? ----------------
//
// Filed after the off-course band would not appear in the demo with the rider
// displaced 334 m from its own route. These three tests separate the ways a
// rider can end up far from the line, because they exercise different paths:
// a first fix has no previous index to search around, a teleport crosses the
// KEV-62 rescan guards in one sample, and walking off never triggers a rescan
// at all.

//! The case the alert exists for. Hundreds of metres off, from the very first
//! fix, with no prior match to search around.
(:test)
function offCourse_firstFixFarFromTheRouteIsOffCourse(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRoute(fixtureStraight(200), {:tolerance => 0.0, :windowSize => 100});

    // ~434 m east of a north-south line: not a GPS error, a wrong turn.
    for (var i = 0; i < 6; i++) {
        s.updateFrom(fixtureLatAt(50), FIX_LON0 + 0.005d, 8.0);
    }

    logger.debug("first fix far off: off = " + s.isOffCourse()
                 + ", distance = " + s.offCourseDistance());
    Test.assertMessage(s.isOffCourse(), "a rider 434 m off the line is off course");
    Test.assertMessage(s.offCourseDistance() != null, "and the distance must be known");
    Test.assertMessage(
        approx(s.offCourseDistance(), 434.0, 60.0),
        "and roughly right, not merely non-null"
    );
    return true;
}

//! On the route, then a long way off in a single sample.
//!
//! This is the shape the KEV-62 guards exist to reject: `acceptRescan` refuses
//! a full-scan result that moves `distanceTravelled()` by more than 250 m in
//! one update. Rejecting the *match* must not turn into reporting the rider as
//! on course -- the guard protects where you are along the route, and says
//! nothing about how far from it you are.
(:test)
function offCourse_teleportingOffTheRouteIsStillOffCourse(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRoute(fixtureStraight(200), {:tolerance => 0.0, :windowSize => 100});

    // Establish a confident match on the line first.
    for (var i = 0; i < 5; i++) {
        s.updateFrom(fixtureLatAt(20 + i), FIX_LON0, 8.0);
    }
    Test.assertMessage(!s.isOffCourse(), "on the line to begin with");

    // One sample, 434 m away.
    for (var i = 0; i < 6; i++) {
        s.updateFrom(fixtureLatAt(25), FIX_LON0 + 0.005d, 8.0);
    }

    logger.debug("after teleport: off = " + s.isOffCourse()
                 + ", distance = " + s.offCourseDistance());
    Test.assertMessage(s.isOffCourse(), "still off course after a jump");
    Test.assertMessage(s.offCourseDistance() != null, "with a distance");
    return true;
}

//! Riding away from the line gradually, as a rider who misses a junction does.
//! Every intermediate distance must be reported, and the alert must latch on
//! well before the end of the walk.
(:test)
function offCourse_ridingAwayGraduallyIsOffCourse(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.loadRoute(fixtureStraight(200), {:tolerance => 0.0, :windowSize => 100});

    for (var i = 0; i < 5; i++) {
        s.updateFrom(fixtureLatAt(20 + i), FIX_LON0, 8.0);
    }

    var trippedAt = null;
    for (var i = 1; i <= 60; i++) {
        // ~8.7 m further off per sample, riding north-east away from the line.
        s.updateFrom(fixtureLatAt(25 + i), FIX_LON0 + (i * 0.0001d), 8.0);
        if (trippedAt == null && s.isOffCourse()) { trippedAt = i; }
    }

    logger.debug("gradual: tripped at sample " + trippedAt
                 + ", final distance = " + s.offCourseDistance());
    Test.assertMessage(trippedAt != null, "riding away from the route must trip the alert");
    Test.assertMessage(s.isOffCourse(), "and it must still be off course at 500 m out");
    Test.assertMessage(s.offCourseDistance() != null, "with a distance the whole way");
    return true;
}
