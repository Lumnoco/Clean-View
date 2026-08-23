import Toybox.Lang;
import Toybox.System;

//! Unit formatting, inherited from the device.
//!
//! A rider who thinks in miles must be told miles: converting in your head at
//! 30 km/h with a car behind you is exactly the sort of work a cockpit exists to
//! remove. So distance and speed follow `distanceUnits`, and elevation follows
//! `elevationUnits` -- Garmin keeps them apart, and riders do use miles with
//! metres of climbing.
//!
//! When the device will not say, this falls back to **statute**, not metric.
//! A silent wrong guess is possible either way; guessing the way this device's
//! owner rides is the better bet.
//!
//! Formatting only. Nothing here decides anything about the ride -- thresholds
//! stay in metres in core, and are converted at the moment they are drawn.
module Units {

    //! Cached: getDeviceSettings() is a syscall and every one of these is called
    //! several times a second. Cleared by refresh() when the setting changes.
    var _distanceMetric as Boolean or Null = null;
    var _elevationMetric as Boolean or Null = null;

    const METRES_PER_MILE = 1609.344;
    const FEET_PER_METRE = 3.28084;

    //! Call from AppBase.onSettingsChanged: the units can be changed mid-ride
    //! from the device's own settings, and the screen should simply follow.
    function refresh() as Void {
        _distanceMetric = null;
        _elevationMetric = null;
    }

    function metric() as Boolean {
        if (_distanceMetric == null) { _distanceMetric = _readDistance(); }
        return _distanceMetric as Boolean;
    }

    function elevationMetric() as Boolean {
        if (_elevationMetric == null) { _elevationMetric = _readElevation(); }
        return _elevationMetric as Boolean;
    }

    //! The two readers are spelled out rather than parameterised because `has`
    //! takes a symbol literal, not a symbol in a variable. Monkey C also has no
    //! `private` at module level, so both are unavoidably public.
    function _readDistance() as Boolean {
        try {
            var s = System.getDeviceSettings();
            // Optional settings fields must be probed with `has`; which ones a
            // device carries varies, and reading an absent one is a crash.
            if (s == null || !(s has :distanceUnits) || s.distanceUnits == null) { return false; }
            return s.distanceUnits == System.UNIT_METRIC;
        } catch (e) {
            return false;
        }
    }

    function _readElevation() as Boolean {
        try {
            var s = System.getDeviceSettings();
            if (s == null || !(s has :elevationUnits) || s.elevationUnits == null) {
                // No separate elevation preference: follow distance rather than
                // showing a rider miles of road and metres of climbing.
                return metric();
            }
            return s.elevationUnits == System.UNIT_METRIC;
        } catch (e) {
            return metric();
        }
    }

    // -- long distances: the ride, the course ---------------------------------

    //! Kilometres or miles, one decimal. The unit is not included: these go in
    //! big number cells whose label carries it.
    function long(metres as Float) as String {
        if (metric()) { return (metres / 1000.0).format("%.1f"); }
        return (metres / METRES_PER_MILE).format("%.1f");
    }

    function longLabel() as String {
        return metric() ? "KM" : "MI";
    }

    // -- near distances: the next turn, the climb ahead, the way back ---------
    //
    // These switch unit as they shrink, because at 3 km "3.0 km" is the useful
    // form and at 40 m "0.0 km" is not. The crossover is a whole unit either
    // side, which is also where riders' own language changes.

    //! The number alone, for drawing at a different size to its unit.
    function nearValue(metres as Float) as String {
        if (metric()) {
            if (_whole(metres) >= 1000) { return (metres / 1000.0).format("%.1f"); }
            return _whole(metres).toString();
        }
        var feet = metres * FEET_PER_METRE;
        if (_whole(feet) >= 1000) { return (metres / METRES_PER_MILE).format("%.1f"); }
        return _whole(feet).toString();
    }

    function nearUnit(metres as Float) as String {
        if (metric()) { return (_whole(metres) >= 1000) ? "km" : "m"; }
        return (_whole(metres * FEET_PER_METRE) >= 1000) ? "mi" : "ft";
    }

    function near(metres as Float) as String {
        return nearValue(metres) + " " + nearUnit(metres);
    }

    //! Rounded, not truncated, and the unit is chosen from the rounded value so
    //! the two can never disagree.
    //!
    //! `format("%d")` truncates: 152.4 m is 500.00 ft and printed itself as
    //! "499 ft". A junction sign that is systematically a unit short is a small
    //! error that is always in the same direction, which is the kind riders
    //! learn to distrust. Distances here are never negative, so adding a half is
    //! rounding.
    function _whole(x as Float) as Number {
        return (x + 0.5).toNumber();
    }

    // -- speed ----------------------------------------------------------------

    function speed(mps as Float) as String {
        if (metric()) { return (mps * 3.6).format("%.1f"); }
        return (mps * 3600.0 / METRES_PER_MILE).format("%.1f");
    }

    function speedLabel() as String {
        return metric() ? "KM/H" : "MPH";
    }

    // -- elevation ------------------------------------------------------------

    //! Metres or feet, whole units, with the unit attached: ascent numbers are
    //! small and always sit beside something else.
    function elevation(metres as Float) as String {
        if (elevationMetric()) { return _whole(metres).toString() + " m"; }
        return _whole(metres * FEET_PER_METRE).toString() + " ft";
    }
}
