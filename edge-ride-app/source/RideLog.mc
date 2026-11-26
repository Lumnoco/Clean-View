import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.FitContributor;
import Toybox.Lang;
import Toybox.Position;
import Toybox.System;

//! Ride telemetry for the field test (KEV-100).
//!
//! Everything in this project is verified in a simulator and nothing on a
//! moving bike. This is what makes the first ride produce evidence rather than
//! impressions -- "the banner felt late" becomes a distance and a timestamp
//! that can be plotted against the route afterwards.
//!
//! **Telemetry is a courtesy; the ride is not.** Every call here is guarded and
//! every failure is silent, on exactly the reasoning `Alerts._tone` uses for a
//! tone: a device that refuses developer fields, a `createField` that answers
//! null, a write that throws -- each must cost the numbers and never the FIT.
//! `RideRecorder` is one of the two components that can lose a ride, and this
//! was added the night before it was first exercised on a bike.
//!
//! Two channels, answering different questions:
//!
//! - **FIT developer fields**, once a second, alongside speed and heart rate.
//!   They reach Garmin Connect and survive export.
//! - **`System.println`** into `CIQ_LOG`, for *events only*. That file is small
//!   and rotates, so sampling into it at 1 Hz would overwrite the ride within
//!   the hour. The FIT says what the numbers were; the log says what happened.
class RideLog {

    // Field ids are persisted in the FIT and read back by whatever plots it, so
    // they are as fixed as the wire format. Never renumber; only append.
    private const F_OFF_COURSE = 0;
    private const F_GPS        = 1;
    private const F_THREAT     = 2;
    private const F_HR_ZONE    = 3;
    private const F_CORE_MS    = 4;
    private const F_ALERT_MASK = 5;
    private const F_NEXT_TURN  = 6;
    private const F_ALERTS     = 10;
    private const F_RETRIES    = 11;
    private const F_WORST      = 12;

    private var _offCourse as FitContributor.Field or Null = null;
    private var _gps as FitContributor.Field or Null = null;
    private var _threat as FitContributor.Field or Null = null;
    private var _hrZone as FitContributor.Field or Null = null;
    private var _coreMs as FitContributor.Field or Null = null;
    private var _alertMask as FitContributor.Field or Null = null;
    private var _nextTurn as FitContributor.Field or Null = null;

    private var _alertsField as FitContributor.Field or Null = null;
    private var _retriesField as FitContributor.Field or Null = null;
    private var _worstField as FitContributor.Field or Null = null;

    private var _alerts as Number = 0;
    private var _retries as Number = 0;
    private var _worstSeen as Number = 0;
    private var _attached as Boolean = false;

    public function initialize() {}

    //! Alerts counted so far this ride. The test seam for the session total,
    //! which cannot be read back out of a FitContributor field.
    public function alertCount() as Number { return _alerts; }

    //! True once the FIT fields exist. False is a perfectly good ride.
    public function isAttached() as Boolean { return _attached; }

    //! Create the developer fields on a session that has just been made.
    //!
    //! Called by RideRecorder rather than by the app, so the session never has
    //! to be handed out to anyone -- `docs/core-api.md` is already unhappy
    //! about one accessor that leaks an internal object, and this is not going
    //! to be the second.
    public function attach(session as ActivityRecording.Session or Null) as Void {
        if (session == null || _attached) { return; }
        try {
            _offCourse = session.createField("off_course_m", F_OFF_COURSE,
                FitContributor.DATA_TYPE_FLOAT,
                {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "m"});
            _gps = session.createField("gps_quality", F_GPS,
                FitContributor.DATA_TYPE_UINT8,
                {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "q"});
            _threat = session.createField("radar_threat", F_THREAT,
                FitContributor.DATA_TYPE_UINT8,
                {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "lvl"});
            _hrZone = session.createField("hr_zone", F_HR_ZONE,
                FitContributor.DATA_TYPE_UINT8,
                {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "z"});
            _coreMs = session.createField("core_ms", F_CORE_MS,
                FitContributor.DATA_TYPE_UINT16,
                {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "ms"});

            // The alert bitmask, per second. The first ride recorded only a
            // session total, which counted *ticks on which something fired* --
            // 3 and 4 across two rides, against 8 samples of a car closing
            // fast. It could not say which alert, or when. Both questions are
            // the whole reason to record alerts at all: "was the off-course
            // tone late at that junction" is answerable from a timestamped
            // mask and from nothing else.
            _alertMask = session.createField("alert_mask", F_ALERT_MASK,
                FitContributor.DATA_TYPE_UINT16,
                {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "bits"});

            // Distance to the next cue, so a banner that felt late can be
            // checked against where the rider actually was. Feeds the open
            // question on KEV-96 about whether 500 m is the right lead.
            // 65535 means no cue pending -- a real distance can never reach it,
            // and 0 would be a lie about a junction underneath you.
            _nextTurn = session.createField("next_turn_m", F_NEXT_TURN,
                FitContributor.DATA_TYPE_UINT16,
                {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "m"});

            _alertsField = session.createField("alerts_fired", F_ALERTS,
                FitContributor.DATA_TYPE_UINT16,
                {:mesgType => FitContributor.MESG_TYPE_SESSION, :units => "n"});
            _retriesField = session.createField("chunk_retries", F_RETRIES,
                FitContributor.DATA_TYPE_UINT16,
                {:mesgType => FitContributor.MESG_TYPE_SESSION, :units => "n"});
            _worstField = session.createField("worst_threat", F_WORST,
                FitContributor.DATA_TYPE_UINT8,
                {:mesgType => FitContributor.MESG_TYPE_SESSION, :units => "lvl"});

            _attached = true;
            event("fit fields attached");
        } catch (e) {
            // A device that will not take developer fields still records a
            // perfectly good ride. Drop the lot and say so in the log.
            _offCourse = null; _gps = null; _threat = null;
            _hrZone = null; _coreMs = null; _alertMask = null; _nextTurn = null;
            _alertsField = null; _retriesField = null; _worstField = null;
            _attached = false;
            event("fit fields unavailable: " + e.getErrorMessage());
        }
    }

    //! One sample. Called from the app tick, after core has been updated.
    //!
    //! `coreMs` is the whole core update, not `locate()` alone -- it includes
    //! the cue sheet walk and the climb lookup. Named for what it measures
    //! rather than for the question it was added to answer (KEV-67), because a
    //! number that is read as narrower than it is will mislead someone later.
    public function record(state as Core.RideState, info as Activity.Info or Null,
                           coreMs as Number, hrZone as Number or Null) as Void {
        if (!_attached) { return; }
        try {
            var d = state.offCourseDistance();
            _set(_offCourse, (d == null) ? -1.0 : d);

            // Saturates at 5 whenever the fix is fine, which is most of a ride
            // -- the first field test read a constant 5 for 4300 samples. That
            // is the channel working, not failing: 0 means no fix at all and
            // the low values only appear under cover, which is exactly when
            // something else will need explaining.
            var q = 0;
            if (info != null && (info has :currentLocationAccuracy)
                && info.currentLocationAccuracy != null) {
                q = (info.currentLocationAccuracy as Number) + 1;
            }
            _set(_gps, q);

            var t = state.radarWorst();
            // 255 rather than 0: "the radar said nothing" is not "the road is
            // clear", and a channel that conflates them would answer the wrong
            // question when this is plotted (see radarWorst's own comment).
            _set(_threat, (t == null) ? 255 : t);
            if (t != null && t > _worstSeen) { _worstSeen = t; }

            _set(_hrZone, (hrZone == null) ? 0 : hrZone);
            _set(_coreMs, (coreMs < 0) ? 0 : coreMs);

            var turn = state.nextTurnDistance();
            _set(_nextTurn, (turn == null || turn > 65000.0) ? 65535 : turn.toNumber());
        } catch (e) {
            // Never let a sample interrupt a ride.
        }
    }

    //! The session these fields belonged to has ended.
    //!
    //! A `FitContributor.Field` is owned by the session that created it, so
    //! holding one past the end of that session is holding a dangling handle:
    //! writing to it throws Invalid Value, and -- worse -- leaving `_attached`
    //! true makes the *next* `attach()` return early, so the next ride silently
    //! records no telemetry at all while aiming its writes at a dead session.
    //!
    //! Reproduced as `savecrash_secondRideAfterASave` before it was fixed.
    //! Both ways of ending a ride must come through here, which is the same
    //! argument KEV-97 made for `_end()` -- and this is exactly the asymmetry
    //! that issue removed, reintroduced by telemetry a few hours later:
    //! `save()` called `finish()` and `discard()` called nothing.
    public function detach() as Void {
        _offCourse = null; _gps = null; _threat = null;
        _hrZone = null; _coreMs = null; _alertMask = null; _nextTurn = null;
        _alertsField = null; _retriesField = null; _worstField = null;
        _attached = false;
        _alerts = 0;
        _retries = 0;
        _worstSeen = 0;
    }

    //! Alert transitions, as a bitmask from Alerts.lastEvents().
    //!
    //! The mask is written to the record so each alert is locatable in time and
    //! by type; the session total counts *alerts*, not ticks. Two rides
    //! reported 3 and 4 under the old counting, which said nothing about which
    //! alert fired or when -- and a tick that fires two alerts at once counted
    //! as one.
    public function alerts(mask as Number) as Void {
        if (_attached) { _set(_alertMask, mask); }
        if (mask == 0) { return; }
        _alerts += _bits(mask);
        event("alert mask=" + mask);
    }

    //! How many alerts are in this mask. Monkey C has no popcount.
    private function _bits(mask as Number) as Number {
        var n = 0;
        var m = mask;
        while (m != 0) {
            n += (m & 1);
            m = m >> 1;
        }
        return n;
    }

    public function retry(what as String) as Void {
        _retries += 1;
        event("retry " + what);
    }

    //! Write the session totals. Called before the session is saved.
    public function finish() as Void {
        if (!_attached) { return; }
        try {
            _set(_alertsField, _alerts);
            _set(_retriesField, _retries);
            _set(_worstField, _worstSeen);
        } catch (e) {
        }
        event("totals alerts=" + _alerts + " retries=" + _retries
              + " worst=" + _worstSeen);
    }

    //! One line in CIQ_LOG, stamped with the device timer so events can be put
    //! in order against the FIT afterwards.
    public function event(text as String) as Void {
        try {
            System.println("[ride " + System.getTimer() + "] " + text);
        } catch (e) {
        }
    }

    private function _set(field as FitContributor.Field or Null, value as Numeric) as Void {
        if (field == null) { return; }
        try {
            (field as FitContributor.Field).setData(value);
        } catch (e) {
        }
    }
}
