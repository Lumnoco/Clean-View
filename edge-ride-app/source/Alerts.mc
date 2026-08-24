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
//!   off course                two long falling pulses     + backlight
//!   further off course        three long falling pulses   + backlight
//!   vehicle closing fast      three fast rising pulses    + backlight
//!   back on course            TONE_START
//!   climb ahead               TONE_INTERVAL_ALERT
//!   summit                    TONE_LAP
//!
//! **This device cannot vibrate.** KEV-49 asked for a vibration vocabulary
//! because the alerts that matter most fire at 40 km/h, where the buzzer is
//! under the wind. Measured on the edge540 profile: `Attention has :vibrate` is
//! false, and it is false for every one of the twenty Edge devices in the SDK
//! (no `VibeProfile` in any of their API surfaces, where every watch has it).
//! Worse, `DeviceSettings.vibrateOn` still reads **true** on the Edge, so the
//! settings flag is not evidence of a motor -- only the `has` check is.
//!
//! So the urgency vocabulary is carried by rhythm and pitch instead. The three
//! alerts a rider must *act* on get a custom `ToneProfile` pattern rather than a
//! stock tone: two falling pulses for off course, three for worse, and a fast
//! rising triple for a car closing. They are meant to be told apart by rhythm
//! alone, with no glance and no memory for pitch. Each also kicks the backlight,
//! which is the only other channel this hardware has and the one that survives
//! being under a wind roar.
//!
//! Whether any of that is audible at speed is still unproven -- the simulator
//! only proves the call does not throw.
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
        EVENT_SUMMIT           = 128,
        EVENT_THREAT_FAST      = 256,
        EVENT_TURN             = 512
    }

    //! Custom tone patterns, for the alerts that must survive wind noise.
    //! PATTERN_NONE means "use the stock tone passed alongside".
    enum Pattern {
        PATTERN_NONE       = 0,
        PATTERN_OFF_COURSE = 1,
        PATTERN_WORSE      = 2,
        PATTERN_CLOSING    = 3,
        PATTERN_TURN       = 4
    }

    private var _gearLimit as Boolean = false;
    private var _radarUp as Boolean = false;
    private var _seenGear as Boolean = false;
    private var _seenRadar as Boolean = false;

    //! Worst threat level seen on the previous update. THREAT_NONE, not null:
    //! a radar that is not reporting is rearmed rather than remembered. See
    //! _checkThreat.
    private var _threat as Number = Core.THREAT_NONE;

    private var _offCourse as Boolean = false;
    private var _alertedAt as Float or Null = null;   // metres off, at the last off-course tone
    private var _inClimb as Boolean = false;
    private var _seenClimb as Boolean = false;
    private var _warnedClimb as Float or Null = null; // startDistance of the climb already warned about

    private var _gearEnabled as Boolean = true;
    private var _radarEnabled as Boolean = true;
    private var _radarThreatEnabled as Boolean = true;
    private var _turnEnabled as Boolean = true;
    private var _turnLeadAt as Number = 500;
    private var _warnedTurn as Float or Null = null;
    private var _offCourseEnabled as Boolean = true;
    private var _climbEnabled as Boolean = true;
    private var _climbWarnAt as Number = 805;
    private var _silent as Boolean = false;

    private var _events as Number = EVENT_NONE;

    //! Options: :gear, :radar, :radarThreat, :offCourse, :climb (all Boolean),
    //! :climbWarnAt
    //! (metres, 0 disables the climb-ahead warning) and :silent, which records
    //! events without playing tones and exists only for tests.
    public function initialize(options as Dictionary or Null) {
        if (options == null) { return; }
        if (options.hasKey(:gear))      { _gearEnabled = options[:gear] as Boolean; }
        if (options.hasKey(:radar))     { _radarEnabled = options[:radar] as Boolean; }
        if (options.hasKey(:radarThreat)) { _radarThreatEnabled = options[:radarThreat] as Boolean; }
        if (options.hasKey(:turn)) { _turnEnabled = options[:turn] as Boolean; }
        if (options.hasKey(:turnLeadAt)) {
            _turnLeadAt = (options[:turnLeadAt] as Numeric).toNumber();
        }
        if (options.hasKey(:offCourse)) { _offCourseEnabled = options[:offCourse] as Boolean; }
        if (options.hasKey(:climb))     { _climbEnabled = options[:climb] as Boolean; }
        if (options.hasKey(:silent))    { _silent = options[:silent] as Boolean; }
        if (options.hasKey(:climbWarnAt)) {
            _climbWarnAt = (options[:climbWarnAt] as Numeric).toNumber();
        }
    }

    //! `info` is no longer read here: gear comes from `state`, which unpacked
    //! it from the same Activity.Info this tick (KEV-73). Two readers of the
    //! same sensor is how a tone and a screen end up describing different
    //! instants. Kept in the signature because callers hold it and a future
    //! alert may need something core does not carry.
    public function update(state as Core.RideState, info as Activity.Info or Null) as Void {
        var index = state.gearIndex();
        var count = state.gearCount();

        var next = state.nextClimb();

        updateFrom(state.isOffCourse(), state.offCourseDistance(),
                   state.inClimb(), state.distanceToNextClimb(),
                   (next == null) ? null : (next as Core.Climb).startDistance,
                   index, count, state.radarWorst());

        updateTurnFrom(state.nextTurnDistance(), state.nextTurnAt());
    }

    //! The turn check, kept as its own seam rather than folded into
    //! updateFrom's argument list.
    //!
    //! updateFrom already takes eight positional arguments and is called from
    //! 77 places in the tests; widening it again would be a large, mechanical
    //! diff across files that have nothing to do with turns, and every one of
    //! those call sites would have to say "no turn" in a language that has no
    //! default arguments. This does not reset `_events` -- it adds to the mask
    //! updateFrom built, so the two must be called in that order.
    public function updateTurnFrom(distance as Float or Null, at as Float or Null) as Void {
        _checkTurn(distance, at);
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
        radarWorst as Number or Null
    ) as Void {
        _events = EVENT_NONE;
        _checkGear(gearIndex, gearCount);
        _checkRadar(radarWorst);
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
        _threat = Core.THREAT_NONE;
        _offCourse = false;
        _alertedAt = null;
        _inClimb = false;
        _seenClimb = false;
        _warnedClimb = null;
        _warnedTurn = null;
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
            _fire(EVENT_GEAR_LIMIT, atHigh ? Attention.TONE_ALERT_HI : Attention.TONE_ALERT_LO,
                  PATTERN_NONE);
        }
        _gearLimit = atLimit;
    }

    //! Radar, in the order that matters: the vehicle first, the sensor second.
    //!
    //! It used to be the other way round -- the sensor connecting and dropping
    //! were the *only* radar alerts, and a car closing at 30 km/h more than you
    //! made no sound at all. Connectivity housekeeping got the rider's attention
    //! and the two-tonne object behind them did not.
    //!
    //! Availability is derived from the threat rather than passed alongside it,
    //! so the two cannot disagree: Core reports null when the radar is not
    //! reporting, and THREAT_NONE when it is reporting a clear road. "No idea"
    //! and "nothing there" are different facts and this is where that matters.
    private function _checkRadar(worst as Number or Null) as Void {
        var up = (worst != null);

        // Do not announce whatever the sensor happened to be doing at startup.
        if (!_seenRadar) {
            _seenRadar = true;
            _radarUp = up;
        } else if (up != _radarUp && _radarEnabled) {
            // Still worth knowing, because the ribbon's green means "checked,
            // clear" -- losing the sensor silently would leave the rider
            // trusting a signal no longer being made. But it is housekeeping,
            // so it keeps the quiet stock tones and no backlight.
            _fire(up ? EVENT_RADAR_UP : EVENT_RADAR_DOWN,
                  up ? Attention.TONE_SUCCESS : Attention.TONE_FAILURE, PATTERN_NONE);
        }
        _radarUp = up;

        _checkThreat(worst);
    }

    //! Fires when a vehicle starts closing fast, and only then.
    //!
    //! THREAT_APPROACHING deliberately makes no sound. On any road with traffic
    //! that state is the normal case, and an alert that fires for every car
    //! behind you is one you stop hearing within a mile -- which would cost the
    //! fast-approaching alert its meaning too. The ribbon already shows every
    //! target; sound is reserved for the one that changes what you do.
    //!
    //! Unlike the sensor transitions, this *does* fire on the very first sample.
    //! A car closing is a fact about the road right now, not an artifact of when
    //! the app happened to start.
    //!
    //! A silent radar rearms it: reading null as THREAT_NONE means a sensor that
    //! drops and reconnects onto a car already closing alerts again, rather than
    //! staying quiet because it "already alerted" about a threat it then lost
    //! track of.
    private function _checkThreat(worst as Number or Null) as Void {
        var level = (worst == null) ? Core.THREAT_NONE : worst;

        if (level >= Core.THREAT_FAST && _threat < Core.THREAT_FAST && _radarThreatEnabled) {
            _fire(EVENT_THREAT_FAST, Attention.TONE_ALERT_HI, PATTERN_CLOSING);
        }
        _threat = level;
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
                _fire(EVENT_BACK_ON_COURSE, Attention.TONE_START, PATTERN_NONE);
            }
            _offCourse = false;
            _alertedAt = null;
            return;
        }

        if (!_offCourse) {
            _offCourse = true;
            _alertedAt = (distance == null) ? null : distance;
            if (_offCourseEnabled) { _fire(EVENT_OFF_COURSE, Attention.TONE_ALARM, PATTERN_OFF_COURSE); }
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
            if (_offCourseEnabled) { _fire(EVENT_OFF_COURSE_WORSE, Attention.TONE_ALARM, PATTERN_WORSE); }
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
            _fire(EVENT_CLIMB_AHEAD, Attention.TONE_INTERVAL_ALERT, PATTERN_NONE);
        }

        // Do not congratulate anyone for a summit we never saw them climb.
        if (!_seenClimb) {
            _seenClimb = true;
            _inClimb = inClimb;
            return;
        }

        if (_inClimb && !inClimb && _climbEnabled) {
            _fire(EVENT_SUMMIT, Attention.TONE_LAP, PATTERN_NONE);
        }
        _inClimb = inClimb;
    }

    //! One tone per cue, at the same distance the direction band goes loud, so
    //! the tone and the screen agree about when a junction becomes relevant.
    //!
    //! **One tone, not two.** A second at the junction itself is what a car
    //! satnav does and is arguably right at a fast unsigned junction, but a
    //! route with cues every few hundred metres would then be talking
    //! constantly, and dark cockpit says silence means all is well. The tone
    //! says "look at the screen"; the band carries the arrow, the distance and
    //! the street. Worth revisiting with field evidence -- next_turn_m in the
    //! FIT (KEV-100) is recorded for exactly that argument.
    //!
    //! Deduped on where the cue *is*, not how far away it is: the distance
    //! shrinks and then jumps to the next cue, so it cannot identify anything.
    //! Same reasoning as the climb warning, and the same 1 m tolerance, because
    //! a rebuilt route can shift a cue by a metre.
    private function _checkTurn(distance as Float or Null, at as Float or Null) as Void {
        if (distance == null || at == null) { return; }
        if (!_turnEnabled || _turnLeadAt <= 0) { return; }
        if (distance > _turnLeadAt.toFloat()) { return; }

        if (_warnedTurn != null) {
            var d = (_warnedTurn as Float) - (at as Float);
            if (d < 0.0) { d = -d; }
            if (d < 1.0) { return; }
        }
        _warnedTurn = at;
        _fire(EVENT_TURN, Attention.TONE_ALERT_LO, PATTERN_TURN);
    }

    private function _alreadyWarned(start as Float) as Boolean {
        if (_warnedClimb == null) { return false; }
        // Compared with a tolerance rather than for equality: the same climb can
        // shift by a metre when a route is rebuilt.
        var d = (_warnedClimb as Float) - start;
        if (d < 0.0) { d = -d; }
        return d < 1.0;
    }

    //! `pattern` is optional: PATTERN_NONE plays the stock tone alone, which is
    //! what the housekeeping alerts want. Anything else is an alert the rider
    //! has to act on, so it gets the custom rhythm and a backlight kick, with
    //! the stock tone kept as the fallback for a device with no ToneProfile.
    private function _fire(event as Number, tone as Attention.Tone, pattern as Number) as Void {
        _events |= event;
        _tone(tone, pattern);
        // Not for turns. The backlight is for the three alerts a rider must
        // act on *now*; a route with a cue every kilometre would kick it ninety
        // times, which is battery spent to tell you something the band is
        // already showing.
        if (pattern != PATTERN_NONE && pattern != PATTERN_TURN) { _backlight(); }
    }

    private function _tone(tone as Attention.Tone, pattern as Number) as Void {
        if (_silent) { return; }
        if (!(Attention has :playTone)) { return; }
        try {
            // Inside the try, and probed with `has`. This was the one line in
            // the alert path that could take the app down: an unguarded read of
            // an optional settings field, outside the guard that exists for
            // exactly that -- in the path that runs at the moments that
            // already matter. An absent field means play the tone: a device
            // that will not say whether sound is on is not a device that has
            // asked for silence.
            var settings = System.getDeviceSettings();
            if ((settings has :tonesOn) && !settings.tonesOn) { return; }

            if (pattern != PATTERN_NONE && (Attention has :ToneProfile)) {
                Attention.playTone({:toneProfile => _profile(pattern)});
            } else {
                Attention.playTone(tone);
            }
        } catch (e) {
            // Tones are a courtesy; never let one interrupt a ride.
        }
    }

    //! Built at fire time rather than held as state. These are rare events, and
    //! an Alerts object that allocated three tone arrays on construction would
    //! be paying for them on every ride that never goes off course.
    //!
    //! Pitches sit near 2.7 kHz, where hearing is most sensitive and where a
    //! Garmin buzzer is loudest; a silent profile is how a gap is spelled. The
    //! rhythms are meant to be told apart with no memory for pitch at all:
    //! two-slow, three-slow, three-fast.
    private function _profile(pattern as Number) as Array<Attention.ToneProfile> {
        if (pattern == PATTERN_CLOSING) {
            // Rising and quick: something is coming up behind you.
            return [new Attention.ToneProfile(2200, 90),
                    new Attention.ToneProfile(0, 60),
                    new Attention.ToneProfile(2700, 90),
                    new Attention.ToneProfile(0, 60),
                    new Attention.ToneProfile(3200, 140)] as Array<Attention.ToneProfile>;
        }
        if (pattern == PATTERN_TURN) {
            // Two short, level notes. Deliberately the plainest thing in the
            // vocabulary: a junction is information, not a warning, and it will
            // happen ninety times on a route with a cue every kilometre. Level
            // rather than rising or falling, so it cannot be mistaken for the
            // falling off-course voice or the rising one that means a car.
            return [new Attention.ToneProfile(2400, 90),
                    new Attention.ToneProfile(0, 70),
                    new Attention.ToneProfile(2400, 90)] as Array<Attention.ToneProfile>;
        }
        if (pattern == PATTERN_WORSE) {
            // The off-course voice, said three times: same fact, and worse.
            return [new Attention.ToneProfile(2700, 250),
                    new Attention.ToneProfile(0, 120),
                    new Attention.ToneProfile(2300, 250),
                    new Attention.ToneProfile(0, 120),
                    new Attention.ToneProfile(1900, 350)] as Array<Attention.ToneProfile>;
        }
        // PATTERN_OFF_COURSE: falling, slow, twice. Wrong way.
        return [new Attention.ToneProfile(2700, 250),
                new Attention.ToneProfile(0, 120),
                new Attention.ToneProfile(1900, 350)] as Array<Attention.ToneProfile>;
    }

    //! The only alert channel this hardware has besides sound.
    //!
    //! It is not a substitute for vibration -- in direct sun it may be invisible
    //! -- but it costs nothing, it is the one cue that works while the wind is
    //! loudest, and at dusk it is genuinely the first thing you notice.
    private function _backlight() as Void {
        if (_silent) { return; }
        if (!(Attention has :backlight)) { return; }
        try {
            Attention.backlight(true);
        } catch (e) {
            // Throws when the device is in a low-power state. Never fatal.
        }
    }
}
