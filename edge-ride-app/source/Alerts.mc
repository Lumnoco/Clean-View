import Toybox.Activity;
import Toybox.Attention;
import Toybox.Lang;
import Toybox.System;

//! Audible alerts, fired on state transitions only.
//!
//! Dark cockpit: silence means all is well. Nothing here repeats while a
//! condition merely persists -- an alert you hear constantly is one you stop
//! hearing. Every alert is individually switchable, because an alert you cannot
//! turn off eventually gets ignored wholesale.
//!
//! The one deliberate exception is off-course, which re-alerts as the error
//! *grows*. See _checkOffCourse for why that is not a repeat.
//!
//! Every tone is distinct, because on a bike the tone is the whole message --
//! you hear it before you can look down, and often instead of looking down:
//!
//!   gear at the low stop      TONE_ALERT_LO
//!   gear at the high stop     TONE_ALERT_HI
//!   radar connected           TONE_SUCCESS
//!   radar dropped             TONE_FAILURE
//!   off course                TONE_ALARM
//!   further off course        TONE_ALARM
//!   back on course            TONE_START
//!   climb ahead               TONE_INTERVAL_ALERT
//!   summit                    TONE_LAP
class Alerts {

    //! What fired on the most recent update, as a bitmask.
    //!
    //! A mask rather than a list so that recording an alert costs no allocation
    //! at 1 Hz. This is the test seam: tests assert on `lastEvents()` instead of
    //! on sound. See AlertTests.
    enum Event {
        EVENT_NONE             = 0,
        EVENT_GEAR_LIMIT       = 1,
        EVENT_RADAR_UP         = 2,
        EVENT_RADAR_DOWN       = 4,
        EVENT_OFF_COURSE       = 8,
        EVENT_OFF_COURSE_WORSE = 16,
        EVENT_BACK_ON_COURSE   = 32,
        EVENT_CLIMB_AHEAD      = 64,
        EVENT_SUMMIT           = 128
    }

    private var _gearLimit as Boolean = false;
    private var _radarUp as Boolean = false;
    private var _seenGear as Boolean = false;
    private var _seenRadar as Boolean = false;

    private var _offCourse as Boolean = false;
    private var _alertedAt as Float or Null = null;   // metres off, at the last off-course tone
    private var _inClimb as Boolean = false;
    private var _seenClimb as Boolean = false;
    private var _warnedClimb as Float or Null = null; // startDistance of the climb already warned about

    private var _gearEnabled as Boolean = true;
    private var _radarEnabled as Boolean = true;
    private var _offCourseEnabled as Boolean = true;
    private var _climbEnabled as Boolean = true;
    private var _climbWarnAt as Number = 805;
    private var _silent as Boolean = false;

    private var _events as Number = EVENT_NONE;

    //! Options: :gear, :radar, :offCourse, :climb (all Boolean), :climbWarnAt
    //! (metres, 0 disables the climb-ahead warning) and :silent, which records
    //! events without playing tones and exists only for tests.
    public function initialize(options as Dictionary or Null) {
        if (options == null) { return; }
        if (options.hasKey(:gear))      { _gearEnabled = options[:gear] as Boolean; }
        if (options.hasKey(:radar))     { _radarEnabled = options[:radar] as Boolean; }
        if (options.hasKey(:offCourse)) { _offCourseEnabled = options[:offCourse] as Boolean; }
        if (options.hasKey(:climb))     { _climbEnabled = options[:climb] as Boolean; }
        if (options.hasKey(:silent))    { _silent = options[:silent] as Boolean; }
        if (options.hasKey(:climbWarnAt)) {
            _climbWarnAt = (options[:climbWarnAt] as Numeric).toNumber();
        }
    }

    public function update(state as Core.RideState, info as Activity.Info or Null) as Void {
        var index = null;
        var count = null;
        if (info != null) {
            // Optional Info fields must be probed with `has`: reading an absent
            // one is a hard crash, not a null.
            index = (info has :rearDerailleurIndex) ? info.rearDerailleurIndex : null;
            count = (info has :rearDerailleurMax) ? info.rearDerailleurMax : null;
        }

        var next = state.nextClimb();

        updateFrom(state.isOffCourse(), state.offCourseDistance(),
                   state.inClimb(), state.distanceToNextClimb(),
                   (next == null) ? null : (next as Core.Climb).startDistance,
                   index, count, state.radarAvailable());
    }

    //! Everything in update() below the Activity.Info and RideState unpacking.
    //!
    //! Split out for the same reason as Core.RideState.updateFrom: a populated
    //! Activity.Info cannot be built inside a test, and a test that had to drive
    //! a whole route just to cross an alert threshold would be testing the route
    //! rather than the alert.
    public function updateFrom(
        offCourse as Boolean, offCourseDistance as Float or Null,
        inClimb as Boolean, distanceToNextClimb as Float or Null,
        nextClimbStart as Float or Null,
        gearIndex as Number or Null, gearCount as Number or Null,
        radarUp as Boolean
    ) as Void {
        _events = EVENT_NONE;
        _checkGear(gearIndex, gearCount);
        _checkRadar(radarUp);
        _checkOffCourse(offCourse, offCourseDistance);
        _checkClimb(inClimb, distanceToNextClimb, nextClimbStart);
    }

    //! Bitmask of the alerts fired by the most recent update.
    public function lastEvents() as Number {
        return _events;
    }

    //! Forget every transition, so that loading a new route mid-ride cannot fire
    //! an alert about the route just replaced -- and so the climb already warned
    //! about does not suppress a warning on the new one.
    public function reset() as Void {
        _gearLimit = false;
        _seenGear = false;
        _radarUp = false;
        _seenRadar = false;
        _offCourse = false;
        _alertedAt = null;
        _inClimb = false;
        _seenClimb = false;
        _warnedClimb = null;
        _events = EVENT_NONE;
    }

    //! Fires once when you reach either end of the cassette, and rearms only
    //! after you shift away. On a 1x that is the moment worth knowing about:
    //! there is nothing left to shift to.
    private function _checkGear(index as Number or Null, count as Number or Null) as Void {
        if (index == null || count == null || count <= 1) {
            _gearLimit = false;
            return;
        }

        var atLow = (index <= 0);
        var atHigh = (index >= count - 1);
        var atLimit = atLow || atHigh;

        // Do not fire for whatever gear you happen to be in at startup.
        if (!_seenGear) {
            _seenGear = true;
            _gearLimit = atLimit;
            return;
        }

        if (atLimit && !_gearLimit && _gearEnabled) {
            // Different pitch per end, so you know which limit you hit without
            // looking down.
            _fire(EVENT_GEAR_LIMIT, atHigh ? Attention.TONE_ALERT_HI : Attention.TONE_ALERT_LO);
        }
        _gearLimit = atLimit;
    }

    //! Radar coming and going matters because the ribbon's green means
    //! "checked, clear". Losing the sensor silently would leave you trusting a
    //! signal that is no longer being made.
    private function _checkRadar(up as Boolean) as Void {
        if (!_seenRadar) {
            _seenRadar = true;
            _radarUp = up;
            return;
        }

        if (up != _radarUp && _radarEnabled) {
            _fire(up ? EVENT_RADAR_UP : EVENT_RADAR_DOWN,
                  up ? Attention.TONE_SUCCESS : Attention.TONE_FAILURE);
        }
        _radarUp = up;
    }

    //! The most important alert in the app.
    //!
    //! Connect IQ exposes no routing engine, so there is no reroute to fall back
    //! on: hearing this is the entire mechanism that stops you riding the wrong
    //! way. Core has already applied hysteresis, so a transition here is a real
    //! one and no extra debouncing is wanted.
    //!
    //! It also re-alerts as you get further off, which is not the same as
    //! repeating. A repeat says nothing new and trains you to tune it out; a
    //! tone at 25 m, then 50, then 100 says "still wrong, and worse" -- which is
    //! exactly the case where the first tone was missed under wind noise. The
    //! interval doubles, so a long detour cannot turn into nagging: riding 3 km
    //! off course costs about seven tones in total, not three thousand.
    private function _checkOffCourse(off as Boolean, distance as Float or Null) as Void {
        // A null distance means we do not know where the route is -- no fix, or
        // no route -- and "unknown" is not "on course". Core clears its
        // off-course flag on a null, correctly, because it cannot claim a
        // distance it does not have; but reading that cleared flag as a
        // *transition* would play the back-on-course chime at a rider who has
        // just lost GPS while lost. Being on the route can only ever be proven
        // by a real distance, so hold the alert state until one arrives.
        if (distance == null && !off) {
            return;
        }

        if (!off) {
            if (_offCourse && _offCourseEnabled) {
                _fire(EVENT_BACK_ON_COURSE, Attention.TONE_START);
            }
            _offCourse = false;
            _alertedAt = null;
            return;
        }

        if (!_offCourse) {
            _offCourse = true;
            _alertedAt = (distance == null) ? null : distance;
            if (_offCourseEnabled) { _fire(EVENT_OFF_COURSE, Attention.TONE_ALARM); }
            return;
        }

        if (distance == null) { return; }
        // Seed on the first sample that carries a distance, so a missing early
        // fix cannot make the next one look like an escalation.
        if (_alertedAt == null) {
            _alertedAt = distance;
            return;
        }
        if (distance >= (_alertedAt as Float) * 2.0) {
            _alertedAt = distance;
            if (_offCourseEnabled) { _fire(EVENT_OFF_COURSE_WORSE, Attention.TONE_ALARM); }
        }
    }

    //! Two climb alerts, and they answer different questions.
    //!
    //! Ahead: the climb is coming, at the same distance the climb strip starts
    //! warning at -- so the tone and the screen agree. It is what lets you shift
    //! down and pick a gear before the gradient makes that expensive. Fired once
    //! per climb, identified by where it starts, so dithering across the
    //! threshold at the exact warning distance cannot re-fire it.
    //!
    //! Summit: the climb is over. Nothing to act on, but it is the moment riders
    //! actually want confirmed, and it is unambiguous -- the profile said so.
    private function _checkClimb(
        inClimb as Boolean, distanceToNextClimb as Float or Null, nextClimbStart as Float or Null
    ) as Void {
        if (_climbEnabled && _climbWarnAt > 0
            && distanceToNextClimb != null && nextClimbStart != null
            && distanceToNextClimb <= _climbWarnAt.toFloat()
            && !_alreadyWarned(nextClimbStart as Float)) {
            _warnedClimb = nextClimbStart;
            _fire(EVENT_CLIMB_AHEAD, Attention.TONE_INTERVAL_ALERT);
        }

        // Do not congratulate anyone for a summit we never saw them climb.
        if (!_seenClimb) {
            _seenClimb = true;
            _inClimb = inClimb;
            return;
        }

        if (_inClimb && !inClimb && _climbEnabled) {
            _fire(EVENT_SUMMIT, Attention.TONE_LAP);
        }
        _inClimb = inClimb;
    }

    private function _alreadyWarned(start as Float) as Boolean {
        if (_warnedClimb == null) { return false; }
        // Compared with a tolerance rather than for equality: the same climb can
        // shift by a metre when a route is rebuilt.
        var d = (_warnedClimb as Float) - start;
        if (d < 0.0) { d = -d; }
        return d < 1.0;
    }

    private function _fire(event as Number, tone as Attention.Tone) as Void {
        _events |= event;
        _tone(tone);
    }

    private function _tone(tone as Attention.Tone) as Void {
        if (_silent) { return; }
        if (!(Attention has :playTone)) { return; }
        if (!System.getDeviceSettings().tonesOn) { return; }
        try {
            Attention.playTone(tone);
        } catch (e) {
            // Tones are a courtesy; never let one interrupt a ride.
        }
    }
}
