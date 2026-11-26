import Toybox.Activity;
import Toybox.Lang;
import Toybox.Test;

//! The 1 Hz tick (KEV-104).
//!
//! None of this could be tested before. `RideApp.onTick` was an AppBase method
//! driven by a Timer, and on 2026-08-24 a deleted line in it -- the only call
//! to applyPending() -- cost the field test its route while 203 tests passed.
//! These assert on `lastActions()`, the same way AlertTests assert on
//! `lastEvents()` rather than on sound: "nothing threw" would have passed
//! happily through that bug.

function _tickWith(options as Dictionary) as RideTick {
    return new RideTick(options);
}

function _did(t as RideTick, action as Number) as Boolean {
    return (t.lastActions() & action) != 0;
}

//! The regression that cost a field test. A downloaded route must be built.
(:test)
function tick_buildsADownloadedRoute(logger as Test.Logger) as Boolean {
    var state = new Core.RideState(false);
    var view = new RideView(state, new RideRecorder(true, Activity.SUB_SPORT_ROAD));
    var loader = new RouteLoader(state, view);
    var t = _tickWith({:state => state, :loader => loader, :view => view});

    loader.onRouteLoaded("test", fixtureStraight(40), [] as Array);
    Test.assertMessage(loader.hasPending(), "a route is waiting");
    Test.assertMessage(!state.hasRoute(), "and is not in core yet");

    t.tick(null);

    Test.assertMessage(_did(t, RideTick.BUILT_ROUTE), "the tick must build it");
    Test.assertMessage(state.hasRoute(), "so the route reaches core");
    Test.assertMessage(!loader.hasPending(), "and nothing is left pending");
    return true;
}

//! Building is the heaviest work the app does, so it gets the tick to itself.
(:test)
function tick_buildingARouteDoesNothingElse(logger as Test.Logger) as Boolean {
    var state = new Core.RideState(false);
    var view = new RideView(state, new RideRecorder(true, Activity.SUB_SPORT_ROAD));
    var loader = new RouteLoader(state, view);
    var recorder = new RideRecorder(true, Activity.SUB_SPORT_ROAD);
    var alerts = silentAlerts({:gear => true, :radar => true, :offCourse => true,
                               :climb => true, :climbWarnAt => 805});
    var t = _tickWith({:state => state, :loader => loader, :view => view,
                       :recorder => recorder, :alerts => alerts});

    loader.onRouteLoaded("test", fixtureStraight(40), [] as Array);
    t.tick(null);

    Test.assertMessage(_did(t, RideTick.BUILT_ROUTE), "built");
    Test.assertMessage(!_did(t, RideTick.UPDATED_CORE),
        "core must not also be updated on the build tick");
    Test.assertMessage(!_did(t, RideTick.DROVE_RECORDER), "nor the recorder");
    Test.assertMessage(!_did(t, RideTick.UPDATED_ALERTS), "nor the alerts");
    return true;
}

//! A new route resets the alerts, or the old route's off-course state rings as
//! a "return" to a route you were never off (KEV-65's cousin).
(:test)
function tick_buildingARouteResetsTheAlerts(logger as Test.Logger) as Boolean {
    var state = new Core.RideState(false);
    var view = new RideView(state, new RideRecorder(true, Activity.SUB_SPORT_ROAD));
    var loader = new RouteLoader(state, view);
    var alerts = silentAlerts({:gear => true, :radar => true, :offCourse => true,
                               :climb => true, :climbWarnAt => 805});
    var t = _tickWith({:state => state, :loader => loader, :view => view, :alerts => alerts});

    // Go off course on the old route, so there is state to carry over.
    alerts.updateFrom(true, 40.0, false, null, null, null, null, null);
    Test.assertMessage(alerts.lastEvents() != Alerts.EVENT_NONE, "off course on the old route");

    loader.onRouteLoaded("test", fixtureStraight(40), [] as Array);
    t.tick(null);

    // Now on course on the new route: must not announce a return.
    alerts.updateFrom(false, 2.0, false, null, null, null, null, null);
    Test.assertEqualMessage(alerts.lastEvents(), Alerts.EVENT_NONE,
        "a new route must not ring as a return to the old one");
    return true;
}

//! An ordinary tick with no position still drives everything downstream.
(:test)
function tick_anOrdinaryTickDrivesCoreRecorderAndAlerts(logger as Test.Logger) as Boolean {
    var state = new Core.RideState(false);
    var recorder = new RideRecorder(true, Activity.SUB_SPORT_ROAD);
    var alerts = silentAlerts({:gear => true, :radar => true, :offCourse => true,
                               :climb => true, :climbWarnAt => 805});
    var t = _tickWith({:state => state, :recorder => recorder, :alerts => alerts});

    t.tick(null);

    Test.assertMessage(_did(t, RideTick.UPDATED_CORE), "core is updated every tick");
    Test.assertMessage(_did(t, RideTick.DROVE_RECORDER), "the recorder is driven every tick");
    Test.assertMessage(_did(t, RideTick.UPDATED_ALERTS), "and the alerts");
    Test.assertMessage(!_did(t, RideTick.BUILT_ROUTE), "with no route to build");
    return true;
}

//! KEV-102: telemetry must not be sampled once the ride has ended.
(:test)
function tick_doesNotSampleTelemetryWithoutARide(logger as Test.Logger) as Boolean {
    var state = new Core.RideState(false);
    var recorder = new RideRecorder(true, Activity.SUB_SPORT_ROAD);
    var log = new RideLog();
    recorder.setLog(log);
    var t = _tickWith({:state => state, :recorder => recorder, :log => log});

    t.tick(null);
    Test.assertMessage(!_did(t, RideTick.SAMPLED_LOG),
        "no ride, no sample -- this is the crash that lost two field rides");

    if (Toybox has :ActivityRecording) {
        recorder.start();
        t.tick(null);
        Test.assertMessage(_did(t, RideTick.SAMPLED_LOG), "an open ride is sampled");

        recorder.save();
        t.tick(null);
        Test.assertMessage(!_did(t, RideTick.SAMPLED_LOG),
            "and the tick after a save must not write to a closed session");
    }
    return true;
}

//! Deferred work happens once, on the next tick, and not again.
(:test)
function tick_deferredWorkRunsOnceEach(logger as Test.Logger) as Boolean {
    var state = new Core.RideState(false);
    var t = _tickWith({:state => state});

    t.requestCachedRoute();
    t.requestRouteList();

    t.tick(null);
    Test.assertMessage(_did(t, RideTick.POLLED_CACHE), "the cache is polled");
    Test.assertMessage(_did(t, RideTick.LISTED_ROUTES), "the list is requested");

    t.tick(null);
    Test.assertMessage(!_did(t, RideTick.POLLED_CACHE), "the cache is not polled again");
    Test.assertMessage(!_did(t, RideTick.LISTED_ROUTES), "nor the list requested again");
    return true;
}

//! The demo feeds Core.Radar through its real ingestion path (KEV-86).
(:test)
function tick_theDemoRadarReachesCore(logger as Test.Logger) as Boolean {
    var state = new Core.RideState(true);
    var t = _tickWith({:state => state, :radarWalk => new DemoRide.RadarWalk()});

    // The walk is silent in one phase of its cycle, so drive several ticks and
    // assert it reaches core at least once rather than on every tick.
    var fed = false;
    for (var i = 0; i < 6; i += 1) {
        t.tick(null);
        if (_did(t, RideTick.FED_RADAR)) { fed = true; }
    }
    Test.assertMessage(fed, "the demo radar must reach Core.Radar");
    return true;
}
