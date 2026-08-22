import Toybox.Activity;
import Toybox.Attention;
import Toybox.Lang;
import Toybox.System;

//! Audible alerts, fired on state transitions only.
//!
//! Dark cockpit: silence means all is well. Nothing here repeats while a
//! condition persists -- an alert you hear constantly is one you stop hearing.
//! Every alert is individually switchable, because an alert you cannot turn off
//! eventually gets ignored wholesale.
class Alerts {

    private var _gearLimit as Boolean = false;
    private var _radarUp as Boolean = false;
    private var _seenGear as Boolean = false;
    private var _seenRadar as Boolean = false;

    private var _gearEnabled as Boolean = true;
    private var _radarEnabled as Boolean = true;

    public function initialize(gearEnabled as Boolean, radarEnabled as Boolean) {
        _gearEnabled = gearEnabled;
        _radarEnabled = radarEnabled;
    }

    public function update(state as Core.RideState, info as Activity.Info or Null) as Void {
        _checkGear(info);
        _checkRadar(state);
    }

    //! Fires once when you reach either end of the cassette, and rearms only
    //! after you shift away. On a 1x that is the moment worth knowing about:
    //! there is nothing left to shift to.
    private function _checkGear(info as Activity.Info or Null) as Void {
        var index = null;
        var count = null;
        if (info != null) {
            index = (info has :rearDerailleurIndex) ? info.rearDerailleurIndex : null;
            count = (info has :rearDerailleurMax) ? info.rearDerailleurMax : null;
        }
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
            _tone(atHigh ? Attention.TONE_ALERT_HI : Attention.TONE_ALERT_LO);
        }
        _gearLimit = atLimit;
    }

    //! Radar coming and going matters because the ribbon's green means
    //! "checked, clear". Losing the sensor silently would leave you trusting a
    //! signal that is no longer being made.
    private function _checkRadar(state as Core.RideState) as Void {
        var up = state.radarAvailable();

        if (!_seenRadar) {
            _seenRadar = true;
            _radarUp = up;
            return;
        }

        if (up != _radarUp && _radarEnabled) {
            _tone(up ? Attention.TONE_SUCCESS : Attention.TONE_FAILURE);
        }
        _radarUp = up;
    }

    private function _tone(tone as Attention.Tone) as Void {
        if (!(Attention has :playTone)) { return; }
        if (!System.getDeviceSettings().tonesOn) { return; }
        try {
            Attention.playTone(tone);
        } catch (e) {
            // Tones are a courtesy; never let one interrupt a ride.
        }
    }
}
