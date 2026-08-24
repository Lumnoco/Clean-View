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

        //! Metres per degree at `_refLat`, computed once at load.
        //!
        //! The nearest-segment scan used to call `geoSegmentProjection` and
        //! `geoDistance` per segment, and each of those recomputes
        //! metres-per-degree-of-longitude -- a `Math.cos`. Two cosines and a
        //! square root, times ~1135 segments, times once a second for as long
        //! as a rider is off course. Measured at 67 ms per call, which is a
        //! fifteenth of the tick spent on arithmetic that never changes.
        private var _mLat as Double = 0.0d;
        private var _mLon as Double = 0.0d;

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

        //! Geometry alone cannot resolve an out-and-back. Its start and finish
        //! vertices are metres apart, so on a first fix a few metres of GPS
        //! noise decides whether you match segment 0 or segment n-2 -- and
        //! matching the finish reports the route as already complete, at the
        //! start line, with no turns left. Two constraints sit on top of the
        //! nearest-point search to stop that.

        //! On a first fix there is no prior index to reason from, so among
        //! distinct local minima within this band of the best match, prefer the
        //! earliest. A route starts at its start. Metres.
        private var _firstFixBandM as Float = 15.0;

        //! A full rescan may not move progress along the route further than
        //! this in one update, unless the new match is dramatically closer. At
        //! 1 Hz this is far more than any rider covers; what it rejects is the
        //! opposing leg of an out-and-back, which sits twice the distance to
        //! the turnaround away. Holding the old index and reporting a large
        //! off-course distance is far more useful than being 0 m off the wrong
        //! leg. Metres.
        private var _maxJumpM as Float = 250.0;

        //! How often the full scan is allowed to run while the rider is beyond
        //! `_rescanThreshold` (KEV-67).
        //!
        //! The threshold alone made the fallback fire *every tick* for as long
        //! as the excursion lasted: the local result is beyond it, so the whole
        //! route is scanned, and the whole-route result is beyond it too, so
        //! nothing is cached and the next tick starts over. But the rider has
        //! moved a few metres since the last tick and the previous match is
        //! almost certainly still the right one. Rescanning to rediscover it is
        //! the waste.
        //!
        //! So the rescan triggers on the local match getting *materially worse*
        //! than the best it has been since the last full scan, with a periodic
        //! scan as the safety net for the case that worsening cannot see: a
        //! rider who has quietly ended up nearer a different part of the route.

        //! Rescan when the local match is this many times worse than its best
        //! since the last full scan.
        private var _rescanWorseFactor as Float = 1.5;

        //! ...and rescan unconditionally after this many off-course updates,
        //! which at 1 Hz is ten seconds.
        private var _rescanPeriod as Number = 10;

        //! Best local distance seen since the last full scan; null while the
        //! rider is within `_rescanThreshold`, so the first tick of an
        //! excursion always gets a full scan.
        private var _rescanRefDist as Float or Null = null;
        private var _sinceRescan as Number = 0;
        private var _fullScans as Number = 0;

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
                if (options.hasKey(:firstFixBandM)) {
                    _firstFixBandM = (options[:firstFixBandM] as Numeric).toFloat();
                }
                if (options.hasKey(:maxJumpM)) {
                    _maxJumpM = (options[:maxJumpM] as Numeric).toFloat();
                }
                if (options.hasKey(:rescanWorseFactor)) {
                    _rescanWorseFactor =
                        (options[:rescanWorseFactor] as Numeric).toFloat();
                }
                if (options.hasKey(:rescanPeriod)) {
                    _rescanPeriod = (options[:rescanPeriod] as Numeric).toNumber();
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
            _mLat = geoMetresPerDegLat();
            _mLon = geoMetresPerDegLon(_refLat);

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
            _rescanRefDist = null;
            _sinceRescan = 0;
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
        //!
        //! **No downloaded route reaches the Douglas-Peucker branch** (KEV-75).
        //! `RouteLoader.applyPending` passes `:decimate => false`, because the
        //! proxy has already simplified at 3 m -- and simplifying twice costs
        //! watchdog budget to lose fidelity that was already paid for. On device
        //! this ran 5270 ms once and caused a crash that looked like it came
        //! from the climb profile, which is why the production path avoids it.
        //!
        //! It is kept, not deleted, for two reasons. The demo still exercises
        //! it: `DemoRide.coords()` loads with no options, so `_decimate`
        //! defaults true and the branch runs on every demo start. And it is the
        //! fallback if the proxy ever serves raw points -- a route that arrives
        //! unsimplified would otherwise blow the point budget with no recourse.
        //!
        //! The memory backstop below it is *not* dead: it runs whichever branch
        //! is taken, and it is the thing that actually protects the device.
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

            // The local result, kept so a rejected rescan has somewhere to fall
            // back to. It is the current position projected near the previous
            // match, so restoring it reports a real distance, not a stale one.
            var haveLocal = false;
            var lIdx = -1;
            var lT = 0.0d;
            var lDist = null as Float or Null;
            var lLat = 0.0d;
            var lLon = 0.0d;

            if (_nearIdx >= 0) {
                var from = _nearIdx - _searchBack;
                var to = _nearIdx + _searchAhead;
                if (from < 0) { from = 0; }
                if (to > n - 2) { to = n - 2; }
                found = scanSegments(latP, lonP, from, to);
                if (found) {
                    haveLocal = true;
                    lIdx = _nearIdx;
                    lT = _nearT;
                    lDist = _nearDist;
                    lLat = _nearLat;
                    lLon = _nearLon;
                    if (_nearDist != null && (_nearDist as Float) > _rescanThreshold) {
                        // Beyond the threshold the local search *might* have
                        // lost the route -- but it usually has not, so only
                        // fall back when the match has actually deteriorated
                        // or the safety net is due.
                        found = !needsRescan(_nearDist as Float);
                    } else {
                        // Within the threshold the local search is trusted,
                        // and the next excursion starts with a full scan.
                        _rescanRefDist = null;
                        _sinceRescan = 0;
                    }
                }
            }

            if (!found && scanSegments(latP, lonP, 0, n - 2)) {
                if (haveLocal) {
                    if (!acceptRescan(lIdx, lT, lDist)) {
                        _nearIdx = lIdx;
                        _nearT = lT;
                        _nearDist = lDist;
                        _nearLat = lLat;
                        _nearLon = lLon;
                    }
                } else {
                    // No prior index: nothing constrains the match but geometry.
                    preferEarliestTiedMinimum(latP, lonP, 0, n - 2);
                }
                _fullScans += 1;
                _sinceRescan = 0;
                _rescanRefDist = _nearDist;
            }

            _hasFix = true;
            maybeRepage(_nearIdx);
        }

        //! Break a first-fix tie toward the start of the route.
        //!
        //! Only genuine *local* minima of the distance-to-route function count.
        //! A plain "earliest within a band" rule would also grab the segment a
        //! few before the true match whenever the rider is simply off to one
        //! side of a straight, since those distances differ by very little --
        //! and that is not an ambiguity, it is one minimum approached
        //! gradually. Two legs of an out-and-back give two distinct minima,
        //! which is the case worth resolving, and it resolves toward the start.
        private function preferEarliestTiedMinimum(
            latP as Double, lonP as Double, from as Number, to as Number
        ) as Void {
            if (_firstFixBandM <= 0.0 || _nearDist == null || _nearIdx <= from) {
                return;
            }
            var limit = (_nearDist as Float) + _firstFixBandM;
            var last = _nearIdx;
            var dPrev = null as Float or Null;
            var dCur = segmentDistance(latP, lonP, from);

            for (var i = from; i < last && i < to; i++) {
                var dNext = segmentDistance(latP, lonP, i + 1);
                var falling = (dPrev == null) || (dCur <= (dPrev as Float));
                if (falling && dCur <= dNext && dCur <= limit) {
                    adoptSegment(latP, lonP, i);
                    return;
                }
                dPrev = dCur;
                dCur = dNext;
            }
        }

        //! Distance from the rider to segment `i`, without disturbing the match.
        private function segmentDistance(
            latP as Double, lonP as Double, i as Number
        ) as Float {
            var t = geoSegmentProjection(
                latP, lonP, _lat[i], _lon[i], _lat[i + 1], _lon[i + 1], _refLat
            );
            var cLat = _lat[i] + (_lat[i + 1] - _lat[i]) * t;
            var cLon = _lon[i] + (_lon[i + 1] - _lon[i]) * t;
            return geoDistance(latP, lonP, cLat, cLon);
        }

        private function adoptSegment(
            latP as Double, lonP as Double, i as Number
        ) as Void {
            var t = geoSegmentProjection(
                latP, lonP, _lat[i], _lon[i], _lat[i + 1], _lon[i + 1], _refLat
            );
            _nearIdx = i;
            _nearT = t;
            _nearLat = _lat[i] + (_lat[i + 1] - _lat[i]) * t;
            _nearLon = _lon[i] + (_lon[i + 1] - _lon[i]) * t;
            _nearDist = geoDistance(latP, lonP, _nearLat, _nearLon);
        }

        //! Is the whole route worth scanning again this update? (KEV-67)
        //!
        //! Called only when the local match is beyond `_rescanThreshold`, and
        //! it counts the ticks spent there, so it must be called exactly once
        //! per off-course update.
        private function needsRescan(dist as Float) as Boolean {
            var ref = _rescanRefDist;
            if (ref == null) {
                // First tick beyond the threshold: nothing to compare against.
                return true;
            }

            _sinceRescan += 1;
            if (_sinceRescan >= _rescanPeriod) { return true; }

            // Materially worse than the best this match has managed since the
            // last full scan: it may genuinely have lost the route.
            if (dist >= (ref as Float) * _rescanWorseFactor) { return true; }

            // Better than it has been: that is the figure a later worsening
            // has to be measured against.
            if (dist < (ref as Float)) { _rescanRefDist = dist; }
            return false;
        }

        //! How many whole-route scans `locate()` has run. Exists so a test can
        //! assert on the *cadence* of the fallback rather than on its timing,
        //! which is what KEV-67 is actually about.
        public function fullScanCount() as Number {
            return _fullScans;
        }

        //! Should the full-rescan result that currently sits in the near-fields
        //! replace the local one it was run instead of?
        //!
        //! Only if it does not teleport the rider along the route. The one case
        //! this exists for is the opposing leg of an out-and-back, which is
        //! geometrically nearer than the leg you are on for a stretch either
        //! side of the turnaround -- and, once matched, stays matched, because
        //! the local search then tracks it happily.
        private function acceptRescan(
            prevIdx as Number, prevT as Double, prevDist as Float or Null
        ) as Boolean {
            if (prevDist == null || prevIdx < 0) { return true; }

            // Dramatically closer is a genuine relocation, not a mismatch.
            if (_nearDist != null && (_nearDist as Float) * 10.0 < (prevDist as Float)) {
                return true;
            }

            var before = travelledAt(prevIdx, prevT);
            var after = travelledAt(_nearIdx, _nearT);
            if (before == null || after == null) { return true; }

            var jump = (after as Float) - (before as Float);
            if (jump < 0.0) { jump = -jump; }
            return jump <= _maxJumpM;
        }

        //! Scan segments [from, to] inclusive of segment starts, recording the
        //! best match. Returns false if the range was empty.
        //!
        //! Works entirely in the flat projected plane using the factors cached
        //! at load, and compares **squared** distances: the argmin is the same
        //! and it saves a square root per segment on top of the two cosines.
        //! Only the winner is turned back into metres.
        //!
        //! Consecutive segments share a vertex, so B is carried into the next
        //! iteration as A rather than being projected twice.
        //!
        //! One consequence worth naming: the search now measures in the route's
        //! own frame (`_refLat`) while `_nearDist` is still computed by
        //! `geoDistance`, which uses the rider/point midpoint latitude. Over a
        //! ride that is a difference of a few parts per million -- far below
        //! the 15 m tie band and the 150 m rescan threshold -- and reporting is
        //! left on the original path so the distance a rider sees is unchanged.
        private function scanSegments(
            latP as Double, lonP as Double, from as Number, to as Number
        ) as Boolean {
            if (to < from) { return false; }

            var px = lonP * _mLon;
            var py = latP * _mLat;

            var bestD2 = null;
            var bestI = -1;
            var bestT = 0.0d;

            var ax = _lon[from] * _mLon;
            var ay = _lat[from] * _mLat;

            for (var i = from; i <= to; i++) {
                var bx = _lon[i + 1] * _mLon;
                var by = _lat[i + 1] * _mLat;

                var vx = bx - ax;
                var vy = by - ay;
                var len2 = vx * vx + vy * vy;

                var t = 0.0d;
                if (len2 > 0.0) {
                    t = ((px - ax) * vx + (py - ay) * vy) / len2;
                    if (t < 0.0) { t = 0.0d; }
                    if (t > 1.0) { t = 1.0d; }
                }

                var dx = px - (ax + vx * t);
                var dy = py - (ay + vy * t);
                var d2 = dx * dx + dy * dy;

                if (bestD2 == null || d2 < (bestD2 as Double)) {
                    bestD2 = d2;
                    bestI = i;
                    bestT = t;
                }

                ax = bx;
                ay = by;
            }

            if (bestI < 0) { return false; }

            _nearIdx = bestI;
            _nearT = bestT;
            _nearLat = _lat[bestI] + (_lat[bestI + 1] - _lat[bestI]) * bestT;
            _nearLon = _lon[bestI] + (_lon[bestI + 1] - _lon[bestI]) * bestT;
            _nearDist = geoDistance(latP, lonP, _nearLat, _nearLon);
            return true;
        }

        public function hasFix() as Boolean {
            return _hasFix;
        }

        //! Forget where the rider was.
        //!
        //! `_hasFix` was previously only cleared by `reset()`, so a lost fix
        //! left `distanceTravelled()` returning the last projection forever.
        //! Distance remaining correctly went null and the off-course pill
        //! correctly disappeared, but anything reading travelled distance --
        //! the cue sheet, and therefore the turn banner -- kept being handed a
        //! stale value and had no way to tell.
        public function clearFix() as Void {
            _hasFix = false;
        }

        //! Metres from the rider to the nearest point on the route.
        //! Guarded on the fix, as its siblings are.
        //!
        //! Without it this hands back the last match's distance after
        //! clearFix(), which is a claim about where the rider is relative to
        //! the route made from a position we no longer have. Today RideState
        //! nulls its own copy on the same branch, so nothing observes the
        //! stale value -- this was a bug waiting for a second caller.
        public function distanceToRoute() as Float or Null {
            if (!_hasFix) { return null; }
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
            if (!_hasFix) { return null; }
            return travelledAt(_nearIdx, _nearT);
        }

        //! Progress along the route for an arbitrary segment index and fraction,
        //! independent of the current match. Used to compare a candidate match
        //! against the one it would replace.
        private function travelledAt(idx as Number, t as Double) as Float or Null {
            if (idx < 0 || _cum.size() == 0) { return null; }
            var travelled = _cum[idx];
            if (idx + 1 < _cum.size()) {
                travelled += (_cum[idx + 1] - _cum[idx]) * t;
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
