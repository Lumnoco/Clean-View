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
    private var _ticker as RideTick or Null;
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
            :turn        => _prop("alertTurn", true),
            // The same distance the direction band goes loud at, so the tone
            // and the screen never disagree about when a junction matters.
            :turnLeadAt  => _propNum("bannerLeadAt", 500),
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
            // Gear and heart rate stand-ins live in Core.RideState now
            // (KEV-73), armed by the same demo flag it was constructed with.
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
        _ticker = new RideTick({
            :state     => _state,
            :recorder  => _recorder,
            :alerts    => _alerts,
            :log       => _log,
            :loader    => _loader,
            :view      => _view,
            :radarWalk => _radarWalk,
            :client    => _client,
            :onRoutes  => method(:onRoutes)
        });
        if (!_demo) { (_ticker as RideTick).requestCachedRoute(); }

        if ((_client as RouteClient).isConfigured()) {
            // Deferred to the first tick, not started here: a web request from
            // getInitialView runs before the view is on screen and the app is
            // fully started, which takes the app down with a Connect IQ error.
            (_ticker as RideTick).requestRouteList();
            _view.setStatus("LOADING ROUTES", RideView.STATUS_PROGRESS);
        } else if (_demo) {
            // No proxy, but the demo is armed: walk the built-in route so the
            // map and the window paging can be exercised without riding.
            _state.loadRoute(DemoRide.coords(), null);
            _rider = new DemoRide.Rider(7.5);
            _view.setFakeSpeed(_rider.speed());
            (_ticker as RideTick).setRider(_rider as DemoRide.Rider);
        } else {
            // No proxy and no demo. Say so plainly: the app is still useful as
            // a recorder, and inventing a route to look busy would be worse.
            _view.setStatus("NO ROUTE PROXY", RideView.STATUS_FAILURE);
        }
        _view.setClimbWarnAt(climbWarnAt);
        _view.setBannerLeadAt(_propNum("bannerLeadAt", 500));

        _tick = new Timer.Timer();
        _tick.start(method(:onTick), 1000, true);

        return [_view, new RideDelegate(_recorder)];
    }

    //! One hertz.
    //!
    //! Deliberately does NOT call requestUpdate(). The SDK already drives
    //! onUpdate() at 1Hz for map views, and forcing a second repaint on top of
    //! that exhausts the tile pipeline -- the map renders for a few seconds and
    //! then paints its empty state over everything.
    //!
    //! The decisions live in RideTick, where a test can reach them. This method
    //! is the shell: the timer and Activity.Info are the two things only the
    //! SDK can provide, and everything else was moved out after a deleted line
    //! here cost the field test its route (KEV-103, KEV-104). Keep it this
    //! short, so the next missing line is obvious in a diff.
    public function onTick() as Void {
        if (_ticker == null) { return; }
        (_ticker as RideTick).tick(Activity.getActivityInfo());
    }

    //! Route list came back from the proxy.
    public function onRoutes(routes as Array or Null, error as String or Null) as Void {
        if (_view == null) { return; }
        if (error != null || routes == null) {
            (_view as RideView).setStatus(((error == null) ? "no routes" : error).toUpper(), RideView.STATUS_FAILURE);
            return;
        }
        if ((routes as Array).size() == 0) {
            (_view as RideView).setStatus("NO ROUTES", RideView.STATUS_FAILURE);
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
        (_view as RideView).setStatus(cached ? "CACHED ROUTE" : "ROUTES READY", RideView.STATUS_READY);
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
            // What the row the rider just tapped claimed the route was, so the
            // load can log it beside the two totals it computes (KEV-106).
            var listed = _listedDistance(id);
            if (listed != null) {
                (_loader as RouteLoader).noteListedTotal(listed as Float);
            }
            (_client as RouteClient).load(id, _loader as RouteLoader);
        } catch (e) {
            (_view as RideView).setStatus("ROUTE LOAD FAILED", RideView.STATUS_FAILURE);
        }
    }

    //! RideWithGPS's own distance for `id`, as the route list reported it, or
    //! null when the list has no usable number for it.
    private function _listedDistance(id as Number) as Float or Null {
        if (_routes == null) { return null; }
        var routes = _routes as Array;
        for (var i = 0; i < routes.size(); i += 1) {
            var r = routes[i];
            if (!(r instanceof Lang.Dictionary)) { continue; }
            if (r["id"] != id) { continue; }
            var d = r["distance"];
            if (d instanceof Lang.Number || d instanceof Lang.Float) {
                return (d as Numeric).toFloat();
            }
            return null;
        }
        return null;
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
