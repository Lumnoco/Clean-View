import Toybox.Lang;
import Toybox.Math;
import Toybox.Position;

module Core {

    //! The loaded route, decimated once at load and exposed to the UI as a
    //! sliding window of points near the rider.
    //!
    //! Why both decimation and windowing:
    //!
    //! - **Decimation** is about memory. The whole app gets 1 MB and a full
    //!   gravel route at GPS density does not fit. Douglas-Peucker removes the
    //!   points that carry no shape, with a tolerance in metres so the error is
    //!   something we can reason about rather than a point budget.
    //! - **Windowing** is about render cost. Only one polyline may be shown, and
    //!   trimming it is the app's job -- there is no SDK cap that will do it for
    //!   us. We hand the UI the stretch either side of the rider and page as the
    //!   ride progresses.
    //!
    //! Coordinates are held as parallel numeric arrays rather than as
    //! `Position.Location` objects. Location objects are comparatively heavy and
    //! we may hold thousands of points; only the window is ever inflated into
    //! Location form, and only when it changes.
    class Route {

        // Decimated route, degrees. Double, not Float -- see the precision note
        // at the top of Geo.mc; 32-bit degrees lose about 0.1 m and distort
        // short segments by nearly a percent.
        private var _lat as Array<Double> = [] as Array<Double>;
        private var _lon as Array<Double> = [] as Array<Double>;

        //! Cumulative distance from the start, metres, one entry per vertex.
        private var _cum as Array<Float> = [] as Array<Float>;

        //! Reference latitude for the flat projection. Fixed at load so that
        //! route geometry and rider position always share one frame.
        private var _refLat as Double = 0.0d;

        //! Elevation profile and its climbs. Always present, empty when the
        //! route carried no elevation, so callers never have to null-check it.
        private var _climbs as ClimbProfile;

        // -- tuning ----------------------------------------------------------

        private var _tolerance as Float = 8.0;    // metres, Douglas-Peucker
        //! When false, points are taken as given. Douglas-Peucker costs real
        //! time on device -- enough to contribute to a watchdog trip on a 100 km
        //! route -- and is pure waste when the source already simplified.
        private var _decimate as Boolean = true;
        private var _maxPoints as Number = 2000;  // hard memory backstop
        private var _windowSize as Number = 160;  // points handed to the UI
        private var _windowMargin as Number = 30; // repage this close to an edge

        //! Fraction of the window kept *behind* the rider. Most of it should be
        //! ahead: that is where you are going.
        private var _windowBehind as Float = 0.25;

        // -- window state ----------------------------------------------------

        private var _winStart as Number = 0;
        private var _winCount as Number = 0;
        private var _winVersion as Number = 0;
        private var _winCache as Array<Position.Location> = [] as Array<Position.Location>;

        // -- rider state (cached, recomputed by locate()) --------------------

        private var _hasFix as Boolean = false;
        private var _nearIdx as Number = -1;      // index of segment start
        private var _nearT as Double = 0.0d;      // fraction along that segment
        private var _nearDist as Float or Null = null;
        private var _nearLat as Double = 0.0d;
        private var _nearLon as Double = 0.0d;

        //! How far either side of the last match we look before giving up and
        //! rescanning the whole route. A rider moves a few segments per second;
        //! this keeps the 1 Hz cost bounded regardless of route length.
        private var _searchBack as Number = 30;
        private var _searchAhead as Number = 90;

        //! Above this, the local search is assumed to have lost the route and a
        //! full scan runs instead. Metres.
        private var _rescanThreshold as Float = 150.0;

        public function initialize(options as Dictionary or Null) {
            _climbs = new ClimbProfile(options);
            if (options != null) {
                if (options.hasKey(:decimate)) {
                    _decimate = options[:decimate] as Boolean;
                }
                if (options.hasKey(:tolerance)) {
                    _tolerance = (options[:tolerance] as Numeric).toFloat();
                }
                if (options.hasKey(:maxPoints)) {
                    _maxPoints = (options[:maxPoints] as Numeric).toNumber();
                }
                if (options.hasKey(:windowSize)) {
                    _windowSize = (options[:windowSize] as Numeric).toNumber();
                }
                if (options.hasKey(:windowMargin)) {
                    _windowMargin = (options[:windowMargin] as Numeric).toNumber();
                }
            }
        }

        // -- loading ---------------------------------------------------------

        //! Load from a flat array of degrees: [lat0, lon0, lat1, lon1, ...].
        //!
        //! Flat rather than nested because it is the cheapest literal to write
        //! in a fixture and the cheapest structure to hold. The RideWithGPS
        //! ingestion path is a separate task; it will land on this same entry
        //! point.
        public function loadFlat(coords as Array<Numeric>) as Void {
            var rawLat = [] as Array<Double>;
            var rawLon = [] as Array<Double>;
            var n = coords.size() / 2;
            for (var i = 0; i < n; i++) {
                rawLat.add((coords[i * 2] as Numeric).toDouble());
                rawLon.add((coords[i * 2 + 1] as Numeric).toDouble());
            }
            loadPoints(rawLat, rawLon);
        }

        //! Load from a flat array of triples: [lat0, lon0, ele0, lat1, ...],
        //! degrees and metres.
        //!
        //! A separate entry point rather than an extra argument to `loadFlat`,
        //! for two reasons: Monkey C has no default arguments, so an optional
        //! parameter would break every existing caller; and interleaving the
        //! altitude with its own point makes it impossible to load a profile
        //! that is silently off by one, which a parallel array does not.
        public function loadFlatWithElevation(coords as Array<Numeric>) as Void {
            var rawLat = [] as Array<Double>;
            var rawLon = [] as Array<Double>;
            var rawEle = [] as Array<Float>;
            var n = coords.size() / 3;
            for (var i = 0; i < n; i++) {
                rawLat.add((coords[i * 3] as Numeric).toDouble());
                rawLon.add((coords[i * 3 + 1] as Numeric).toDouble());
                rawEle.add((coords[i * 3 + 2] as Numeric).toFloat());
            }
            loadPointsWithElevation(rawLat, rawLon, rawEle);
        }

        //! Load from parallel latitude/longitude arrays, without elevation.
        public function loadPoints(rawLat as Array<Double>, rawLon as Array<Double>) as Void {
            loadPointsWithElevation(rawLat, rawLon, null);
        }

        //! Load from parallel arrays, with an optional altitude per point.
        //!
        //! The climb profile is built from the *undecimated* points. It has to
        //! be: Douglas-Peucker judges shape in plan view only, so a hill on a
        //! dead-straight road collapses to two vertices and takes its summit
        //! with it. Climb distances are then rescaled into the decimated route's
        //! distance frame, so that everything the UI sees -- route length,
        //! distance remaining, climb bounds -- is measured on one ruler.
        public function loadPointsWithElevation(
            rawLat as Array<Double>, rawLon as Array<Double>, rawEle as Array<Float> or Null
        ) as Void {
            reset();
            var n = rawLat.size();
            if (n > rawLon.size()) { n = rawLon.size(); }
            if (n == 0) {
                return;
            }

            _refLat = rawLat[0];

            var keep = decimateToBudget(rawLat, rawLon, n);
            _lat = keep[0] as Array<Double>;
            _lon = keep[1] as Array<Double>;

            buildCumulative();
            buildClimbs(rawLat, rawLon, rawEle, n);
            repage(0);
        }

        private function buildClimbs(
            rawLat as Array<Double>, rawLon as Array<Double>,
            rawEle as Array<Float> or Null, n as Number
        ) as Void {
            if (rawEle == null || n < 2 || (rawEle as Array<Float>).size() < n) {
                return;
            }
            var ele = rawEle as Array<Float>;

            var cum = [] as Array<Float>;
            cum.add(0.0);
            var run = 0.0;
            for (var i = 1; i < n; i++) {
                run += geoDistance(rawLat[i - 1], rawLon[i - 1], rawLat[i], rawLon[i]);
                cum.add(run);
            }
            if (run <= 0.0) { return; }

            // Decimation shortens the route very slightly (well under a percent
            // at an 8 m tolerance). Scaling keeps climb distances comparable
            // with distanceRemaining() instead of drifting against it.
            var scale = totalDistance() / run;
            if (scale > 0.0 && scale != 1.0) {
                for (var i = 0; i < n; i++) {
                    cum[i] = (cum[i] * scale).toFloat();
                }
            }

            _climbs.build(cum.slice(0, n), ele.slice(0, n));
        }

        //! Forget the route entirely. Every getter stays safe afterwards.
        public function reset() as Void {
            _lat = [] as Array<Double>;
            _lon = [] as Array<Double>;
            _cum = [] as Array<Float>;
            _winStart = 0;
            _winCount = 0;
            _winCache = [] as Array<Position.Location>;
            _winVersion += 1;
            _hasFix = false;
            _nearIdx = -1;
            _nearT = 0.0d;
            _nearDist = null;
            _climbs.clear();
        }

        //! The route's elevation profile and climbs. Never null; empty when the
        //! route was loaded without elevation.
        public function climbProfile() as ClimbProfile {
            return _climbs;
        }

        public function hasElevation() as Boolean {
            return _climbs.hasElevation();
        }

        //! Douglas-Peucker at the configured tolerance, then, only if the result
        //! still exceeds the point budget, again at a doubled tolerance until it
        //! fits. Memory is a hard constraint; fidelity is a preference.
        private function decimateToBudget(
            rawLat as Array<Double>, rawLon as Array<Double>, n as Number
        ) as Array {
            var tol = _tolerance;
            var lat = rawLat;
            var lon = rawLon;
            if (n < rawLat.size()) {
                lat = rawLat.slice(0, n);
                lon = rawLon.slice(0, n);
            }

            if (!_decimate) {
                // Still honour the memory backstop, by even stride rather than
                // by shape: the caller has told us the shape is already right.
                if (lat.size() > _maxPoints) {
                    var stride = (lat.size() / _maxPoints) + 1;
                    var keptLat = [] as Array<Double>;
                    var keptLon = [] as Array<Double>;
                    for (var i = 0; i < lat.size(); i += stride) {
                        keptLat.add(lat[i]);
                        keptLon.add(lon[i]);
                    }
                    // Never drop the finish: distanceRemaining depends on it.
                    if (keptLat[keptLat.size() - 1] != lat[lat.size() - 1]) {
                        keptLat.add(lat[lat.size() - 1]);
                        keptLon.add(lon[lon.size() - 1]);
                    }
                    return [keptLat, keptLon];
                }
                return [lat, lon];
            }

            var out = douglasPeucker(lat, lon, tol);
            var guard = 0;
            while ((out[0] as Array<Double>).size() > _maxPoints && guard < 16) {
                tol = tol * 2.0;
                if (tol <= 0.0) { tol = 1.0; }
                out = douglasPeucker(lat, lon, tol);
                guard += 1;
            }
            return out;
        }

        //! Iterative Douglas-Peucker. Iterative rather than recursive because a
        //! route with a long straight run recurses deeply, and blowing the stack
        //! mid-ride is not a failure mode worth having.
        private function douglasPeucker(
            lat as Array<Double>, lon as Array<Double>, tol as Float
        ) as Array {
            var n = lat.size();
            if (n <= 2 || tol <= 0.0) {
                return [lat, lon] as Array;
            }

            var keep = new [n] as Array<Boolean>;
            for (var i = 0; i < n; i++) { keep[i] = false; }
            keep[0] = true;
            keep[n - 1] = true;

            // Explicit stack of [first, last] index ranges.
            var stack = [] as Array<Number>;
            stack.add(0);
            stack.add(n - 1);

            while (stack.size() > 0) {
                var last = stack[stack.size() - 1];
                var first = stack[stack.size() - 2];
                stack = stack.slice(0, stack.size() - 2);

                var maxDist = 0.0;
                var maxIdx = -1;
                for (var i = first + 1; i < last; i++) {
                    var d = geoPointToLine(
                        lat[i], lon[i],
                        lat[first], lon[first],
                        lat[last], lon[last],
                        _refLat
                    );
                    if (d > maxDist) {
                        maxDist = d;
                        maxIdx = i;
                    }
                }

                if (maxIdx >= 0 && maxDist > tol) {
                    keep[maxIdx] = true;
                    stack.add(first);
                    stack.add(maxIdx);
                    stack.add(maxIdx);
                    stack.add(last);
                }
            }

            var outLat = [] as Array<Double>;
            var outLon = [] as Array<Double>;
            for (var i = 0; i < n; i++) {
                if (keep[i]) {
                    outLat.add(lat[i]);
                    outLon.add(lon[i]);
                }
            }
            return [outLat, outLon] as Array;
        }

        private function buildCumulative() as Void {
            _cum = [] as Array<Float>;
            var n = _lat.size();
            if (n == 0) { return; }
            _cum.add(0.0);
            var run = 0.0;
            for (var i = 1; i < n; i++) {
                run += geoDistance(_lat[i - 1], _lon[i - 1], _lat[i], _lon[i]);
                _cum.add(run);
            }
        }

        // -- shape -----------------------------------------------------------

        public function isLoaded() as Boolean {
            return _lat.size() > 0;
        }

        public function pointCount() as Number {
            return _lat.size();
        }

        //! Total route length in metres. Zero for an empty or single-point route.
        public function totalDistance() as Float {
            var n = _cum.size();
            return n > 0 ? _cum[n - 1] : 0.0;
        }

        public function latAt(i as Number) as Double {
            return _lat[i];
        }

        public function lonAt(i as Number) as Double {
            return _lon[i];
        }

        // -- rider tracking --------------------------------------------------

        //! Locate the rider against the route. Everything expensive happens
        //! here, once per update; the getters below just read the result.
        public function locate(latP as Double, lonP as Double) as Void {
            var n = _lat.size();
            if (n == 0) {
                _hasFix = false;
                _nearDist = null;
                _nearIdx = -1;
                return;
            }

            if (n == 1) {
                _hasFix = true;
                _nearIdx = 0;
                _nearT = 0.0d;
                _nearLat = _lat[0];
                _nearLon = _lon[0];
                _nearDist = geoDistance(latP, lonP, _lat[0], _lon[0]);
                maybeRepage(0);
                return;
            }

            var found = false;
            if (_nearIdx >= 0) {
                var from = _nearIdx - _searchBack;
                var to = _nearIdx + _searchAhead;
                if (from < 0) { from = 0; }
                if (to > n - 2) { to = n - 2; }
                found = scanSegments(latP, lonP, from, to);
                if (found && _nearDist != null && (_nearDist as Float) > _rescanThreshold) {
                    // Local search lost it -- fall back to the whole route.
                    found = false;
                }
            }
            if (!found) {
                scanSegments(latP, lonP, 0, n - 2);
            }

            _hasFix = true;
            maybeRepage(_nearIdx);
        }

        //! Scan segments [from, to] inclusive of segment starts, recording the
        //! best match. Returns false if the range was empty.
        private function scanSegments(
            latP as Double, lonP as Double, from as Number, to as Number
        ) as Boolean {
            if (to < from) { return false; }

            var bestD = null;
            var bestI = -1;
            var bestT = 0.0d;

            for (var i = from; i <= to; i++) {
                var t = geoSegmentProjection(
                    latP, lonP, _lat[i], _lon[i], _lat[i + 1], _lon[i + 1], _refLat
                );
                var cLat = _lat[i] + (_lat[i + 1] - _lat[i]) * t;
                var cLon = _lon[i] + (_lon[i + 1] - _lon[i]) * t;
                var d = geoDistance(latP, lonP, cLat, cLon);
                if (bestD == null || d < (bestD as Float)) {
                    bestD = d;
                    bestI = i;
                    bestT = t;
                }
            }

            if (bestI < 0) { return false; }

            _nearIdx = bestI;
            _nearT = bestT;
            _nearDist = bestD as Float;
            _nearLat = _lat[bestI] + (_lat[bestI + 1] - _lat[bestI]) * bestT;
            _nearLon = _lon[bestI] + (_lon[bestI + 1] - _lon[bestI]) * bestT;
            return true;
        }

        public function hasFix() as Boolean {
            return _hasFix;
        }

        //! Metres from the rider to the nearest point on the route.
        public function distanceToRoute() as Float or Null {
            return _nearDist;
        }

        //! Compass bearing from the rider back to that nearest point.
        public function bearingToRoute(latP as Double, lonP as Double) as Float or Null {
            if (!_hasFix || _nearIdx < 0) { return null; }
            return geoBearing(latP, lonP, _nearLat, _nearLon);
        }

        //! Metres of route still ahead, measured from the rider's projection
        //! onto the line. Null until we have a fix.
        public function distanceRemaining() as Float or Null {
            var travelled = distanceTravelled();
            if (travelled == null) { return null; }
            var rem = totalDistance() - (travelled as Float);
            return rem > 0.0 ? rem : 0.0;
        }

        //! Metres of route behind the rider, measured from their projection onto
        //! the line. This is progress along the *route*, not odometer distance:
        //! it does not drift with GPS noise and does not move while stopped,
        //! which is what the climb model needs to index the elevation profile.
        public function distanceTravelled() as Float or Null {
            if (!_hasFix || _nearIdx < 0 || _cum.size() == 0) { return null; }
            var travelled = _cum[_nearIdx];
            if (_nearIdx + 1 < _cum.size()) {
                travelled += (_cum[_nearIdx + 1] - _cum[_nearIdx]) * _nearT;
            }
            return travelled.toFloat();
        }

        //! Index of the route vertex at the start of the rider's segment.
        public function nearestIndex() as Number {
            return _nearIdx;
        }

        // -- window ----------------------------------------------------------

        //! Repage only when the rider nears an edge of the current window and
        //! there is actually more route in that direction. Otherwise the version
        //! would churn every second and the UI would rebuild its polyline for
        //! nothing.
        private function maybeRepage(idx as Number) as Void {
            if (_winCount == 0) {
                repage(idx);
                return;
            }
            var winEnd = _winStart + _winCount - 1;
            var needBefore = (idx < _winStart + _windowMargin) && (_winStart > 0);
            var needAfter = (idx > winEnd - _windowMargin) && (winEnd < _lat.size() - 1);
            if (needBefore || needAfter) {
                repage(idx);
            }
        }

        private function repage(idx as Number) as Void {
            var n = _lat.size();
            if (n == 0) {
                _winStart = 0;
                _winCount = 0;
                _winCache = [] as Array<Position.Location>;
                _winVersion += 1;
                return;
            }

            var size = _windowSize;
            if (size > n) { size = n; }

            var behind = (size * _windowBehind).toNumber();
            var start = idx - behind;
            if (start < 0) { start = 0; }
            if (start + size > n) { start = n - size; }

            if (_winCount == size && _winStart == start && _winCache.size() > 0) {
                return; // nothing actually moved
            }

            _winStart = start;
            _winCount = size;

            var locs = [] as Array<Position.Location>;
            for (var i = start; i < start + size; i++) {
                locs.add(new Position.Location({
                    :latitude => _lat[i],
                    :longitude => _lon[i],
                    :format => :degrees
                }));
            }
            _winCache = locs;
            _winVersion += 1;
        }

        public function windowLocations() as Array<Position.Location> {
            return _winCache;
        }

        public function windowVersion() as Number {
            return _winVersion;
        }

        public function windowStart() as Number {
            return _winStart;
        }

        public function windowCount() as Number {
            return _winCount;
        }
    }
}
