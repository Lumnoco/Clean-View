import Toybox.Activity;
import Toybox.AntPlus;
import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class RideApp extends Application.AppBase {

    private var _state as Core.RideState or Null;
    private var _recorder as RideRecorder or Null;
    private var _routes as Array or Null = null;
    private var _alerts as Alerts or Null;
    private var _view as RideView or Null;
    private var _tick as Timer.Timer or Null;
    private var _radarWalk as DemoRide.RadarWalk or Null;
    private var _log as RideLog or Null;
    private var _rider as DemoRide.Rider or Null;
    private var _client as RouteClient or Null;
    private var _loader as RouteLoader or Null;
    private var _pendingRouteList as Boolean = false;
    private var _pendingCachedRoute as Boolean = false;
    private var _demo as Boolean = false;

    public function initialize() {
        AppBase.initialize();
    }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        // One switch for every piece of fake data in the app. Off by default;
        // see DemoRide for why that matters.
        _demo = DemoRide.enabled();

        var climbWarnAt = _propNum("climbWarnAt", 805);

        _state = new Core.RideState(_demo);
        _recorder = new RideRecorder(_prop("autoPause", true), _subSport());
        // Telemetry for the field test (KEV-100). Constructed unconditionally:
        // it costs nothing until a session exists, and a ride that turns out to
        // be worth analysing is not one you can go back and instrument.
        _log = new RideLog();
        (_recorder as RideRecorder).setLog(_log);
        _alerts = new Alerts({
            :gear        => _prop("alertGearLimit", true),
            // Two switches, because they are alerts about different things: one
            // is the sensor's connectivity, the other is a vehicle closing.
            :radar       => _prop("alertRadarState", true),
            :radarThreat => _prop("alertRadarThreat", true),
            :offCourse   => _prop("alertOffCourse", true),
            :climb       => _prop("alertClimb", true),
            // Deliberately the same distance the climb strip warns at, so the
            // tone and the screen never disagree.
            :climbWarnAt => climbWarnAt
        });
        _view = new RideView(_state, _recorder);
        _view.setDemo(_demo);

        if (_demo) {
            _radarWalk = new DemoRide.RadarWalk();
            _view.setFakeGear(5);
            _view.setFakeHeartRate(148);
        }

        // App settings win when present; otherwise fall back to the compiled-in
        // values, since a sideloaded app's settings do not reliably reach
        // Garmin Connect Mobile.
        _client = new RouteClient(_propStr("proxyUrl", Config.PROXY_URL),
                                  _propStr("proxyToken", Config.PROXY_TOKEN));
        _loader = new RouteLoader(_state, _view);
        (_loader as RouteLoader).setLog(_log);

        // The last downloaded route is replayed from storage on every start,
        // whether or not a proxy is configured and whether or not a phone is in
        // range. That is the whole point of KEV-68: the stated normal case for
        // this app is a trailhead with no signal, and until now that was the
        // one case it could not serve. Deferred to the first tick with the
        // route list, for the same reason -- and skipped in demo, which walks
        // its own built-in route.
        _pendingCachedRoute = !_demo;

        if ((_client as RouteClient).isConfigured()) {
            // Deferred to the first tick, not started here: a web request from
            // getInitialView runs before the view is on screen and the app is
            // fully started, which takes the app down with a Connect IQ error.
            _pendingRouteList = true;
            _view.setStatus("LOADING ROUTES");
        } else if (_demo) {
            // No proxy, but the demo is armed: walk the built-in route so the
            // map and the window paging can be exercised without riding.
            _state.loadRoute(DemoRide.coords(), null);
            _rider = new DemoRide.Rider(7.5);
            _view.setFakeSpeed(_rider.speed());
        } else {
            // No proxy and no demo. Say so plainly: the app is still useful as
            // a recorder, and inventing a route to look busy would be worse.
            _view.setStatus("NO ROUTE PROXY");
        }
        _view.setClimbWarnAt(climbWarnAt);

        _tick = new Timer.Timer();
        _tick.start(method(:onTick), 1000, true);

        return [_view, new RideDelegate(_recorder)];
    }

    //! One hertz: feed core and the recorder.
    //!
    //! Deliberately does NOT call requestUpdate(). The SDK already drives
    //! onUpdate() at 1Hz for map views, and forcing a second repaint on top of
    //! that exhausts the tile pipeline -- the map renders for a few seconds and
    //! then paints its empty state over everything.
    public function onTick() as Void {
        if (_state == null) { return; }

        // Apply a downloaded route before anything else this tick, and do
        // nothing else afterwards: the build is the heaviest work the app does.
        //
        // Deleting this line is what made a route impossible to load on the
        // 2026-08-24 field test (KEV-103). The download completed, the pill
        // said BUILDING ROUTE, and nothing ever built it, because this is the
        // only caller of applyPending() in the app.
        if (_loader != null && (_loader as RouteLoader).hasPending()) {
            (_loader as RouteLoader).applyPending();
            // The route just changed underneath every alert. Without this the
            // old route's off-course state would ring as you "return" to a
            // route you were never off.
            if (_alerts != null) { (_alerts as Alerts).reset(); }
            return;
        }

        // The demo's radar reports through the real ingestion path, so the
        // ribbon draws from Core.Radar exactly as it does on a bike. See
        // DemoRide.RadarWalk for why a painted threat level was not enough.
        if (_radarWalk != null) {
            var raw = (_radarWalk as DemoRide.RadarWalk).step(System.getTimer());
            if (raw != null) {
                _state.ingestRadar(raw as Array<Array>, System.getTimer());
            }
        }

        if (_pendingCachedRoute) {
            _pendingCachedRoute = false;
            try {
                (_client as RouteClient).loadFromCache(_loader as RouteLoader);
            } catch (e) {
                // A cache that will not read must never cost the rider the
                // ride. Silent on purpose: the pill belongs to the route list,
                // and "there was nothing cached" is the ordinary case anyway.
            }
        }

        if (_pendingRouteList) {
            _pendingRouteList = false;
            try {
                (_client as RouteClient).listRoutes(method(:onRoutes));
            } catch (e) {
                // Never let a route problem take the ride down: the rest of the
                // app is useful without one.
                (_view as RideView).setStatus("ROUTE LIST FAILED");
            }
        }

        var info = Activity.getActivityInfo();
        var speed = null;

        // Timed because KEV-67 left the structural cost of the nearest-segment
        // scan open, and a real route at 1 Hz is the only place it shows.
        var t0 = System.getTimer();
        if (_rider != null) {
            var at = _rider.step();
            _state.updateFrom(at[0], at[1], _rider.speed());
            speed = _rider.speed();
        } else {
            _state.update(info);
            if (info != null && (info has :currentSpeed)) { speed = info.currentSpeed; }
        }
        var coreMs = System.getTimer() - t0;

        if (_recorder != null) { _recorder.onTick(speed); }
        if (_alerts != null) { _alerts.update(_state, info); }

        // Only sample while a ride is actually open.
        //
        // The field test crashed here: save closed the session, this tick ran a
        // second later, and setData on a field belonging to the closed session
        // threw Invalid Value. RideLog.detach() now clears the fields when the
        // ride ends, and this is the second line of defence -- the write is not
        // attempted at all unless there is a session to write to.
        //
        // Belt and braces on purpose, because the try/catch inside RideLog is
        // not the safety net it looks like: "Invalid Value" is an Error, not an
        // Exception, and a bare catch does not see it. The only reliable guard
        // is not making the call.
        if (_log != null && _recorder != null && (_recorder as RideRecorder).hasRide()) {
            var log = _log as RideLog;
            log.record(_state, info, coreMs,
                       (_view == null) ? null : (_view as RideView).hrZone(info));
            if (_alerts != null) { log.alerts((_alerts as Alerts).lastEvents()); }
        }
    }

    //! Route list came back from the proxy.
    public function onRoutes(routes as Array or Null, error as String or Null) as Void {
        if (_view == null) { return; }
        if (error != null || routes == null) {
            (_view as RideView).setStatus(((error == null) ? "no routes" : error).toUpper());
            return;
        }
        if ((routes as Array).size() == 0) {
            (_view as RideView).setStatus("NO ROUTES");
            return;
        }
        // Hold the list; do NOT show it. The list arriving is not something the
        // rider did -- it lands a second or two after launch, over BLE, at a
        // moment nothing predicts. Pushing a menu on top of the ride screen
        // then puts it under a thumb already reaching for START, and a press
        // meant for the ride lands on a menu row instead.
        //
        // Riding with no route is a normal ride. The ride screen is home in
        // every case, and loading a route is a menu action.
        _routes = routes as Array;
        // Do not overwrite the cached-route pill with ROUTES READY. A rider
        // riding yesterday's cached line needs to keep seeing that it is
        // cached; that the list has also arrived is the less useful fact, and
        // "Load route" is in the menu either way.
        var cached = (_loader != null) && (_loader as RouteLoader).isCached();
        (_view as RideView).setStatus(cached ? "CACHED ROUTE" : "ROUTES READY");
    }

    public function hasRoutes() as Boolean {
        return _routes != null;
    }

    //! Open the picker, because the rider asked for it. This is the only path
    //! that shows it, and it stays available for the whole session rather than
    //! exactly once.
    public function showRoutePicker() as Void {
        if (_routes == null) { return; }
        WatchUi.pushView(RoutePicker.build(_routes as Array),
                         new RoutePickerDelegate(method(:onRoutePicked)),
                         WatchUi.SLIDE_UP);
    }

    public function onRoutePicked(id as Number) as Void {
        if (_client == null || _loader == null) { return; }
        try {
            // A fresh download replaces the cached route on screen and in
            // storage, so the pill stops saying CACHED.
            (_loader as RouteLoader).beginDownload();
            (_client as RouteClient).load(id, _loader as RouteLoader);
        } catch (e) {
            (_view as RideView).setStatus("ROUTE LOAD FAILED");
        }
    }

    //! An empty setting is treated as absent, so a blank field in Connect
    //! Mobile does not silently override a working compiled-in value.
    private function _propStr(key as String, fallback as String) as String {
        var v = Application.Properties.getValue(key);
        if (v instanceof Lang.String && (v as String).length() > 0) { return v as String; }
        return fallback;
    }

    //! Which sub-sport this app run records: road, or gravel.
    //!
    //! The property holds a small app code (0 road, 1 gravel) rather than the
    //! FIT enum, so the settings list stays readable and a number that is
    //! meaningless as a sub-sport can never be handed to createSession().
    //!
    //! The default in `properties.xml` is the whole fix on a sideloaded build:
    //! settings do not reliably reach Garmin Connect Mobile there, so that
    //! default is, in practice, the compiled-in value. Road is the default
    //! because the mislabelling is asymmetric -- a road ride filed as gravel
    //! loses road segment matching in Strava, while a gravel ride filed as road
    //! keeps it and only loses the category.
    private function _subSport() as Number {
        return (_propNum("sport", 0) == 1)
            ? Activity.SUB_SPORT_GRAVEL_CYCLING
            : Activity.SUB_SPORT_ROAD;
    }

    //! The device's own unit setting can change mid-ride. Nothing is cached
    //! from it beyond Units' own lookup, so the screen just follows.
    public function onSettingsChanged() as Void {
        Units.refresh();
    }

    //! Save any open ride on teardown.
    //!
    //! The back-button guard only covers the one exit the rider drives. This
    //! covers the rest -- a system-initiated exit, a low-battery shutdown --
    //! and it saves unconditionally on purpose: an unwanted FIT is deleted in
    //! Garmin Connect in five seconds, a lost one is gone.
    //!
    //! It cannot cover a hard crash or a battery death, and nothing here can.
    public function onStop(state as Dictionary?) as Void {
        if (_tick != null) { _tick.stop(); }
        if (_recorder != null && (_recorder as RideRecorder).hasRide()) {
            (_recorder as RideRecorder).save();
        }
    }

    private function _propNum(key as String, fallback as Number) as Number {
        var v = Application.Properties.getValue(key);
        return (v instanceof Lang.Number) ? v : fallback;
    }

    private function _prop(key as String, fallback as Boolean) as Boolean {
        var v = Application.Properties.getValue(key);
        return (v instanceof Lang.Boolean) ? v : fallback;
    }
}

//! Ride screen input.
//!
//! The Edge 540 has six inputs and the SDK's own device profile says what each
//! one is for. Matching that is not a nicety: a rider's thumb goes where it has
//! gone on every Edge they have owned, and an app that answers a different
//! button is an app they fight.
//!
//!   bottom-left  lap    KEY_LAP, no behavior mapping   -> add lap
//!   bottom-right start  KEY_START, no behavior mapping -> start/stop
//!   left upper   up     previousPage                   -> unassigned, see KEV-56
//!   left lower   down   nextPage                       -> unassigned, see KEV-56
//!   right upper  enter  onSelect, onMenu on hold       -> start/stop, ride menu
//!   right lower  esc    onBack                         -> guarded exit
//!
//! `lap` and `start` carry no behavior, so they are reachable only through
//! onKey. Everything onKey does not claim must fall through with false, or the
//! matching behavior never runs.
class RideDelegate extends WatchUi.BehaviorDelegate {

    private var _recorder as RideRecorder;

    public function initialize(recorder as RideRecorder) {
        BehaviorDelegate.initialize();
        _recorder = recorder;
    }

    //! The two front buttons, which are the ones a rider actually uses at speed.
    public function onKey(evt as WatchUi.KeyEvent) as Boolean {
        var key = evt.getKey();

        if (key == WatchUi.KEY_START) {
            _toggle();
            return true;
        }
        if (key == WatchUi.KEY_LAP) {
            _recorder.addLap();
            WatchUi.requestUpdate();
            return true;
        }
        return false;
    }

    //! The right-edge button. Kept as a second way to start and stop because it
    //! costs nothing, but START under the thumb is the one that matters.
    public function onSelect() as Boolean {
        _toggle();
        return true;
    }

    public function onMenu() as Boolean {
        WatchUi.pushView(RideMenu.build(RideMenu.routesReady(), _recorder),
                         new RideMenuDelegate(_recorder), WatchUi.SLIDE_UP);
        return true;
    }

    //! Back exits a device app, and exiting with a session open is how you lose
    //! a ride: nothing saves it on the way out.
    //!
    //! So back is only an exit when there is nothing to lose. With a ride open
    //! it offers to save first, and the offer defaults to no -- the rider who
    //! genuinely wants to throw a ride away can say so through the menu, where
    //! discard already lives behind its own confirmation.
    public function onBack() as Boolean {
        if (!_recorder.hasRide()) {
            return false;   // nothing open: let the system exit as usual
        }
        WatchUi.pushView(
            new WatchUi.Confirmation("Save ride and exit?"),
            new ExitDelegate(_recorder),
            WatchUi.SLIDE_IMMEDIATE
        );
        return true;
    }

    private function _toggle() as Void {
        _recorder.toggle();
        WatchUi.requestUpdate();
    }
}

//! Defaults to NO, like discard. A rider stabbing at buttons in the rain should
//! not end their ride by accident, even into a saved file.
class ExitDelegate extends WatchUi.ConfirmationDelegate {

    private var _recorder as RideRecorder;

    public function initialize(recorder as RideRecorder) {
        ConfirmationDelegate.initialize();
        _recorder = recorder;
    }

    public function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            _recorder.save();
            System.exit();
        }
        return true;
    }
}
