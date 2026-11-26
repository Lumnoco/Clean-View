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

    //! True while the route being loaded, or already loaded, came from storage.
    private var _cached as Boolean = false;

    //! The two totals this route was advertised with, for the comparison in
    //! applyPending (KEV-106). Null when unknown: a cached route has no
    //! manifest and no picker row behind it.
    private var _proxyTotal as Float or Null = null;
    private var _listedTotal as Float or Null = null;

    //! A fresh download is starting, so the route is about to stop being a
    //! cached one. Called by whoever drives RouteClient.load; there is no
    //! listener callback for "a download began", and inventing one whose only
    //! job is to clear a flag would be worse than saying it here.
    public function beginDownload() as Void {
        _cached = false;
        _proxyTotal = null;
        _listedTotal = null;
    }

    //! What the route picker said this route was, in metres -- RideWithGPS's
    //! own total for the *original* track, before the proxy simplified it.
    //!
    //! The picker showed 10.6 MI for a route the ride screen then called 10.5
    //! (KEV-106), and there are three totals in play that could explain it:
    //! this one, the proxy's simplified total, and the device's own sum. Two of
    //! them are frames the rider never sees named. Logging all three at load
    //! turns the argument into a number on the next ride.
    public function noteListedTotal(metres as Float) as Void {
        _listedTotal = metres;
    }

    public function onRouteTotal(metres as Float) as Void {
        _proxyTotal = metres;
    }

    //! Whether the route currently on the map came from the cache.
    public function isCached() as Boolean {
        return _cached;
    }

    //! A cached load has begun. Cleared by the next fresh download.
    public function onRouteFromCache(name as String) as Void {
        _cached = true;
        _view.setStatus("CACHED ROUTE", RideView.STATUS_READY);
    }

    public function onRouteProgress(chunk as Number, total as Number) as Void {
        // A cached load is not a download and should not read as one -- the
        // rider is owed the difference, because a cached line may have been
        // edited in RideWithGPS since. Same shape, different word.
        var what = _cached ? "CACHED " : "ROUTE ";
        _view.setStatus(what + (chunk + 1).toString() + "/" + total.toString(), RideView.STATUS_PROGRESS);
    }

    //! Say a retry is happening, rather than leaving the progress text frozen.
    //!
    //! A rider standing at a trailhead watching "ROUTE 3/7" for four seconds
    //! has no way to tell a slow link from a dead one, and the pill is the only
    //! channel there is -- NO ROUTE PROXY and LOADING ROUTES are still styled
    //! identically (KEV-90), so this has to read as different in *words*, not in
    //! colour. Numbered from 1 to match the progress text beside it.
    //! Telemetry, optional. Route events are the ones most worth having a
    //! timeline for: a retry at a trailhead and a slow build on a long route
    //! both look like "it hung" from the saddle.
    private var _log as RideLog or Null = null;

    public function setLog(log as RideLog or Null) as Void { _log = log; }

    public function onRouteRetry(chunk as Number, attempt as Number) as Void {
        if (_log != null) {
            (_log as RideLog).retry("chunk=" + chunk + " attempt=" + attempt);
        }
        if (chunk < 0) {
            _view.setStatus("ROUTE INFO RETRY", RideView.STATUS_PROGRESS);
            return;
        }
        _view.setStatus("CHUNK " + (chunk + 1).toString() + " RETRY", RideView.STATUS_PROGRESS);
    }

    private var _pending as Array<Numeric> or Null = null;
    private var _pendingCues as Array or Null = null;

    //! Stashed, not applied. Building a route runs Douglas-Peucker plus a
    //! ~4000-sample climb profile, which exceeds the Connect IQ watchdog when
    //! done inside the network callback that delivered the last chunk. Applying
    //! it on the next tick gives that work a callback of its own.
    public function onRouteLoaded(name as String, coords as Array<Numeric>, cues as Array) as Void {
        if (_log != null) {
            // Three numbers a point, not two: the wire carries elevation
            // interleaved with each coordinate. Dividing by 2 reported 1702
            // points for a 1135-point route and sent me looking for a
            // truncated cache that did not exist.
            (_log as RideLog).event("route loaded: " + name + " points="
                                    + (coords.size() / 3) + " cues=" + cues.size());
        }
        _pending = coords;
        _pendingCues = cues;
        _view.setStatus("BUILDING ROUTE", RideView.STATUS_PROGRESS);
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
        logTotals();

        // A cached route keeps its pill for the whole ride. The device cannot
        // tell whether the line was edited in RideWithGPS after it was cached,
        // so the honest thing is to keep saying where it came from rather than
        // clear the pill and let it pass for a fresh download.
        _view.setStatus(_cached ? "CACHED ROUTE" : null, RideView.STATUS_READY);
        return true;
    }

    //! The three totals, side by side, once per route (KEV-106).
    //!
    //! `listed` is RideWithGPS's, on the original track, and is what the picker
    //! row shows. `proxy` is the simplified polyline in the proxy's frame,
    //! which is the frame every cue distance was remapped into. `device` is our
    //! own sum over the same simplified points, and is what the ride screen
    //! shows and what progress is measured against.
    //!
    //! listed > proxy is simplification and expected. proxy != device is the
    //! one worth knowing about: it would mean the turn distances and the
    //! rider's progress are being measured with different rulers.
    private function logTotals() as Void {
        if (_log == null) { return; }
        var device = _state.routeTotalDistance();
        (_log as RideLog).event(
            "route totals m: listed=" + _listedTotal
            + " proxy=" + _proxyTotal
            + " device=" + device
        );
    }

    public function onRouteError(message as String) as Void {
        if (_log != null) { (_log as RideLog).event("route error: " + message); }
        // Left on screen rather than cleared: a rider who set off believing a
        // route had loaded would find out at the first junction.
        _view.setStatus(message.toUpper(), RideView.STATUS_FAILURE);
    }
}
