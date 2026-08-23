import Toybox.Lang;
import Toybox.WatchUi;

//! Drives a route download and reports it on screen.
//!
//! Separate from RideApp so the download's several async stages do not tangle
//! with the app lifecycle.
class RouteLoader extends RouteListener {

    private var _state as Core.RideState;
    private var _view as RideView;

    public function initialize(state as Core.RideState, view as RideView) {
        RouteListener.initialize();
        _state = state;
        _view = view;
    }

    public function onRouteProgress(chunk as Number, total as Number) as Void {
        _view.setStatus("ROUTE " + (chunk + 1).toString() + "/" + total.toString());
    }

    //! Say a retry is happening, rather than leaving the progress text frozen.
    //!
    //! A rider standing at a trailhead watching "ROUTE 3/7" for four seconds
    //! has no way to tell a slow link from a dead one, and the pill is the only
    //! channel there is -- NO ROUTE PROXY and LOADING ROUTES are still styled
    //! identically (KEV-90), so this has to read as different in *words*, not in
    //! colour. Numbered from 1 to match the progress text beside it.
    public function onRouteRetry(chunk as Number, attempt as Number) as Void {
        if (chunk < 0) {
            _view.setStatus("ROUTE INFO RETRY");
            return;
        }
        _view.setStatus("CHUNK " + (chunk + 1).toString() + " RETRY");
    }

    private var _pending as Array<Numeric> or Null = null;
    private var _pendingCues as Array or Null = null;

    //! Stashed, not applied. Building a route runs Douglas-Peucker plus a
    //! ~4000-sample climb profile, which exceeds the Connect IQ watchdog when
    //! done inside the network callback that delivered the last chunk. Applying
    //! it on the next tick gives that work a callback of its own.
    public function onRouteLoaded(name as String, coords as Array<Numeric>, cues as Array) as Void {
        _pending = coords;
        _pendingCues = cues;
        _view.setStatus("BUILDING ROUTE");
    }

    public function hasPending() as Boolean {
        return _pending != null;
    }

    //! Call from the app tick. Returns true when it did the work.
    public function applyPending() as Boolean {
        if (_pending == null) { return false; }

        var coords = _pending as Array<Numeric>;
        var cues = _pendingCues;
        _pending = null;
        _pendingCues = null;

        // Elevation arrives interleaved with each point, so the climb profile
        // cannot end up off by one against the geometry.
        // The proxy already simplified at 3 m, so decimating again buys nothing
        // and costs watchdog budget we do not have.
        _state.loadRouteWithElevation(coords, { :decimate => false });
        _state.loadCues((cues == null) ? [] : cues as Array);
        _view.setStatus(null);
        return true;
    }

    public function onRouteError(message as String) as Void {
        // Left on screen rather than cleared: a rider who set off believing a
        // route had loaded would find out at the first junction.
        _view.setStatus(message.toUpper());
    }
}
