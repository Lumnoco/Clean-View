import Toybox.Activity;
import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class RideApp extends Application.AppBase {

    private var _state as Core.RideState or Null;
    private var _recorder as RideRecorder or Null;
    private var _alerts as Alerts or Null;
    private var _view as RideView or Null;
    private var _tick as Timer.Timer or Null;
    private var _rider as DemoRide.Rider or Null;
    private var _client as RouteClient or Null;
    private var _loader as RouteLoader or Null;
    private var _pendingRouteList as Boolean = false;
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
        _recorder = new RideRecorder(_prop("autoPause", true));
        _alerts = new Alerts({
            :gear        => _prop("alertGearLimit", true),
            :radar       => _prop("alertRadarState", true),
            :offCourse   => _prop("alertOffCourse", true),
            :climb       => _prop("alertClimb", true),
            // Deliberately the same distance the climb strip warns at, so the
            // tone and the screen never disagree.
            :climbWarnAt => climbWarnAt
        });
        _view = new RideView(_state, _recorder);
        _view.setDemo(_demo);

        if (_demo) {
            _view.setFakeRadar(Core.THREAT_APPROACHING);
            _view.setFakeGear(5);
            _view.setFakeHeartRate(148);
        }

        // App settings win when present; otherwise fall back to the compiled-in
        // values, since a sideloaded app's settings do not reliably reach
        // Garmin Connect Mobile.
        _client = new RouteClient(_propStr("proxyUrl", Config.PROXY_URL),
                                  _propStr("proxyToken", Config.PROXY_TOKEN));
        _loader = new RouteLoader(_state, _view);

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
        if (_loader != null && (_loader as RouteLoader).hasPending()) {
            (_loader as RouteLoader).applyPending();
            // The route just changed underneath every alert. Without this the
            // old route's off-course state would ring as you "return" to a
            // route you were never off.
            if (_alerts != null) { (_alerts as Alerts).reset(); }
            return;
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

        if (_rider != null) {
            var at = _rider.step();
            _state.updateFrom(at[0], at[1], _rider.speed());
            speed = _rider.speed();
        } else {
            _state.update(info);
            if (info != null && (info has :currentSpeed)) { speed = info.currentSpeed; }
        }

        if (_recorder != null) { _recorder.onTick(speed); }
        if (_alerts != null) { _alerts.update(_state, info); }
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
        (_view as RideView).setStatus(null);
        WatchUi.pushView(RoutePicker.build(routes as Array),
                         new RoutePickerDelegate(method(:onRoutePicked)),
                         WatchUi.SLIDE_UP);
    }

    public function onRoutePicked(id as Number) as Void {
        if (_client == null || _loader == null) { return; }
        try {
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

    //! The device's own unit setting can change mid-ride. Nothing is cached
    //! from it beyond Units' own lookup, so the screen just follows.
    public function onSettingsChanged() as Void {
        Units.refresh();
    }

    public function onStop(state as Dictionary?) as Void {
        if (_tick != null) { _tick.stop(); }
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

class RideDelegate extends WatchUi.BehaviorDelegate {

    private var _recorder as RideRecorder;

    public function initialize(recorder as RideRecorder) {
        BehaviorDelegate.initialize();
        _recorder = recorder;
    }

    //! Start/stop, mirroring the native ride control so muscle memory carries
    //! over. Never saves or discards -- those are menu actions.
    public function onSelect() as Boolean {
        _recorder.toggle();
        WatchUi.requestUpdate();
        return true;
    }

    public function onMenu() as Boolean {
        WatchUi.pushView(RideMenu.build(), new RideMenuDelegate(_recorder), WatchUi.SLIDE_UP);
        return true;
    }
}
