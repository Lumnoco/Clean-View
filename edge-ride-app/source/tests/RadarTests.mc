import Toybox.AntPlus;
import Toybox.Lang;
import Toybox.Test;

//! Radar model tests.
//!
//! `AntPlus.RadarTarget` cannot be constructed in a test, which is why
//! Radar.ingest() takes plain [range, speed, level, side] arrays. These drive
//! that seam directly.
//!
//! Note: Test.assertEqual* takes Lang.Object, so null is not a valid argument.
//! A literal null is a compile error; a value merely *typed* nullable compiles
//! and then crashes the run. Assert nullness with Test.assert(x == null).

function _raw(range, speed, level, side) as Array {
    return [range, speed, level, side];
}

(:test)
function radar_isUnavailableBeforeAnyReport(logger as Test.Logger) as Boolean {
    var r = new Core.Radar();
    Test.assertEqualMessage(r.isAvailable(1000), false, "silent radar must not report available");
    Test.assert(r.worst(1000) == null);
    Test.assertEqualMessage(r.threats(1000).size(), 0, "no targets before any report");
    return true;
}

(:test)
function radar_emptyReportMeansClearNotUnknown(logger as Test.Logger) as Boolean {
    // An empty report is still evidence the radar is alive. This is the whole
    // reason the UI can paint green rather than grey.
    var r = new Core.Radar();
    r.ingest([] as Array<Array>, 10000);
    Test.assertEqualMessage(r.isAvailable(10000), true, "empty report still proves liveness");
    Test.assertEqualMessage(r.worst(10000), Core.THREAT_NONE, "empty report means clear");
    return true;
}

(:test)
function radar_sortsTargetsNearestFirst(logger as Test.Logger) as Boolean {
    var r = new Core.Radar();
    r.ingest([
        _raw(80.0, 3.0, AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING, AntPlus.THREAT_SIDE_NO_SIDE),
        _raw(20.0, 1.0, AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING, AntPlus.THREAT_SIDE_LEFT),
        _raw(50.0, 9.0, AntPlus.THREAT_LEVEL_VEHICLE_FAST_APPROACHING, AntPlus.THREAT_SIDE_RIGHT)
    ] as Array<Array>, 500);

    var t = r.threats(500);
    Test.assertEqualMessage(t.size(), 3, "expected three targets");
    logger.debug("ranges: " + t[0].range + ", " + t[1].range + ", " + t[2].range);
    Test.assertEqualMessage(t[0].range.toNumber(), 20, "nearest first");
    Test.assertEqualMessage(t[1].range.toNumber(), 50, "then 50");
    Test.assertEqualMessage(t[2].range.toNumber(), 80, "then 80");
    return true;
}

(:test)
function radar_worstThreatWins(logger as Test.Logger) as Boolean {
    // One fast vehicle outranks any number of slow ones -- the ribbon must go
    // red, not amber.
    var r = new Core.Radar();
    r.ingest([
        _raw(30.0, 1.0, AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING, AntPlus.THREAT_SIDE_NO_SIDE),
        _raw(90.0, 12.0, AntPlus.THREAT_LEVEL_VEHICLE_FAST_APPROACHING, AntPlus.THREAT_SIDE_NO_SIDE),
        _raw(40.0, 2.0, AntPlus.THREAT_LEVEL_NO_THREAT, AntPlus.THREAT_SIDE_NO_SIDE)
    ] as Array<Array>, 500);
    Test.assertEqualMessage(r.worst(500), Core.THREAT_FAST, "fast approaching must win");
    return true;
}

(:test)
function radar_mapsThreatSide(logger as Test.Logger) as Boolean {
    var r = new Core.Radar();
    r.ingest([
        _raw(10.0, 1.0, AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING, AntPlus.THREAT_SIDE_LEFT),
        _raw(20.0, 1.0, AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING, AntPlus.THREAT_SIDE_RIGHT)
    ] as Array<Array>, 500);
    var t = r.threats(500);
    Test.assertEqualMessage(t[0].onLeft, true, "first is on the left");
    Test.assertEqualMessage(t[0].onRight, false, "first is not on the right");
    Test.assertEqualMessage(t[1].onRight, true, "second is on the right");
    return true;
}

(:test)
function radar_goesUnavailableWhenItStopsReporting(logger as Test.Logger) as Boolean {
    // A dropped sensor must not leave a stale "clear" on screen -- that would
    // be false reassurance, worse than showing nothing.
    var r = new Core.Radar();
    r.ingest([
        _raw(25.0, 5.0, AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING, AntPlus.THREAT_SIDE_NO_SIDE)
    ] as Array<Array>, 100000);

    Test.assertEqualMessage(r.isAvailable(104999), true, "still fresh just under the timeout");
    Test.assertEqualMessage(r.isAvailable(105001), false, "stale just over the timeout");
    Test.assert(r.worst(105001) == null);
    Test.assertEqualMessage(r.threats(105001).size(), 0, "stale targets must not be returned");
    return true;
}
