import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Lang;
import Toybox.System;

//! Owns the FIT recording lifecycle. A device app replaces the native ride, so
//! start/stop/save is entirely ours -- getting this wrong loses someone's ride.
class RideRecorder {

    private var _session as ActivityRecording.Session or Null;

    public function initialize() {
    }

    public function isRecording() as Boolean {
        return (_session != null) && _session.isRecording();
    }

    public function start() as Void {
        if (!(Toybox has :ActivityRecording)) { return; }
        if (_session == null) {
            _session = ActivityRecording.createSession({
                :name => "Ride",
                :sport => Activity.SPORT_CYCLING,
                :subSport => Activity.SUB_SPORT_GRAVEL_CYCLING
            });
        }
        if (_session != null && !_session.isRecording()) {
            _session.start();
        }
    }

    public function pause() as Void {
        if (isRecording()) {
            _session.stop();
        }
    }

    //! Stop and persist. After this the session is spent.
    public function save() as Void {
        if (_session == null) { return; }
        if (_session.isRecording()) {
            _session.stop();
        }
        _session.save();
        _session = null;
    }

    public function discard() as Void {
        if (_session == null) { return; }
        if (_session.isRecording()) {
            _session.stop();
        }
        _session.discard();
        _session = null;
    }

    public function addLap() as Void {
        if (isRecording()) {
            _session.addLap();
        }
    }
}
