import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Lang;
import Toybox.System;

//! Owns the FIT recording lifecycle.
//!
//! A device app replaces the native ride entirely, so start, pause, lap, save
//! and discard are all ours. Getting this wrong loses someone's ride, so the
//! rules here are deliberately conservative:
//!
//!   - Discard is never reachable without an explicit confirmation.
//!   - Auto-pause only pauses; it never stops or saves.
//!   - Any state we are unsure of is reported as not-recording, because the
//!     dangerous failure is believing you are recording when you are not. An
//!     auto-paused ride counts: its timer is stopped, so `isRecording()` says
//!     false while `hasRide()` still says true -- nothing is being written,
//!     and everything already written is still there to lose.
//!   - A missing reading is not evidence of anything. Auto-pause holds its
//!     state through a null speed rather than counting it towards a stop --
//!     losing the GPS fix under trees is not the same as standing still.
class RideRecorder {

    enum State {
        IDLE = 0,       // nothing started yet
        RECORDING = 1,
        PAUSED = 2,     // timer stopped, session still open and saveable
        SAVED = 3
    }

    //! Below this speed for AUTO_PAUSE_SAMPLES consecutive seconds we consider
    //! the bike stopped. 0.8 m/s is walking pace -- low enough not to trip on a
    //! slow gravel grind, high enough to catch a genuine stop.
    const AUTO_PAUSE_SPEED = 0.8;
    const AUTO_PAUSE_SAMPLES = 5;
    const AUTO_RESUME_SPEED = 1.5;

    private var _session as ActivityRecording.Session or Null = null;
    private var _state as Number = IDLE;
    private var _autoPaused as Boolean = false;
    private var _slowSamples as Number = 0;
    private var _autoPauseEnabled as Boolean = true;
    private var _laps as Number = 0;

    //! The sub-sport written into the FIT. Road unless told otherwise.
    //!
    //! This is configuration for the whole app run, not state belonging to one
    //! ride, which is why it is set in the constructor and why `_end()` does
    //! not clear it: the rider who chose gravel chose it for today, not for one
    //! session. It cannot change once a session exists -- see setSubSport().
    private var _subSport as Activity.SubSport = Activity.SUB_SPORT_ROAD;

    public function initialize(autoPause as Boolean, subSport as Number or Activity.SubSport) {
        _autoPauseEnabled = autoPause;
        _subSport = _knownSubSport(subSport);
    }

    //! Telemetry, or null. Held rather than passed so the session itself never
    //! leaves this class; see RideLog.attach.
    private var _log as RideLog or Null = null;

    public function setLog(log as RideLog or Null) as Void { _log = log; }

    public function state() as Number { return _state; }
    public function subSport() as Activity.SubSport { return _subSport; }
    public function laps() as Number { return _laps; }
    public function isAutoPaused() as Boolean { return _autoPaused; }

    //! Choose road or gravel. Answers whether the choice took.
    //!
    //! A session's sport and sub-sport are fixed by `createSession()` and there
    //! is no setter on `ActivityRecording.Session`. Changing them for a ride
    //! already underway would mean discarding that session and creating another
    //! -- which throws away everything recorded so far. So a request that
    //! arrives once a session is open is refused rather than honoured
    //! destructively, and the caller is told it was refused.
    //!
    //! The window is therefore: before the first start(), or after a save or a
    //! discard. That is enough for a settings screen (KEV-54) to drive this
    //! without the screen having to know the recorder's internals.
    public function setSubSport(subSport as Number or Activity.SubSport) as Boolean {
        if (_session != null) { return false; }
        _subSport = _knownSubSport(subSport);
        return true;
    }

    //! Only road and gravel are offered, and anything else becomes road.
    //!
    //! A stale or corrupt property must not reach `createSession()`: the FIT is
    //! the entire output of a ride, and the failure mode is silent until Strava
    //! has already taken the file.
    private function _knownSubSport(subSport as Number or Activity.SubSport) as Activity.SubSport {
        if (subSport == Activity.SUB_SPORT_GRAVEL_CYCLING) {
            return Activity.SUB_SPORT_GRAVEL_CYCLING;
        }
        return Activity.SUB_SPORT_ROAD;
    }

    //! Is the FIT timer actually running?
    //!
    //! Auto-pause stops the session without leaving RECORDING -- the state
    //! machine needs that, because `onTick` resumes from it -- so the flag has
    //! to be consulted here as well. Reading `_state` alone claims we are
    //! recording while the timer is stopped, which is the exact lie this class
    //! is built to avoid.
    public function isRecording() as Boolean {
        return _state == RECORDING && !_autoPaused;
    }

    //! True once there is something worth saving.
    public function hasRide() as Boolean {
        return (_session != null) && (_state == RECORDING || _state == PAUSED);
    }

    public function start() as Void {
        if (!(Toybox has :ActivityRecording)) { return; }

        if (_session == null) {
            _session = ActivityRecording.createSession({
                :name => "Ride",
                :sport => Activity.SPORT_CYCLING,
                :subSport => _subSport
            });
        }
        if (_session == null) { return; }

        // Developer fields are created on the session and must exist before it
        // records anything worth having. Guarded inside RideLog: a device that
        // refuses them still gets a normal ride.
        if (_log != null) { (_log as RideLog).attach(_session); }

        if (!_session.isRecording()) {
            _session.start();
        }
        _state = RECORDING;
        _autoPaused = false;
        _slowSamples = 0;
    }

    //! Manual pause. Distinct from auto-pause: a rider who pauses deliberately
    //! should not be un-paused by rolling forward.
    public function pause() as Void {
        if (_session != null && _session.isRecording()) {
            _session.stop();
        }
        if (_state == RECORDING) { _state = PAUSED; }
        _autoPaused = false;
    }

    public function toggle() as Void {
        if (_state == RECORDING) { pause(); } else { start(); }
    }

    public function addLap() as Void {
        if (_session != null && _state == RECORDING) {
            _session.addLap();
            _laps += 1;
        }
    }

    public function save() as Void {
        if (_session == null) { return; }
        // Session totals have to be written before the session closes.
        if (_log != null) { (_log as RideLog).finish(); }
        if (_session.isRecording()) { _session.stop(); }
        _session.save();
        _end(SAVED);
    }

    //! Only ever called behind a confirmation.
    public function discard() as Void {
        if (_session == null) { return; }
        if (_session.isRecording()) { _session.stop(); }
        _session.discard();
        _end(IDLE);
    }

    //! The one place a ride ends. Both save() and discard() come through here.
    //!
    //! This exists because it used to be two places and they drifted: discard()
    //! cleared `_laps` and save() did not, so a second ride in the same app run
    //! inherited the first one's lap count for its whole duration. Every field
    //! that describes *this* ride is cleared together, so the next such field
    //! cannot be forgotten in one branch and remembered in the other.
    //!
    //! `_autoPaused` matters most. Left set, it defeats the first guard in
    //! `onTick`, and the resume branch then moves a sessionless recorder to
    //! RECORDING on one moving sample -- `isRecording()` would answer true with
    //! nothing being written, which is the exact lie this class exists to
    //! avoid. Clearing it here is what keeps that guard sufficient.
    //!
    //! `_subSport` is deliberately absent: it describes the bike being ridden
    //! today, not this one ride, so it survives a save and is inherited by the
    //! next ride of the same app run. Ending a ride is also what re-opens it to
    //! change, since setSubSport() only refuses while a session is open.
    private function _end(newState as Number) as Void {
        // Telemetry fields belong to the session that made them; holding one
        // past its end is a dangling handle. Both paths come through here for
        // the same reason every other per-ride field does.
        if (_log != null) { (_log as RideLog).detach(); }
        _session = null;
        _state = newState;
        _laps = 0;
        _autoPaused = false;
        _slowSamples = 0;
    }

    //! Auto-pause, driven once per second from the app tick.
    //!
    //! Deliberately asymmetric: it takes several slow samples to pause but a
    //! single moving sample to resume, so a stop is only registered when it is
    //! real, while pulling away is instant. Never touches a manual pause.
    public function onTick(speed as Float or Null) as Void {
        if (!_autoPauseEnabled) { return; }
        if (_state != RECORDING && !_autoPaused) { return; }

        // A null speed is `Activity.Info.currentSpeed` with no GPS fix. It is
        // an absence of information, not a reading of zero, so the tick is
        // skipped whole: the slow-sample count is neither advanced nor reset.
        //
        // Advancing it auto-paused a descent under tree cover after five
        // seconds of lost fix and dropped that time and distance from the FIT.
        // Resetting it would be the mirror bug -- a rider who stops at a
        // junction and then loses the fix would never reach the count at all.
        //
        // The trade this leaves: stopping *and* losing the fix at the same
        // moment, under a bridge or in a tunnel, never auto-pauses. That is the
        // safe direction. A little extra recorded standing time is recoverable;
        // distance missing from the FIT is not.
        if (speed == null) { return; }

        var moving = speed >= AUTO_RESUME_SPEED;
        var stopped = speed < AUTO_PAUSE_SPEED;

        if (_autoPaused) {
            if (moving) {
                _autoPaused = false;
                _slowSamples = 0;
                if (_session != null && !_session.isRecording()) {
                    _session.start();
                }
                _state = RECORDING;
            }
            return;
        }

        if (_state != RECORDING) { return; }

        if (stopped) {
            _slowSamples += 1;
            if (_slowSamples >= AUTO_PAUSE_SAMPLES) {
                if (_session != null && _session.isRecording()) {
                    _session.stop();
                }
                _autoPaused = true;
            }
        } else {
            _slowSamples = 0;
        }
    }
}
