import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Lang;
import Toybox.Test;

//! Telemetry (KEV-100).
//!
//! RideLog is built to fail silently -- a device that will not take developer
//! fields must still record a ride -- which means a silent failure and a
//! working attach look identical from the outside. That is exactly why this
//! test exists: without it, "telemetry is on" would be an assumption, and the
//! field test would come back with an ordinary FIT and no way to know why.

//! The one that matters: fields are actually created on a real session.
(:test)
function ridelog_attachesToARealSession(logger as Test.Logger) as Boolean {
    if (!(Toybox has :ActivityRecording)) {
        logger.debug("no ActivityRecording on this device; skipping");
        return true;
    }

    var session = ActivityRecording.createSession({
        :name => "TelemetryTest",
        :sport => Activity.SPORT_CYCLING,
        :subSport => Activity.SUB_SPORT_ROAD
    });
    Test.assertMessage(session != null, "the simulator must give us a session");

    var log = new RideLog();
    Test.assertMessage(!log.isAttached(), "nothing is attached before attach()");

    log.attach(session);
    logger.debug("attached = " + log.isAttached());
    Test.assertMessage(
        log.isAttached(),
        "createField must succeed on edge540 -- if this fails the ride records "
        + "no telemetry and says nothing about it"
    );

    // Writing a sample must not throw, including the null cases: no route
    // means no off-course distance, no radar means no threat.
    var state = new Core.RideState(false);
    log.record(state, null, 12, null);
    log.record(state, null, 0, 3);
    log.alerts(Alerts.EVENT_OFF_COURSE);
    log.finish();

    (session as ActivityRecording.Session).discard();
    return true;
}

//! Attaching twice must not create a second set of fields with the same ids.
(:test)
function ridelog_attachIsIdempotent(logger as Test.Logger) as Boolean {
    if (!(Toybox has :ActivityRecording)) { return true; }

    var session = ActivityRecording.createSession({
        :name => "TelemetryTest2",
        :sport => Activity.SPORT_CYCLING,
        :subSport => Activity.SUB_SPORT_ROAD
    });
    var log = new RideLog();
    log.attach(session);
    log.attach(session);
    Test.assertMessage(log.isAttached(), "still attached, and no exception");

    (session as ActivityRecording.Session).discard();
    return true;
}

//! No session, no telemetry, no crash. This is the path a device that refuses
//! developer fields takes, and it must be as quiet as a normal ride.
(:test)
function ridelog_survivesHavingNoSession(logger as Test.Logger) as Boolean {
    var log = new RideLog();
    log.attach(null);
    Test.assertMessage(!log.isAttached(), "nothing attached");

    // Every entry point, on an unattached log.
    var state = new Core.RideState(false);
    log.record(state, null, 5, 2);
    log.alerts(Alerts.EVENT_SUMMIT);
    log.retry("chunk 3");
    log.finish();
    log.event("still here");
    return true;
}
