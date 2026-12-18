import Toybox.Activity;
import Toybox.Lang;
import Toybox.System;

//! Everything the app decides once a second.
//!
//! Split out of `RideApp.onTick` so it can be driven by a test. The
//! reason is not tidiness: on 2026-08-24 a single deleted line here -- the only
//! call to `RouteLoader.applyPending()` -- meant every route download ended at
//! BUILDING ROUTE and stayed there, and the field test could not load a route
//! at all. **203 tests passed the whole time**, because nothing could reach
//! this method. The save crash fired from here too.
//!
//! `RideApp` keeps what only the SDK can own -- the timer, `Activity.Info`, the
//! view -- and is now short enough that a missing line shows in a diff. This
//! class holds the decisions, and holds no SDK objects it did not receive.
//!
//! The same move `Core.RideState.updateFrom` and `Alerts.updateFrom` already
//! make, one layer out: a populated `Activity.Info` cannot be built in a test,
//! so it arrives as an argument and null is a legitimate value.
class RideTick {

    //! What this tick did, as a bitmask.
    //!
    //! Modelled on `Alerts.lastEvents()`: a test asserts on what happened
    //! rather than on the absence of an exception. "Nothing threw" would have
    //! passed happily through the bug that cost the field test.
    enum Action {
        DID_NOTHING     = 0,
        BUILT_ROUTE     = 1,
        POLLED_CACHE    = 2,
        LISTED_ROUTES   = 4,
        UPDATED_CORE    = 8,
        DROVE_RECORDER  = 16,
        UPDATED_ALERTS  = 32,
        SAMPLED_LOG     = 64,
        FED_RADAR       = 128
    }

    private var _state as Core.RideState;
    private var _recorder as RideRecorder or Null;
    private var _alerts as Alerts or Null;
    private var _log as RideLog or Null;
    private var _loader as RouteLoader or Null;
    private var _view as RideView or Null;
    private var _rider as DemoRide.Rider or Null;
    private var _radarWalk as DemoRide.RadarWalk or Null;
    private var _client as RouteClient or Null;
    private var _onRoutes as Method or Null;

    private var _wantCachedRoute as Boolean = false;
    private var _wantRouteList as Boolean = false;
    private var _actions as Number = DID_NOTHING;
    private var _coreMs as Number = 0;

    //! Options: :state (required), :recorder, :alerts, :log, :loader, :view,
    //! :rider, :radarWalk, :client, :onRoutes.
    //!
    //! Everything but the state is optional so a test can drive one decision at
    //! a time without standing up the whole app.
    public function initialize(options as Dictionary) {
        _state = options[:state] as Core.RideState;
        if (options.hasKey(:recorder))  { _recorder = options[:recorder] as RideRecorder; }
        if (options.hasKey(:alerts))    { _alerts = options[:alerts] as Alerts; }
        if (options.hasKey(:log))       { _log = options[:log] as RideLog; }
        if (options.hasKey(:loader))    { _loader = options[:loader] as RouteLoader; }
        if (options.hasKey(:view))      { _view = options[:view] as RideView; }
        if (options.hasKey(:rider))     { _rider = options[:rider] as DemoRide.Rider; }
        if (options.hasKey(:radarWalk)) { _radarWalk = options[:radarWalk] as DemoRide.RadarWalk; }
        if (options.hasKey(:client))    { _client = options[:client] as RouteClient; }
        if (options.hasKey(:onRoutes))  { _onRoutes = options[:onRoutes] as Method; }
    }

    //! The demo rider, which is created after this object because it depends on
    //! whether a proxy turned out to be configured. Not in the constructor for
    //! that reason alone.
    public function setRider(rider as DemoRide.Rider or Null) as Void { _rider = rider; }

    //! Bitmask of what the most recent tick did.
    public function lastActions() as Number { return _actions; }

    //! How long the core update took, in ms. Recorded into the FIT as core_ms.
    public function lastCoreMs() as Number { return _coreMs; }

    //! Ask for the cached route to be loaded on the next tick. Deferred rather
    //! than done at startup because decoding a route is heavy and the app has a
    //! screen to draw first.
    public function requestCachedRoute() as Void { _wantCachedRoute = true; }

    //! Ask for the route list on the next tick, for the same reason.
    public function requestRouteList() as Void { _wantRouteList = true; }

    //! One second.
    public function tick(info as Activity.Info or Null) as Void {
        _actions = DID_NOTHING;

        // Apply a downloaded route before anything else, and do nothing else
        // afterwards: the build is the heaviest work the app does, and sharing
        // a tick with it is how the watchdog gets involved.
        if (_loader != null && (_loader as RouteLoader).hasPending()) {
            (_loader as RouteLoader).applyPending();
            _actions |= BUILT_ROUTE;
            // The route just changed underneath every alert. Without this the
            // old route's off-course state would ring as you "return" to a
            // route you were never off.
            if (_alerts != null) {
                (_alerts as Alerts).reset();
            }
            return;
        }

        // The demo's radar reports through the real ingestion path, so the
        // ribbon draws from Core.Radar exactly as it does on a bike.
        if (_radarWalk != null) {
            var raw = (_radarWalk as DemoRide.RadarWalk).step(System.getTimer());
            if (raw != null) {
                _state.ingestRadar(raw as Array<Array>, System.getTimer());
                _actions |= FED_RADAR;
            }
        }

        if (_wantCachedRoute) {
            _wantCachedRoute = false;
            _actions |= POLLED_CACHE;
            if (_client != null && _loader != null) {
                try {
                    (_client as RouteClient).loadFromCache(_loader as RouteLoader);
                } catch (e) {
                    // A cache that will not read must never cost the rider the
                    // ride. Silent on purpose: "there was nothing cached" is
                    // the ordinary case.
                }
            }
        }

        if (_wantRouteList) {
            _wantRouteList = false;
            _actions |= LISTED_ROUTES;
            if (_client != null && _onRoutes != null) {
                try {
                    (_client as RouteClient).listRoutes(_onRoutes as Method);
                } catch (e) {
                    // Never let a route problem take the ride down: the rest of
                    // the app is useful without one.
                    if (_view != null) { (_view as RideView).setStatus("ROUTE LIST FAILED", RideView.STATUS_FAILURE); }
                }
            }
        }

        var speed = null;

        // Timed because the earlier scan-cadence work left the structural cost of the nearest-segment
        // scan open, and a real route at 1 Hz is the only place it shows.
        var t0 = System.getTimer();
        if (_rider != null) {
            var at = (_rider as DemoRide.Rider).step();
            _state.updateFrom(at[0], at[1], (_rider as DemoRide.Rider).speed());
            speed = (_rider as DemoRide.Rider).speed();
        } else {
            _state.update(info);
            if (info != null && (info has :currentSpeed)) { speed = info.currentSpeed; }
        }
        _coreMs = System.getTimer() - t0;
        _actions |= UPDATED_CORE;

        if (_recorder != null) {
            (_recorder as RideRecorder).onTick(speed);
            _actions |= DROVE_RECORDER;
        }
        if (_alerts != null) {
            (_alerts as Alerts).update(_state, info);
            _actions |= UPDATED_ALERTS;
        }

        // Only sample while a ride is actually open.
        //
        // The field test crashed here: save closed the session, this tick ran a
        // second later, and setData on a field belonging to the closed session
        // threw Invalid Value. RideLog.detach() clears the fields when a ride
        // ends; this is the second line of defence -- the write is not
        // attempted at all unless there is a session to write to.
        //
        // Belt and braces on purpose, because the try/catch inside RideLog is
        // not the safety net it looks like: "Invalid Value" is an Error, not an
        // Exception, and a bare catch does not see it. The only reliable guard
        // is not making the call.
        if (_log != null && _recorder != null && (_recorder as RideRecorder).hasRide()) {
            var log = _log as RideLog;
            log.record(_state, info, _coreMs,
                       (_view == null) ? null : (_view as RideView).hrZone(info));
            if (_alerts != null) { log.alerts((_alerts as Alerts).lastEvents()); }
            _actions |= SAMPLED_LOG;
        }
    }
}
