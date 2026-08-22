import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;

//! Complication values for the face. Ids are persisted in settings as numbers,
//! so their values must stay stable -- append new ones at the end.
module FaceData {

    enum ComplicationId {
        STEPS       = 0,
        HEART_RATE  = 1,
        BATTERY     = 2,
        CALORIES    = 3,
        FLOORS      = 4,
        ACTIVE_MIN  = 5,
        DISTANCE    = 6,
        DATE        = 7,
        NONE        = 8
    }

    const DASH = "--";

    function label(id as Number) as String {
        switch (id) {
            case STEPS:      return "STEPS";
            case HEART_RATE: return "HEART";
            case BATTERY:    return "BATTERY";
            case CALORIES:   return "CAL";
            case FLOORS:     return "FLOORS";
            case ACTIVE_MIN: return "ACTIVE";
            case DISTANCE:   return "DIST";
            case DATE:       return "DATE";
        }
        return "";
    }

    function value(id as Number) as String {
        switch (id) {
            case STEPS:      return _steps();
            case HEART_RATE: return _heartRate();
            case BATTERY:    return System.getSystemStats().battery.format("%d") + "%";
            case CALORIES:   return _fromInfo(:calories);
            case FLOORS:     return _fromInfo(:floorsClimbed);
            case ACTIVE_MIN: return _activeMinutes();
            case DISTANCE:   return _distance();
            case DATE:       return _date();
        }
        return "";
    }

    //! Goal progress 0.0-1.0 for complications that have one, else null.
    function progress(id as Number) as Float or Null {
        var info = ActivityMonitor.getInfo();
        if (info == null) { return null; }
        if (id == STEPS && (info has :steps) && (info has :stepGoal)) {
            var s = info.steps;
            var g = info.stepGoal;
            if (s != null && g != null && g > 0) { return _clamp(s.toFloat() / g); }
        }
        if (id == BATTERY) {
            return _clamp(System.getSystemStats().battery / 100.0);
        }
        return null;
    }

    function _clamp(v as Float) as Float {
        if (v < 0.0) { return 0.0; }
        if (v > 1.0) { return 1.0; }
        return v;
    }

    function _steps() as String {
        var info = ActivityMonitor.getInfo();
        if (info == null || !(info has :steps) || info.steps == null) { return DASH; }
        return info.steps.toString();
    }

    function _heartRate() as String {
        var act = Activity.getActivityInfo();
        if (act != null && (act has :currentHeartRate) && act.currentHeartRate != null) {
            return act.currentHeartRate.toString();
        }
        var it = ActivityMonitor.getHeartRateHistory(1, true);
        if (it != null) {
            var s = it.next();
            if (s != null && s.heartRate != null && s.heartRate != ActivityMonitor.INVALID_HR_SAMPLE) {
                return s.heartRate.toString();
            }
        }
        return DASH;
    }

    function _fromInfo(field as Symbol) as String {
        var info = ActivityMonitor.getInfo();
        if (info == null || !(info has field)) { return DASH; }
        var v = info[field];
        return (v == null) ? DASH : v.toString();
    }

    function _activeMinutes() as String {
        var info = ActivityMonitor.getInfo();
        if (info == null || !(info has :activeMinutesDay) || info.activeMinutesDay == null) { return DASH; }
        return info.activeMinutesDay.total.toString();
    }

    function _distance() as String {
        var info = ActivityMonitor.getInfo();
        if (info == null || !(info has :distance) || info.distance == null) { return DASH; }
        var metres = info.distance / 100.0;
        var metric = System.getDeviceSettings().distanceUnits == System.UNIT_METRIC;
        return (metric ? metres / 1000.0 : metres / 1609.344).format("%.1f");
    }

    function _date() as String {
        var t = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        return t.day_of_week.toUpper() + " " + t.day.format("%d");
    }
}
