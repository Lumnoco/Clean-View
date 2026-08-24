import Toybox.Activity;
import Toybox.Lang;
import Toybox.Test;

//! RideRecorder state machine tests.
//!
//! Note: Test.assertEqual* takes Lang.Object, so null is not a valid argument.
//! Assert nullness with Test.assert(x == null).
//!
//! These drive the real class rather than a double, so start() opens a real
//! ActivityRecording session in the simulator. The SDK allows one open session
//! at a time, so every test here ends by closing its own: a leaked session
//! makes the *next* test fail, for a reason that has nothing to do with it.
//!
//! Everything the auto-pause logic touches is guarded on `_session != null`,
//! so the transition table is exercised entirely through a speed sequence.

function _rec(autoPause as Boolean) as RideRecorder {
    return new RideRecorder(autoPause, Activity.SUB_SPORT_ROAD);
}

//! Feed the same sample n times, the way the 1 Hz tick would.
function _ticks(r as RideRecorder, speed as Float or Null, n as Number) as Void {
    for (var i = 0; i < n; i += 1) {
        r.onTick(speed);
    }
}

//! Mirrors RideRecorder.AUTO_PAUSE_SAMPLES, which is an instance const and so
//! cannot be reached through the class name. Raising one without the other
//! turns these tests green for the wrong reason.
const _PAUSE_SAMPLES = 5;

//! Slow enough to count towards a stop.
const _STOPPED = 0.0;
//! Between AUTO_PAUSE_SPEED (0.8) and AUTO_RESUME_SPEED (1.5).
const _CRAWL = 1.0;
//! Unambiguously riding.
const _RIDING = 6.0;

// -- what there is to lose ---------------------------------------------------

(:test)
function recorder_idleHasNothingToLose(logger as Test.Logger) as Boolean {
    var r = _rec(true);
    Test.assertEqualMessage(r.state(), RideRecorder.IDLE, "starts idle");
    Test.assertEqualMessage(r.isRecording(), false, "not recording before start");
    Test.assertEqualMessage(r.hasRide(), false, "nothing to lose yet");
    return true;
}

(:test)
function recorder_startOpensASaveableRide(logger as Test.Logger) as Boolean {
    var r = _rec(true);
    r.start();
    Test.assertEqualMessage(r.state(), RideRecorder.RECORDING, "recording after start");
    Test.assertEqualMessage(r.isRecording(), true, "timer running");
    Test.assertEqualMessage(r.hasRide(), true, "there is now a ride to lose");
    r.discard();
    return true;
}

(:test)
function recorder_pausedRideIsStillWorthSaving(logger as Test.Logger) as Boolean {
    // The pause pair that matters: the timer is stopped but the session is
    // open, so Back must still offer to save rather than walking away from it.
    var r = _rec(true);
    r.start();
    r.pause();
    Test.assertEqualMessage(r.state(), RideRecorder.PAUSED, "paused");
    Test.assertEqualMessage(r.isRecording(), false, "timer stopped");
    Test.assertEqualMessage(r.hasRide(), true, "a paused ride is still a ride");
    r.discard();
    return true;
}

(:test)
function recorder_autoPausedRideIsStillWorthSaving(logger as Test.Logger) as Boolean {
    var r = _rec(true);
    r.start();
    _ticks(r, _STOPPED, _PAUSE_SAMPLES);
    Test.assertEqualMessage(r.isAutoPaused(), true, "auto-paused");
    Test.assertEqualMessage(r.isRecording(), false, "timer stopped while auto-paused");
    Test.assertEqualMessage(r.hasRide(), true, "auto-pause never costs you the ride");
    r.discard();
    return true;
}

(:test)
function recorder_saveClosesTheRideAndAnotherCanBegin(logger as Test.Logger) as Boolean {
    var r = _rec(true);
    r.start();
    r.save();
    Test.assertEqualMessage(r.state(), RideRecorder.SAVED, "saved");
    Test.assertEqualMessage(r.isRecording(), false, "not recording after save");
    Test.assertEqualMessage(r.hasRide(), false, "nothing left at risk once saved");

    // Saving must not brick the recorder: a second ride from the same app run
    // has to open a fresh session.
    r.start();
    Test.assertEqualMessage(r.hasRide(), true, "a new ride starts after a save");
    r.discard();
    return true;
}

(:test)
function recorder_discardLeavesNothingBehind(logger as Test.Logger) as Boolean {
    var r = _rec(true);
    r.start();
    r.addLap();
    r.discard();
    Test.assertEqualMessage(r.state(), RideRecorder.IDLE, "back to idle");
    Test.assertEqualMessage(r.hasRide(), false, "nothing to lose after a discard");
    Test.assertEqualMessage(r.laps(), 0, "lap count cleared with the ride");
    return true;
}

// -- KEV-97: a saved ride leaves nothing behind for the next one -------------

(:test)
function recorder_saveClearsTheLapCount(logger as Test.Logger) as Boolean {
    // save() used to reset everything discard() reset except `_laps`, so the
    // second ride of an app run opened already showing the first one's laps --
    // wrong on the display for the whole ride, and wrong from the first second.
    var r = _rec(true);
    r.start();
    r.addLap();
    r.addLap();
    Test.assertEqualMessage(r.laps(), 2, "two laps in the first ride");

    r.save();
    Test.assertEqualMessage(r.laps(), 0, "the saved ride took its laps with it");

    r.start();
    Test.assertEqualMessage(r.laps(), 0, "the next ride starts from zero");
    r.discard();
    return true;
}

(:test)
function recorder_saveClearsAutoPause(logger as Test.Logger) as Boolean {
    // Saving at a cafe stop is the ordinary way to end a ride, so the recorder
    // is auto-paused at exactly the moment save() is pressed. With the flag
    // left set, the first guard in onTick no longer holds -- the resume branch
    // fires on one moving sample and puts a recorder with no session into
    // RECORDING, so isRecording() claims true while nothing is being written.
    var r = _rec(true);
    r.start();
    _ticks(r, _STOPPED, _PAUSE_SAMPLES);
    Test.assertEqualMessage(r.isAutoPaused(), true, "auto-paused when save is pressed");

    r.save();
    Test.assertEqualMessage(r.isAutoPaused(), false, "the pause ended with the ride");

    _ticks(r, _RIDING, 10);
    Test.assertEqualMessage(r.state(), RideRecorder.SAVED, "riding on does not revive a saved ride");
    Test.assertEqualMessage(r.isRecording(), false, "and never claims to be recording");
    Test.assertEqualMessage(r.hasRide(), false, "there is no session to lose");
    return true;
}

(:test)
function recorder_discardClearsAutoPause(logger as Test.Logger) as Boolean {
    // The same hole on the other branch: discard() cleared the laps but not the
    // pause flags. Both branches go through _end() now, which is the point.
    var r = _rec(true);
    r.start();
    _ticks(r, _STOPPED, _PAUSE_SAMPLES);
    r.discard();
    Test.assertEqualMessage(r.isAutoPaused(), false, "the pause ended with the ride");

    _ticks(r, _RIDING, 10);
    Test.assertEqualMessage(r.state(), RideRecorder.IDLE, "still idle");
    Test.assertEqualMessage(r.isRecording(), false, "and not recording");
    Test.assertEqualMessage(r.hasRide(), false, "nothing to lose");
    return true;
}

(:test)
function recorder_slowSampleCountDoesNotCarryIntoTheNextRide(logger as Test.Logger) as Boolean {
    // Honest about what this proves: start() has always cleared _slowSamples
    // too, so this passes with or without the reset in _end(). It is here to
    // pin the behaviour -- the count is a property of one ride -- not because
    // a leaked count is reachable today.
    var r = _rec(true);
    r.start();
    _ticks(r, _STOPPED, _PAUSE_SAMPLES - 1);
    r.save();

    r.start();
    _ticks(r, _STOPPED, _PAUSE_SAMPLES - 1);
    Test.assertEqualMessage(r.isAutoPaused(), false, "the new ride counts its own slow samples");
    r.onTick(_STOPPED);
    Test.assertEqualMessage(r.isAutoPaused(), true, "and pauses on its own fifth");
    r.discard();
    return true;
}

(:test)
function recorder_lapsOnlyCountWhileRecording(logger as Test.Logger) as Boolean {
    var r = _rec(true);
    Test.assertEqualMessage(r.laps(), 0, "no laps before a ride");
    r.addLap();
    Test.assertEqualMessage(r.laps(), 0, "a lap outside a ride is not a lap");

    r.start();
    r.addLap();
    r.addLap();
    Test.assertEqualMessage(r.laps(), 2, "two laps while recording");

    r.pause();
    r.addLap();
    Test.assertEqualMessage(r.laps(), 2, "no lap on a manually paused ride");
    r.discard();
    return true;
}

// -- manual pause is not auto-pause ------------------------------------------

(:test)
function recorder_manualPauseSurvivesMovement(logger as Test.Logger) as Boolean {
    // The distinction the class docstring argues for: a rider who stopped the
    // ride deliberately -- at a cafe, at a trailhead -- must not be restarted
    // by rolling the bike forward. Only auto-pause resumes itself.
    var r = _rec(true);
    r.start();
    r.pause();

    _ticks(r, _RIDING, 30);

    Test.assertEqualMessage(r.state(), RideRecorder.PAUSED, "still paused after 30 s of riding");
    Test.assertEqualMessage(r.isRecording(), false, "movement did not restart the timer");
    Test.assertEqualMessage(r.isAutoPaused(), false, "a manual pause is not an auto-pause");
    r.discard();
    return true;
}

(:test)
function recorder_toggleWhileAutoPausedStopsForReal(logger as Test.Logger) as Boolean {
    // Pressing START during an auto-pause means stop, not resume. Otherwise
    // moving off would undo the press.
    var r = _rec(true);
    r.start();
    _ticks(r, _STOPPED, _PAUSE_SAMPLES);
    Test.assertEqualMessage(r.isAutoPaused(), true, "auto-paused first");

    r.toggle();
    Test.assertEqualMessage(r.state(), RideRecorder.PAUSED, "toggle converts it to a manual pause");
    Test.assertEqualMessage(r.isAutoPaused(), false, "no longer auto-paused");

    _ticks(r, _RIDING, 10);
    Test.assertEqualMessage(r.state(), RideRecorder.PAUSED, "and riding on does not undo it");
    r.discard();
    return true;
}

// -- auto-pause ---------------------------------------------------------------

(:test)
function recorder_autoPauseNeedsSustainedSlowness(logger as Test.Logger) as Boolean {
    var r = _rec(true);
    r.start();

    _ticks(r, _STOPPED, _PAUSE_SAMPLES - 1);
    Test.assertEqualMessage(r.isAutoPaused(), false, "four slow samples are not a stop");
    Test.assertEqualMessage(r.isRecording(), true, "still recording");

    r.onTick(_STOPPED);
    Test.assertEqualMessage(r.isAutoPaused(), true, "the fifth is");
    Test.assertEqualMessage(r.isRecording(), false, "timer stopped");
    r.discard();
    return true;
}

(:test)
function recorder_briefSlownessDoesNotPause(logger as Test.Logger) as Boolean {
    // A gravel grind or a tight switchback dips below walking pace without
    // being a stop. The counter has to clear on a genuine moving sample.
    var r = _rec(true);
    r.start();
    for (var i = 0; i < 10; i += 1) {
        _ticks(r, _STOPPED, _PAUSE_SAMPLES - 1);
        r.onTick(_RIDING);
    }
    Test.assertEqualMessage(r.isAutoPaused(), false, "never accumulated five in a row");
    Test.assertEqualMessage(r.isRecording(), true, "still recording");
    r.discard();
    return true;
}

(:test)
function recorder_autoPauseResumesOnOneMovingSample(logger as Test.Logger) as Boolean {
    // Asymmetric on purpose: slow to pause, instant to resume.
    var r = _rec(true);
    r.start();
    _ticks(r, _STOPPED, _PAUSE_SAMPLES);
    Test.assertEqualMessage(r.isAutoPaused(), true, "auto-paused");

    r.onTick(_RIDING);
    Test.assertEqualMessage(r.isAutoPaused(), false, "one moving sample resumes");
    Test.assertEqualMessage(r.isRecording(), true, "timer running again");
    Test.assertEqualMessage(r.state(), RideRecorder.RECORDING, "back to recording");
    r.discard();
    return true;
}

(:test)
function recorder_autoPauseCanCycle(logger as Test.Logger) as Boolean {
    // Town riding: lights, junctions, lights. Nothing may leak between cycles.
    var r = _rec(true);
    r.start();
    for (var i = 0; i < 3; i += 1) {
        _ticks(r, _STOPPED, _PAUSE_SAMPLES);
        Test.assertEqualMessage(r.isAutoPaused(), true, "paused at the light");
        r.onTick(_RIDING);
        Test.assertEqualMessage(r.isRecording(), true, "rolling again on green");
        Test.assertEqualMessage(r.hasRide(), true, "same ride throughout");
    }
    r.discard();
    return true;
}

(:test)
function recorder_hysteresisGapIsNeitherStopNorGo(logger as Test.Logger) as Boolean {
    // Why there are two constants rather than one. At 1.0 m/s -- above
    // AUTO_PAUSE_SPEED, below AUTO_RESUME_SPEED -- a recording ride keeps
    // recording and a paused one stays paused. Collapse the two and the state
    // flaps once a second while walking the bike.
    var r = _rec(true);
    r.start();
    _ticks(r, _CRAWL, 20);
    Test.assertEqualMessage(r.isAutoPaused(), false, "a crawl is not a stop");
    Test.assertEqualMessage(r.isRecording(), true, "still recording");

    _ticks(r, _STOPPED, _PAUSE_SAMPLES);
    Test.assertEqualMessage(r.isAutoPaused(), true, "auto-paused");

    _ticks(r, _CRAWL, 20);
    Test.assertEqualMessage(r.isAutoPaused(), true, "and a crawl is not a resume either");
    r.discard();
    return true;
}

(:test)
function recorder_autoPauseOffNeverPauses(logger as Test.Logger) as Boolean {
    var r = _rec(false);
    r.start();
    _ticks(r, _STOPPED, 120);
    Test.assertEqualMessage(r.isAutoPaused(), false, "auto-pause is off");
    Test.assertEqualMessage(r.isRecording(), true, "two minutes stopped, still recording");
    r.discard();
    return true;
}

(:test)
function recorder_tickBeforeStartDoesNothing(logger as Test.Logger) as Boolean {
    var r = _rec(true);
    _ticks(r, _STOPPED, 60);
    Test.assertEqualMessage(r.state(), RideRecorder.IDLE, "still idle");
    Test.assertEqualMessage(r.isAutoPaused(), false, "nothing to auto-pause");
    Test.assertEqualMessage(r.hasRide(), false, "and nothing to lose");
    return true;
}

// -- KEV-72: a null speed is no information, not a stop -----------------------

(:test)
function recorder_lostFixDoesNotPause(logger as Test.Logger) as Boolean {
    // Activity.Info.currentSpeed is null with no GPS fix. Reading that as
    // stopped auto-paused a descent under tree cover and dropped the time and
    // distance from the FIT.
    var r = _rec(true);
    r.start();
    _ticks(r, null, 60);
    Test.assertEqualMessage(r.isAutoPaused(), false, "a minute of no fix is not a stop");
    Test.assertEqualMessage(r.isRecording(), true, "still recording");
    Test.assertEqualMessage(r.hasRide(), true, "ride intact");
    r.discard();
    return true;
}

(:test)
function recorder_genuineZeroStillPauses(logger as Test.Logger) as Boolean {
    // The other half of the same fix: holding state through a null must not
    // have blunted the real case.
    var r = _rec(true);
    r.start();
    _ticks(r, null, 30);
    _ticks(r, _STOPPED, _PAUSE_SAMPLES);
    Test.assertEqualMessage(r.isAutoPaused(), true, "a real stop still auto-pauses");
    Test.assertEqualMessage(r.isRecording(), false, "timer stopped");
    r.discard();
    return true;
}

(:test)
function recorder_lostFixDoesNotResetTheStopCount(logger as Test.Logger) as Boolean {
    // Hold means hold, in both directions. If a null reset the counter, a rider
    // who stops at a junction and then loses the fix would never auto-pause at
    // all. Five real slow samples, interleaved with nulls, must still pause.
    var r = _rec(true);
    r.start();
    for (var i = 0; i < _PAUSE_SAMPLES - 1; i += 1) {
        r.onTick(_STOPPED);
        r.onTick(null);
        Test.assertEqualMessage(r.isAutoPaused(), false, "not yet five real samples");
    }
    r.onTick(_STOPPED);
    Test.assertEqualMessage(r.isAutoPaused(), true, "the fifth real slow sample pauses");
    r.discard();
    return true;
}

(:test)
function recorder_lostFixDoesNotResume(logger as Test.Logger) as Boolean {
    // A null was never a resume and must not become one: resume requires a
    // reading at or above AUTO_RESUME_SPEED, and null is not a reading.
    var r = _rec(true);
    r.start();
    _ticks(r, _STOPPED, _PAUSE_SAMPLES);
    Test.assertEqualMessage(r.isAutoPaused(), true, "auto-paused");

    _ticks(r, null, 60);
    Test.assertEqualMessage(r.isAutoPaused(), true, "no fix is not evidence of moving");
    Test.assertEqualMessage(r.isRecording(), false, "still stopped");

    // And one genuine moving sample amongst the nulls still resumes at once.
    r.onTick(null);
    r.onTick(_RIDING);
    r.onTick(null);
    Test.assertEqualMessage(r.isAutoPaused(), false, "resumed on the real sample");
    Test.assertEqualMessage(r.isRecording(), true, "and the null after it changed nothing");
    r.discard();
    return true;
}

// -- KEV-55: what the FIT says the ride was -----------------------------------

//! The whole point of the issue: not everything is gravel.
(:test)
function recorder_recordsTheSportItWasGiven(logger as Test.Logger) as Boolean {
    var road = new RideRecorder(true, Activity.SUB_SPORT_ROAD);
    Test.assertEqualMessage(road.subSport(), Activity.SUB_SPORT_ROAD, "road stays road");

    var gravel = new RideRecorder(true, Activity.SUB_SPORT_GRAVEL_CYCLING);
    Test.assertEqualMessage(gravel.subSport(), Activity.SUB_SPORT_GRAVEL_CYCLING,
                            "and gravel stays gravel");
    return true;
}

//! A stale or corrupt property must never reach createSession(). The FIT is the
//! entire output of a ride and this failure is silent until Strava has the file.
(:test)
function recorder_anUnknownSportBecomesRoad(logger as Test.Logger) as Boolean {
    Test.assertEqualMessage(new RideRecorder(true, 9999).subSport(),
                            Activity.SUB_SPORT_ROAD, "nonsense coerces to road");
    Test.assertEqualMessage(new RideRecorder(true, -1).subSport(),
                            Activity.SUB_SPORT_ROAD, "including a negative");
    // Not gravel: gravel is a deliberate choice, never a fallback.
    Test.assertMessage(new RideRecorder(true, 9999).subSport()
                       != Activity.SUB_SPORT_GRAVEL_CYCLING,
                       "and the fallback is never the narrower surface");
    return true;
}

//! Before a ride, the choice is live.
(:test)
function recorder_sportCanBeChosenBeforeTheRide(logger as Test.Logger) as Boolean {
    var r = _rec(true);
    Test.assertMessage(r.setSubSport(Activity.SUB_SPORT_GRAVEL_CYCLING),
                       "changing sport before a ride must be allowed");
    Test.assertEqualMessage(r.subSport(), Activity.SUB_SPORT_GRAVEL_CYCLING, "and take effect");
    return true;
}

//! And after one ends, for the next ride.
//!
//! This is the counterpart to _end() deliberately *not* clearing the sub-sport:
//! the rider who chose gravel chose it for today, not for one session, so it
//! persists across a save -- but it must still be changeable afterwards.
(:test)
function recorder_sportSurvivesASaveAndCanStillBeChanged(logger as Test.Logger) as Boolean {
    var r = new RideRecorder(true, Activity.SUB_SPORT_GRAVEL_CYCLING);
    r.start();
    r.save();
    Test.assertEqualMessage(r.subSport(), Activity.SUB_SPORT_GRAVEL_CYCLING,
                            "the choice is for the day, not for one session");

    Test.assertMessage(r.setSubSport(Activity.SUB_SPORT_ROAD),
                       "and the next ride can be a different one");
    Test.assertEqualMessage(r.subSport(), Activity.SUB_SPORT_ROAD, "which takes effect");
    return true;
}
