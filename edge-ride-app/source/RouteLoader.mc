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

    public function onRouteLoaded(name as String, coords as Array<Numeric>, cues as Array) as Void {
        // Elevation arrives interleaved with each point, so the climb profile
        // cannot end up off by one against the geometry.
        _state.loadRouteWithElevation(coords, null);
        _state.loadCues(cues);
        _view.setStatus(null);
    }

    public function onRouteError(message as String) as Void {
        // Left on screen rather than cleared: a rider who set off believing a
        // route had loaded would find out at the first junction.
        _view.setStatus(message.toUpper());
    }
}
