import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Lang;
import Toybox.Test;

//! Reproducing the field-test crash (KEV-101, KEV-102).
//!
//! Both ways of ending a ride crashed on the device on 2026-08-24. These drive
//! the whole lifecycle through RideRecorder against a *real* session in the
//! simulator -- start, tick, save -- rather than the fake-session transition
//! table RecorderTests uses, because the fake never touches ActivityRecording
//! and the crash is somewhere that does.

//! Start and save, with telemetry attached. This is what the rider did.
(:test)
function savecrash_startAndSaveWithTelemetry(logger as Test.Logger) as Boolean {
    if (!(Toybox has :ActivityRecording)) { return true; }

    var r = new RideRecorder(true, Activity.SUB_SPORT_ROAD);
    var log = new RideLog();
    r.setLog(log);

    logger.debug("starting");
    r.start();
    logger.debug("state after start = " + r.state() + ", attached = " + log.isAttached());
    Test.assertEqualMessage(r.state(), RideRecorder.RECORDING, "recording");

    var state = new Core.RideState(false);
    for (var i = 0; i < 3; i++) {
        r.onTick(8.0);
        log.record(state, null, 4, 3);
    }

    logger.debug("saving");
    r.save();
    logger.debug("state after save = " + r.state());
    Test.assertEqualMessage(r.state(), RideRecorder.SAVED, "saved without throwing");
    return true;
}

//! The same, discarding instead.
(:test)
function savecrash_startAndDiscardWithTelemetry(logger as Test.Logger) as Boolean {
    if (!(Toybox has :ActivityRecording)) { return true; }

    var r = new RideRecorder(true, Activity.SUB_SPORT_ROAD);
    var log = new RideLog();
    r.setLog(log);
    r.start();

    var state = new Core.RideState(false);
    r.onTick(8.0);
    log.record(state, null, 4, 3);

    logger.debug("discarding");
    r.discard();
    logger.debug("state after discard = " + r.state());
    Test.assertEqualMessage(r.state(), RideRecorder.IDLE, "discarded without throwing");
    return true;
}

//! Without telemetry at all, to separate the two changes that landed together.
(:test)
function savecrash_startAndSaveWithoutTelemetry(logger as Test.Logger) as Boolean {
    if (!(Toybox has :ActivityRecording)) { return true; }

    var r = new RideRecorder(true, Activity.SUB_SPORT_ROAD);
    r.start();
    r.onTick(8.0);
    logger.debug("saving with no log attached");
    r.save();
    Test.assertEqualMessage(r.state(), RideRecorder.SAVED, "saved without throwing");
    return true;
}

//! Save, then ride again -- the second session must get its own fields.
(:test)
function savecrash_secondRideAfterASave(logger as Test.Logger) as Boolean {
    if (!(Toybox has :ActivityRecording)) { return true; }

    var r = new RideRecorder(true, Activity.SUB_SPORT_ROAD);
    var log = new RideLog();
    r.setLog(log);
    r.start();
    r.save();

    logger.debug("second start, attached still = " + log.isAttached());
    r.start();
    r.onTick(8.0);
    r.save();
    Test.assertEqualMessage(r.state(), RideRecorder.SAVED, "a second ride saves too");
    return true;
}

//! The actual field crash, 2026-08-24 (KEV-102).
//!
//! The trace pointed at RideLog._set, one tick *after* the ride ended:
//!
//!   RideLog.mc:181 _set  <- setData on a field whose session had closed
//!   RideLog.mc:121 record
//!   RideApp.mc:169 onTick
//!
//! Save closed the session; the next tick sampled into fields that no longer
//! belonged to anything. From the saddle it looked like save crashed the app.
//! It is also why the try/catch in _set did not help: "Invalid Value" is an
//! Error, not an Exception, and a bare catch never sees it. The only fix that
//! works is not making the call.
(:test)
function savecrash_tickAfterSavingDoesNotWriteToDeadFields(logger as Test.Logger) as Boolean {
    if (!(Toybox has :ActivityRecording)) { return true; }

    var r = new RideRecorder(true, Activity.SUB_SPORT_ROAD);
    var log = new RideLog();
    r.setLog(log);
    var state = new Core.RideState(false);

    r.start();
    Test.assertMessage(log.isAttached(), "fields exist while the ride is open");
    log.record(state, null, 4, 3);

    r.save();
    Test.assertMessage(!log.isAttached(),
        "ending the ride must release the fields -- they belong to the session");

    // The tick that crashed on the bike.
    log.record(state, null, 4, 3);
    log.record(state, null, 7, 2);
    logger.debug("survived two ticks after save");
    return true;
}

//! The same, one tick after a discard.
(:test)
function savecrash_tickAfterDiscardingDoesNotWriteToDeadFields(logger as Test.Logger) as Boolean {
    if (!(Toybox has :ActivityRecording)) { return true; }

    var r = new RideRecorder(true, Activity.SUB_SPORT_ROAD);
    var log = new RideLog();
    r.setLog(log);
    var state = new Core.RideState(false);

    r.start();
    r.discard();
    Test.assertMessage(!log.isAttached(), "discard releases the fields too");
    log.record(state, null, 4, 3);
    return true;
}
