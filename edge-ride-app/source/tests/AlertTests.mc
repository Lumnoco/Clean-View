import Toybox.Lang;
import Toybox.Test;

//! Tests for Alerts (KEV-44).
//!
//! These assert on `lastEvents()` rather than on sound, and run the alert
//! object silent. What matters is *when* a tone is decided on; which tone comes
//! out is a one-line mapping, and a test that played it would only be able to
//! check that the simulator did not throw.
//!
//! Most of these are about what must NOT fire. An alert that cries wolf is
//! worse than no alert at all, because the rider stops hearing all of them.

function silentAlerts(options as Dictionary) as Alerts {
    options.put(:silent, true);
    return new Alerts(options);
}

function allAlerts() as Alerts {
    return silentAlerts({
        :gear => true, :radar => true, :offCourse => true, :climb => true,
        :climbWarnAt => 805
    });
}

//! No gear data, no climb, on course, no radar reporting: the quiet case.
function idle(a as Alerts) as Void {
    a.updateFrom(false, null, false, null, null, null, null, null);
}

function fired(a as Alerts, event as Number) as Boolean {
    return (a.lastEvents() & event) != 0;
}

// -- off course ---------------------------------------------------------------

(:test)
function alerts_offCourseFiresOnceOnTheTransition(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    idle(a);

    a.updateFrom(true, 30.0, false, null, null, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_OFF_COURSE), "must alert when core says off course");

    // Core has already applied hysteresis, so staying off is not news.
    a.updateFrom(true, 30.0, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "must not repeat while merely off course");
    a.updateFrom(true, 31.0, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "nor for a metre of drift");
    return true;
}

//! The escalation is the reason this alert is allowed to speak twice: the first
//! tone is the one most likely to be lost under wind noise, and being 100 m off
//! is a different fact from being 25 m off.
(:test)
function alerts_offCourseReAlertsOnlyAsItWorsens(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    idle(a);

    a.updateFrom(true, 25.0, false, null, null, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_OFF_COURSE), "first alert at 25 m");

    a.updateFrom(true, 49.0, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "just short of double is not news");

    a.updateFrom(true, 50.0, false, null, null, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_OFF_COURSE_WORSE), "double the error re-alerts");

    a.updateFrom(true, 80.0, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "and the bar has moved to 100 m");

    a.updateFrom(true, 100.0, false, null, null, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_OFF_COURSE_WORSE), "which the next doubling clears");
    return true;
}

//! A long detour must cost a handful of tones, not one per second.
(:test)
function alerts_offCourseDoesNotNagOnALongDetour(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    idle(a);

    // Ride 3 km away from the route at 8 m/s, alerting all the way.
    var tones = 0;
    var d = 25.0;
    for (var i = 0; i < 375; i++) {
        a.updateFrom(true, d, false, null, null, null, null, null);
        if (a.lastEvents() != Alerts.EVENT_NONE) { tones += 1; }
        d += 8.0;
    }
    logger.debug("tones over a 3 km detour = " + tones);
    Test.assertMessage(tones <= 8, "a long detour must not become nagging, got " + tones);
    Test.assertMessage(tones >= 5, "but it must keep saying so, got " + tones);
    return true;
}

(:test)
function alerts_backOnCourseFiresOnce(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    idle(a);
    a.updateFrom(true, 30.0, false, null, null, null, null, null);

    a.updateFrom(false, 5.0, false, null, null, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_BACK_ON_COURSE), "must say when you are back on");

    a.updateFrom(false, 5.0, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "and then be quiet");
    return true;
}

//! Losing the fix, or the route, clears core's off-course state. That must not
//! read as "back on course" -- but it also must not leave the escalation armed.
(:test)
function alerts_lostFixDoesNotEscalate(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    idle(a);
    a.updateFrom(true, 30.0, false, null, null, null, null, null);

    // Off course, but no distance known this second.
    a.updateFrom(true, null, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "a missing distance says nothing");

    a.updateFrom(true, 40.0, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "and must not look like an escalation");
    return true;
}

//! The shape core *actually* emits when the fix drops.
//!
//! `Core.OffCourse.update(null)` clears its flag -- correctly, since it cannot
//! claim a distance it does not have -- so the input here is (false, null), not
//! (true, null). Reading that cleared flag as a transition played the cheerful
//! back-on-course chime at a rider who had just lost GPS while lost. Being on
//! the route can only be proven by a real distance.
(:test)
function alerts_lostFixWhileOffCourseIsNotBackOnCourse(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    idle(a);
    a.updateFrom(true, 30.0, false, null, null, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_OFF_COURSE), "off course first");

    // Tree tunnel: no fix, so core reports not-off-course with no distance.
    a.updateFrom(false, null, false, null, null, null, null, null);
    Test.assertEqualMessage(
        a.lastEvents(), Alerts.EVENT_NONE, "a lost fix is not a return to the route"
    );

    a.updateFrom(false, null, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "and stays quiet");

    // Fix returns, still off course. Nothing changed, so nothing to say.
    a.updateFrom(true, 32.0, false, null, null, null, null, null);
    Test.assertEqualMessage(
        a.lastEvents(), Alerts.EVENT_NONE, "still off course is not a new event"
    );

    // Actually back on the route, with a distance to prove it.
    a.updateFrom(false, 4.0, false, null, null, null, null, null);
    Test.assertMessage(
        fired(a, Alerts.EVENT_BACK_ON_COURSE), "a real return must still be announced"
    );
    return true;
}

//! The escalation baseline must survive a dropout rather than re-arming: a
//! rider who was 30 m off and comes back into signal 40 m off has drifted, not
//! doubled.
(:test)
function alerts_dropoutDoesNotResetTheEscalationBaseline(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    idle(a);
    a.updateFrom(true, 30.0, false, null, null, null, null, null);
    a.updateFrom(false, null, false, null, null, null, null, null);

    a.updateFrom(true, 45.0, false, null, null, null, null, null);
    Test.assertEqualMessage(
        a.lastEvents(), Alerts.EVENT_NONE, "45 m is not double 30 m"
    );

    a.updateFrom(true, 61.0, false, null, null, null, null, null);
    Test.assertMessage(
        fired(a, Alerts.EVENT_OFF_COURSE_WORSE), "but doubling still escalates"
    );
    return true;
}

(:test)
function alerts_offCourseCanBeTurnedOff(logger as Test.Logger) as Boolean {
    var a = silentAlerts({:offCourse => false, :climb => true, :climbWarnAt => 805});
    idle(a);
    a.updateFrom(true, 30.0, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "disabled means silent");
    a.updateFrom(false, 2.0, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "at both ends");
    return true;
}

// -- climbs -------------------------------------------------------------------

(:test)
function alerts_climbAheadFiresOncePerClimb(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    idle(a);

    a.updateFrom(false, null, false, 1200.0, 12000.0, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "1200 m out is beyond the warning");

    a.updateFrom(false, null, false, 800.0, 12000.0, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_CLIMB_AHEAD), "inside 805 m must warn");

    a.updateFrom(false, null, false, 700.0, 12000.0, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "and only once for that climb");

    // A second climb, further along, is a new fact.
    a.updateFrom(false, null, false, 400.0, 21000.0, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_CLIMB_AHEAD), "the next climb warns on its own");
    return true;
}

//! Riding at the exact warning distance -- a false flat before a ramp, GPS
//! noise -- must not ring a bell every second.
(:test)
function alerts_climbAheadDoesNotDitherAtTheThreshold(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    idle(a);

    var tones = 0;
    for (var i = 0; i < 30; i++) {
        var away = (i % 2 == 0) ? 800.0 : 810.0;
        a.updateFrom(false, null, false, away, 12000.0, null, null, null);
        if (a.lastEvents() != Alerts.EVENT_NONE) { tones += 1; }
    }
    Test.assertEqualMessage(tones, 1, "one warning, however the distance dithers");
    return true;
}

(:test)
function alerts_climbWarnAtZeroDisablesTheWarning(logger as Test.Logger) as Boolean {
    var a = silentAlerts({:climb => true, :climbWarnAt => 0});
    idle(a);
    a.updateFrom(false, null, false, 10.0, 12000.0, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "0 means off, as in the settings list");
    return true;
}

(:test)
function alerts_summitFiresWhenTheClimbEnds(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    idle(a);

    a.updateFrom(false, null, true, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "starting a climb is not a summit");
    a.updateFrom(false, null, true, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "nor is being in one");

    a.updateFrom(false, null, false, null, null, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_SUMMIT), "cresting it is");

    a.updateFrom(false, null, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "once");
    return true;
}

//! Starting the app already on a descent must not sound a summit.
(:test)
function alerts_summitDoesNotFireForTheStartupSample(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    a.updateFrom(false, null, true, null, null, null, null, null);
    a.updateFrom(false, null, false, null, null, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_SUMMIT), "a real crest after the first sample fires");

    var b = allAlerts();
    b.updateFrom(false, null, false, null, null, null, null, null);
    Test.assertEqualMessage(b.lastEvents(), Alerts.EVENT_NONE, "the first sample never fires");
    return true;
}

// -- existing alerts, unchanged -----------------------------------------------

(:test)
function alerts_gearDoesNotFireForTheGearYouStartedIn(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    // Powered on already in the largest cog.
    a.updateFrom(false, null, false, null, null, 0, 12, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "startup gear is not a shift");

    a.updateFrom(false, null, false, null, null, 5, 12, null);
    a.updateFrom(false, null, false, null, null, 11, 12, null);
    Test.assertMessage(fired(a, Alerts.EVENT_GEAR_LIMIT), "reaching the other stop does fire");
    return true;
}

(:test)
function alerts_radarReportsBothDirections(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_NONE);
    Test.assertMessage(fired(a, Alerts.EVENT_RADAR_UP), "radar connecting is worth knowing");
    a.updateFrom(false, null, false, null, null, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_RADAR_DOWN), "and so is losing it");
    return true;
}

// -- radar threat (KEV-49) ----------------------------------------------------

//! The alert this whole issue exists for. Before KEV-49 the sensor connecting
//! made a sound and a car closing at speed made none.
(:test)
function alerts_carClosingFastAlerts(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_NONE);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "a clear road is silent");

    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_FAST);
    Test.assertMessage(fired(a, Alerts.EVENT_THREAT_FAST), "a car closing fast must alert");
    return true;
}

//! On any road with traffic, "approaching" is the normal case. Alerting it
//! would train the rider to ignore the alert that matters.
(:test)
function alerts_ordinaryTrafficIsSilent(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_NONE);

    for (var i = 0; i < 20; i += 1) {
        a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_APPROACHING);
        Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "a car merely approaching is not news");
    }
    return true;
}

//! One tone per car, not one per second while it is behind you.
(:test)
function alerts_threatDoesNotRepeatWhileTheCarIsStillThere(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_NONE);
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_FAST);
    Test.assertMessage(fired(a, Alerts.EVENT_THREAT_FAST), "the first sample alerts");

    for (var i = 0; i < 10; i += 1) {
        a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_FAST);
        Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "still closing is not news");
    }

    // The car passes; the next one is a new fact.
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_NONE);
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_FAST);
    Test.assertMessage(fired(a, Alerts.EVENT_THREAT_FAST), "the next car alerts again");
    return true;
}

//! Unlike the sensor transitions, a threat present in the very first sample is
//! a fact about the road now -- not an artifact of when the app started.
(:test)
function alerts_threatAlertsOnTheFirstSample(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_FAST);
    Test.assertMessage(fired(a, Alerts.EVENT_THREAT_FAST), "a car closing at startup still matters");
    Test.assertMessage(!fired(a, Alerts.EVENT_RADAR_UP), "but the sensor's startup state is not news");
    return true;
}

//! Losing the sensor is not the car going away, so a reconnect that finds the
//! road still busy has to speak again.
(:test)
function alerts_dropoutRearmsTheThreat(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_NONE);
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_FAST);
    Test.assertMessage(fired(a, Alerts.EVENT_THREAT_FAST), "alerts while the radar is up");

    a.updateFrom(false, null, false, null, null, null, null, null);
    Test.assertMessage(!fired(a, Alerts.EVENT_THREAT_FAST), "a dropout is not a car");
    Test.assertMessage(fired(a, Alerts.EVENT_RADAR_DOWN), "it is a lost sensor");

    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_FAST);
    Test.assertMessage(fired(a, Alerts.EVENT_THREAT_FAST), "and coming back onto a closing car alerts");
    return true;
}

//! Sensor housekeeping and the vehicle are separately switchable, because they
//! are alerts about entirely different things.
(:test)
function alerts_threatSurvivesTurningOffTheSensorAlerts(logger as Test.Logger) as Boolean {
    var a = silentAlerts({
        :gear => true, :radar => false, :radarThreat => true,
        :offCourse => true, :climb => true, :climbWarnAt => 805
    });
    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_FAST);
    Test.assertMessage(!fired(a, Alerts.EVENT_RADAR_UP), "sensor alerts are off");
    Test.assertMessage(fired(a, Alerts.EVENT_THREAT_FAST), "the car is not");
    return true;
}

//! reset() is called when a route is replaced mid-ride. It must not leave a
//! stale threat behind that swallows the next real one.
(:test)
function alerts_resetRearmsTheThreat(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_FAST);
    a.reset();
    a.updateFrom(false, null, false, null, null, null, null, Core.THREAT_FAST);
    Test.assertMessage(fired(a, Alerts.EVENT_THREAT_FAST), "a reset forgets the car too");
    return true;
}

// -- reset --------------------------------------------------------------------

//! A new route arriving mid-ride must not fire an alert about the old one.
(:test)
function alerts_resetForgetsEveryTransition(logger as Test.Logger) as Boolean {
    var a = allAlerts();
    idle(a);
    a.updateFrom(true, 30.0, false, null, null, null, null, null);
    a.updateFrom(false, null, false, 700.0, 12000.0, null, null, null);

    a.reset();

    // Off course before the reset, on course after: not a "back on course".
    a.updateFrom(false, 2.0, false, null, null, null, null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "no alert about the route just replaced");

    // The same climb on the new route is a climb we have not warned about.
    a.updateFrom(false, null, false, 700.0, 12000.0, null, null, null);
    Test.assertMessage(fired(a, Alerts.EVENT_CLIMB_AHEAD), "the new route's climbs warn again");
    return true;
}

// -- turns (KEV-96) -----------------------------------------------------------

//! The alert this issue exists for: a junction that reaches a rider who is not
//! looking down.
(:test)
function alerts_turnFiresOnceAtTheLead(logger as Test.Logger) as Boolean {
    var a = silentAlerts({:gear => true, :radar => true, :offCourse => true,
                          :climb => true, :climbWarnAt => 805,
                          :turn => true, :turnLeadAt => 500});

    // A cue 1200 m along the route, still 700 m away: too far to be news.
    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateTurnFrom(700.0, 1200.0);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "700 m out is not yet");

    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateTurnFrom(500.0, 1200.0);
    Test.assertMessage(fired(a, Alerts.EVENT_TURN), "the lead distance fires it");

    // Closing on the same junction is not new information.
    for (var d = 480; d > 0; d -= 40) {
        a.updateFrom(false, null, false, null, null, null, null, null);
        a.updateTurnFrom(d.toFloat(), 1200.0);
        Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE,
            "still approaching the same junction at " + d + " m");
    }
    return true;
}

//! The next cue is a different junction and speaks for itself.
(:test)
function alerts_eachTurnGetsItsOwnTone(logger as Test.Logger) as Boolean {
    var a = silentAlerts({:gear => true, :radar => true, :offCourse => true,
                          :climb => true, :climbWarnAt => 805,
                          :turn => true, :turnLeadAt => 500});

    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateTurnFrom(400.0, 1200.0);
    Test.assertMessage(fired(a, Alerts.EVENT_TURN), "first junction");

    // The cue sheet advances: same distance-to, different junction.
    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateTurnFrom(400.0, 2600.0);
    Test.assertMessage(fired(a, Alerts.EVENT_TURN),
        "a different junction at the same distance-to must fire -- this is why "
        + "the dedupe is on where the cue is, not how far away it is");
    return true;
}

//! Dithering across the threshold cannot re-fire it, which is the bug the
//! climb warning already had to solve.
(:test)
function alerts_turnDoesNotDitherAtTheThreshold(logger as Test.Logger) as Boolean {
    var a = silentAlerts({:gear => true, :radar => true, :offCourse => true,
                          :climb => true, :climbWarnAt => 805,
                          :turn => true, :turnLeadAt => 500});

    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateTurnFrom(500.0, 900.0);
    Test.assertMessage(fired(a, Alerts.EVENT_TURN), "fires at the threshold");

    for (var i = 0; i < 10; i += 1) {
        a.updateFrom(false, null, false, null, null, null, null, null);
        a.updateTurnFrom((i % 2 == 0) ? 501.0 : 499.0, 900.0);
        Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE,
            "GPS noise either side of the threshold is not a new junction");
    }
    return true;
}

//! No route, no cue, no tone. And a lost fix must not invent one.
(:test)
function alerts_noCueMeansNoTurnTone(logger as Test.Logger) as Boolean {
    var a = silentAlerts({:gear => true, :radar => true, :offCourse => true,
                          :climb => true, :climbWarnAt => 805,
                          :turn => true, :turnLeadAt => 500});

    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateTurnFrom(null, null);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "no cue sheet, nothing to say");

    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateTurnFrom(null, 1200.0);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE,
        "a cue we cannot place ourselves against is not an alert");
    return true;
}

//! Switchable, like every other alert.
(:test)
function alerts_theTurnToneCanBeTurnedOff(logger as Test.Logger) as Boolean {
    var a = silentAlerts({:gear => true, :radar => true, :offCourse => true,
                          :climb => true, :climbWarnAt => 805,
                          :turn => false, :turnLeadAt => 500});
    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateTurnFrom(100.0, 1200.0);
    Test.assertEqualMessage(a.lastEvents(), Alerts.EVENT_NONE, "off is off");
    return true;
}

//! A new route must not suppress the first junction on it.
(:test)
function alerts_resetForgetsTheWarnedTurn(logger as Test.Logger) as Boolean {
    var a = silentAlerts({:gear => true, :radar => true, :offCourse => true,
                          :climb => true, :climbWarnAt => 805,
                          :turn => true, :turnLeadAt => 500});
    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateTurnFrom(400.0, 1200.0);
    Test.assertMessage(fired(a, Alerts.EVENT_TURN), "warned about this junction");

    a.reset();
    a.updateFrom(false, null, false, null, null, null, null, null);
    a.updateTurnFrom(400.0, 1200.0);
    Test.assertMessage(fired(a, Alerts.EVENT_TURN),
        "a route loaded mid-ride can have a cue at the same distance");
    return true;
}
