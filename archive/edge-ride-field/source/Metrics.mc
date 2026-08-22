import Toybox.Activity;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;

//! Every metric the field can show, and how to turn it into display text.
//! Slot settings store these ids as numbers, so their values must stay stable.
module Metrics {

    enum MetricId {
        SPEED          = 0,
        HEART_RATE     = 1,
        GEAR           = 2,
        DIST_REMAINING = 3,
        DIST_RIDDEN    = 4,
        ETA            = 5,
        TIME_TO_GO     = 6,
        CLOCK          = 7,
        ELAPSED        = 8,
        GRADE          = 9,
        NET_CLIMB      = 10,
        NONE           = 11
    }

    const DASH = "--";

    //! Not every device carries every Activity.Info field -- navigation values in
    //! particular are missing on watches. Accessing an absent field is a hard
    //! crash, not a null, so every optional read goes through a `has` guard.
    function distToDest(info as Activity.Info) as Float or Null {
        return (info has :distanceToDestination) ? info.distanceToDestination : null;
    }

    function elevAtDest(info as Activity.Info) as Number or Null {
        return (info has :elevationAtDestination) ? info.elevationAtDestination : null;
    }

    function altOf(info as Activity.Info) as Float or Null {
        return (info has :altitude) ? info.altitude : null;
    }

    function frontTeeth(info as Activity.Info) as Number or Null {
        return (info has :frontDerailleurSize) ? info.frontDerailleurSize : null;
    }

    function rearTeeth(info as Activity.Info) as Number or Null {
        return (info has :rearDerailleurSize) ? info.rearDerailleurSize : null;
    }

    //! Rolling state the raw Activity.Info can't give us: a smoothed speed for
    //! arrival estimates, and the deltas needed to derive gradient.
    class Estimator {
        private var _speed as Float = 0.0;
        private var _lastAlt as Float or Null = null;
        private var _lastDist as Float or Null = null;
        private var _grade as Float or Null = null;

        //! Exponential moving average over ~2 minutes of riding, so the arrival
        //! estimate stops swinging wildly every time you crest a rise.
        public function update(info as Activity.Info) as Void {
            var s = info.currentSpeed;
            if (s != null && s > 0.5) {
                _speed = (_speed <= 0.0) ? s : (_speed * 0.99) + (s * 0.01);
            }

            var alt = altOf(info);
            var dist = info.elapsedDistance;
            if (alt != null && dist != null) {
                if (_lastAlt != null && _lastDist != null) {
                    var dd = dist - _lastDist;
                    if (dd >= 20.0) {
                        _grade = ((alt - _lastAlt) / dd) * 100.0;
                        _lastAlt = alt;
                        _lastDist = dist;
                    }
                } else {
                    _lastAlt = alt;
                    _lastDist = dist;
                }
            }
        }

        public function smoothedSpeed() as Float { return _speed; }
        public function grade() as Float or Null { return _grade; }

        //! Seconds to the end of the course, or null when we can't say.
        public function secondsRemaining(info as Activity.Info) as Number or Null {
            var d = distToDest(info);
            if (d == null || _speed < 0.5) { return null; }
            return (d / _speed).toNumber();
        }
    }

    function label(id as Number) as String {
        switch (id) {
            case SPEED:          return "SPEED";
            case HEART_RATE:     return "HEART";
            case GEAR:           return "GEAR";
            case DIST_REMAINING: return "REMAINING";
            case DIST_RIDDEN:    return "RIDDEN";
            case ETA:            return "ARRIVE";
            case TIME_TO_GO:     return "TO GO";
            case CLOCK:          return "TIME";
            case ELAPSED:        return "ELAPSED";
            case GRADE:          return "GRADE";
            case NET_CLIMB:      return "CLIMB TO GO";
        }
        return "";
    }

    function value(id as Number, info as Activity.Info, est as Estimator, force24 as Boolean) as String {
        switch (id) {
            case SPEED:          return _speed(info);
            case HEART_RATE:     return (info.currentHeartRate == null) ? DASH : info.currentHeartRate.toString();
            case GEAR:           return _gear(info);
            case DIST_REMAINING: return _distance(distToDest(info));
            case DIST_RIDDEN:    return _distance(info.elapsedDistance);
            case ETA:            return _eta(est.secondsRemaining(info), force24);
            case TIME_TO_GO:     return _duration(est.secondsRemaining(info));
            case CLOCK:          return _clock(force24);
            case ELAPSED:        return _duration(info.timerTime == null ? null : info.timerTime / 1000);
            case GRADE:          return (est.grade() == null) ? DASH : est.grade().format("%.1f") + "%";
            case NET_CLIMB:      return _netClimb(info);
        }
        return "";
    }

    //! True when this metric is a clock-style value that must not be unit-suffixed.
    function isMetric(id as Number) as Boolean {
        return id != NONE;
    }

    function _metricUnits() as Boolean {
        return System.getDeviceSettings().distanceUnits == System.UNIT_METRIC;
    }

    function _speed(info as Activity.Info) as String {
        var s = info.currentSpeed;
        if (s == null) { return DASH; }
        var v = _metricUnits() ? s * 3.6 : s * 2.23694;
        return v.format("%.1f");
    }

    function _distance(meters as Float or Null) as String {
        if (meters == null) { return DASH; }
        var v = _metricUnits() ? meters / 1000.0 : meters / 1609.344;
        return v.format("%.1f");
    }

    //! Real tooth counts from the derailleurs, e.g. "42x21".
    function _gear(info as Activity.Info) as String {
        var f = frontTeeth(info);
        var r = rearTeeth(info);
        if (r == null || r == 0) { return DASH; }
        if (f == null || f == 0) { return r.toString(); }
        return f.toString() + "x" + r.toString();
    }

    function _netClimb(info as Activity.Info) as String {
        var target = elevAtDest(info);
        var here = altOf(info);
        if (target == null || here == null) { return DASH; }
        var d = target - here;
        if (d < 0) { d = 0; }
        return _metricUnits() ? d.format("%d") : (d * 3.28084).format("%d");
    }

    function _clock(force24 as Boolean) as String {
        var t = System.getClockTime();
        return _hhmm(t.hour, t.min, force24);
    }

    function _eta(secs as Number or Null, force24 as Boolean) as String {
        if (secs == null) { return DASH; }
        var at = Gregorian.info(Time.now().add(new Time.Duration(secs)), Time.FORMAT_SHORT);
        return _hhmm(at.hour, at.min, force24);
    }

    function _hhmm(hour as Number, min as Number, force24 as Boolean) as String {
        var h = hour;
        if (!force24 && !System.getDeviceSettings().is24Hour) {
            h = hour % 12;
            if (h == 0) { h = 12; }
        }
        return h.format("%d") + ":" + min.format("%02d");
    }

    function _duration(secs as Number or Null) as String {
        if (secs == null) { return DASH; }
        var h = secs / 3600;
        var m = (secs % 3600) / 60;
        if (h > 0) { return h.format("%d") + ":" + m.format("%02d"); }
        return "0:" + m.format("%02d");
    }
}
