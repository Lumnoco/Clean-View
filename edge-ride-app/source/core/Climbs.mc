import Toybox.Lang;
import Toybox.Math;

//! Climb detection over a route's elevation profile (KEV-36).
//!
//! No Graphics, no WatchUi: this is arithmetic over an elevation profile
//! expressed in metres of distance along the route, which is what makes it
//! testable headless.
//!
//! Why the profile is resampled rather than used as recorded:
//!
//! - Route vertices are unevenly spaced -- more so after Douglas-Peucker, which
//!   deletes points on straight ground regardless of what the ground is doing
//!   vertically. Per-vertex gradients would therefore be computed over spans
//!   from a metre to a kilometre, and thresholding those means thresholding
//!   noise.
//! - Barometric and GPS altitude are both noisy at the metre scale. A raw
//!   gradient over a 10 m step swings several percent on flat road.
//!
//! So the profile is resampled onto a fixed distance grid and smoothed with a
//! moving average before anything is thresholded. Everything downstream --
//! segmentation, gradient, remaining ascent -- reads the smoothed grid, so the
//! numbers the UI shows and the numbers the segmentation used agree.
module Core {

    //! One detected climb. Distances are metres along the route, measured in the
    //! same frame as `Route.totalDistance()`, so the UI can place a climb on a
    //! route-progress bar without any arithmetic of its own.
    class Climb {

        public var startDistance as Float = 0.0;
        public var endDistance as Float = 0.0;
        public var startElevation as Float = 0.0;
        public var summitElevation as Float = 0.0;

        //! Sum of the positive gains inside the climb, metres. Not simply
        //! summit minus start: a climb may contain small dips.
        public var ascent as Float = 0.0;

        //! Percent. Average is over the whole climb; max is the steepest single
        //! sample of the smoothed profile.
        public var avgGrade as Float = 0.0;
        public var maxGrade as Float = 0.0;

        //! Gradient profile for rendering, one entry per `sampleStep` metres,
        //! percent. `elevations` holds the matching absolute altitudes and has
        //! one more entry than `grades` -- the fence-post the UI needs to draw a
        //! filled profile.
        public var sampleStep as Float = 0.0;
        public var grades as Array<Float> = [] as Array<Float>;
        public var elevations as Array<Float> = [] as Array<Float>;

        public function length() as Float {
            var l = endDistance - startDistance;
            return l > 0.0 ? l : 0.0;
        }

        //! Where `distance` (metres along the route) falls inside this climb, as
        //! a fraction in [0, 1]. Clamped, so it is safe either side of the climb.
        public function progressAt(distance as Float) as Float {
            var l = length();
            if (l <= 0.0) { return 0.0; }
            var p = (distance - startDistance) / l;
            if (p < 0.0) { p = 0.0; }
            if (p > 1.0) { p = 1.0; }
            return p;
        }
    }

    //! The elevation profile of a route, segmented into climbs, plus the
    //! rider's position within them.
    //!
    //! Built once at route load; `locate()` runs at 1 Hz and caches everything
    //! the getters return.
    class ClimbProfile {

        // -- tuning ----------------------------------------------------------
        //
        // These are the numbers that decide whether rolling terrain becomes one
        // climb, twelve climbs, or none. They are deliberately conservative:
        // a missed 20 m rise costs nothing, a screen that announces a climb
        // every 90 seconds is worse than no climb feature at all.

        //! Resampling interval, metres. Small enough to resolve a short steep
        //! ramp, large enough that altitude noise is already partly averaged.
        private var _step as Float = 25.0;

        //! Half-width of the smoothing window, metres. +/- 50 m at 25 m steps is
        //! a 5-tap average -- enough to kill barometric jitter without flattening
        //! a genuine ramp.
        private var _smoothM as Float = 50.0;

        //! A sample counts as "up" above this gradient. Low, because the real
        //! rejection is done by the ascent and average-gradient tests below;
        //! this only decides where a climb's edges sit.
        private var _minGrade as Float = 1.5;      // percent

        //! Two up-runs separated by less than this much distance, losing less
        //! than this much height, are candidates for merging into one climb.
        private var _maxGapM as Float = 400.0;
        private var _maxGapDropM as Float = 15.0;

        //! A merged span is only accepted if the whole of it still averages this
        //! gradient. This is what stops rolling terrain from merging end to end
        //! into one implausible "climb": the descents drag the average down.
        private var _mergeGrade as Float = 3.0;    // percent

        //! Acceptance thresholds for a finished climb.
        private var _minAscentM as Float = 20.0;
        private var _minLengthM as Float = 500.0;
        private var _minAvgGrade as Float = 3.0;   // percent

        //! Difficulty score: length in metres times average gradient in percent.
        //! This is the same shape of test Garmin's own ClimbPro uses, and it is
        //! the one threshold that earns its keep -- length and gradient alone
        //! both admit things no rider calls a climb. Rolling terrain produces
        //! 400 m rises at 7 % (score 2800, rejected) while a genuine 600 m ramp
        //! at 10 % scores 6000 and is kept.
        private var _minScore as Float = 3500.0;

        //! Backstop on grid size: a 200 km route at 25 m would be 8000 floats.
        //! Above this the step widens instead.
        //!
        //! **The cost of this number is unverified.** The note that stood here
        //! claimed the grid barely registers in build time — "~82 ms at either
        //! 400 or 4000 samples" — and that is why 4000 was kept. It cannot have
        //! been measured: `initialize` did not read `:maxSamples`, so
        //! `perf_climbGridSizeDominates` built the default grid twice and
        //! compared 4000 against itself (KEV-76). The option is parsed now, so
        //! the test finally varies what it names, but nobody has run it since.
        //!
        //! To settle it: `./dev.sh test app`, read the
        //! `perf_climbGridSizeDominates` line, and replace this note with the
        //! two real timings. If they are within noise the old conclusion stands
        //! and 4000 stays for climb resolution. If 4000 costs materially more,
        //! this default is the thing to reconsider — it is currently justified
        //! by a measurement that never happened.
        //!
        //! What *is* measured: the watchdog trip that looked like it came from
        //! here came from Douglas-Peucker upstream, at 5270 ms.
        private var _maxSamples as Number = 4000;

        //! Distance the current gradient is measured over, metres. Roughly 20 m
        //! either side of the rider; shorter than that and the number twitches,
        //! longer and it lags the road.
        private var _gradeSpanM as Float = 20.0;

        // -- profile ---------------------------------------------------------

        //! Smoothed elevation on the fixed grid, metres. Sample `i` sits at
        //! distance `i * _step` along the route.
        private var _ele as Array<Float> = [] as Array<Float>;

        //! Cumulative positive gain up to each grid sample, metres. Monotonic by
        //! construction, which is what makes remaining ascent monotonic too.
        private var _gain as Array<Float> = [] as Array<Float>;

        private var _total as Float = 0.0;

        //! Distance of the last grid sample. Up to one step short of `_total`,
        //! because the grid is a whole number of fixed steps. Queries clamp to
        //! this rather than to the route total: past the last sample there is
        //! nothing to read, and a summit finish must still report as a summit
        //! finish when the rider crosses the line.
        private var _gridEnd as Float = 0.0;

        private var _climbs as Array<Climb> = [] as Array<Climb>;

        // -- live state ------------------------------------------------------

        private var _located as Boolean = false;
        private var _current as Climb or Null = null;
        private var _next as Climb or Null = null;
        private var _grade as Float or Null = null;
        private var _distRemaining as Float or Null = null;
        private var _ascentRemaining as Float or Null = null;
        private var _distToNext as Float or Null = null;
        private var _progress as Float or Null = null;

        public function initialize(options as Dictionary or Null) {
            if (options != null) {
                if (options.hasKey(:step)) {
                    _step = (options[:step] as Numeric).toFloat();
                }
                if (options.hasKey(:smoothM)) {
                    _smoothM = (options[:smoothM] as Numeric).toFloat();
                }
                if (options.hasKey(:minAscentM)) {
                    _minAscentM = (options[:minAscentM] as Numeric).toFloat();
                }
                if (options.hasKey(:minLengthM)) {
                    _minLengthM = (options[:minLengthM] as Numeric).toFloat();
                }
                if (options.hasKey(:minAvgGrade)) {
                    _minAvgGrade = (options[:minAvgGrade] as Numeric).toFloat();
                }
                if (options.hasKey(:maxGapM)) {
                    _maxGapM = (options[:maxGapM] as Numeric).toFloat();
                }
                if (options.hasKey(:minScore)) {
                    _minScore = (options[:minScore] as Numeric).toFloat();
                }
                // Read, not ignored: `perf_climbGridSizeDominates` passes this
                // to compare grid sizes, and while it was unparsed the test
                // silently compared the default with itself (KEV-76).
                if (options.hasKey(:maxSamples)) {
                    _maxSamples = (options[:maxSamples] as Numeric).toNumber();
                }
            }
            if (_step <= 0.0) { _step = 25.0; }
            if (_maxSamples < 2) { _maxSamples = 2; }
        }

        //! Build from an elevation profile: `dist` is cumulative distance along
        //! the route in metres (monotonic, starting at zero) and `ele` the
        //! altitude in metres at each of those distances.
        //!
        //! Anything degenerate -- no points, no length, mismatched arrays --
        //! yields an empty profile rather than an error. A route without
        //! elevation is normal, not exceptional.
        public function build(dist as Array<Float>, ele as Array<Float>) as Void {
            clear();

            var n = dist.size();
            if (ele.size() < n) { n = ele.size(); }
            if (n < 2) { return; }

            var total = dist[n - 1];
            if (total <= 0.0) { return; }
            _total = total;

            // Widen the step rather than blow the memory budget on a long route.
            if (total / _step > _maxSamples) {
                _step = total / _maxSamples;
            }

            var count = (total / _step).toNumber() + 1;
            if (count < 2) { return; }

            _gridEnd = ((count - 1) * _step).toFloat();

            var raw = resample(dist, ele, n, count);
            _ele = smooth(raw);
            buildGain();
            _climbs = segment();
        }

        public function clear() as Void {
            _ele = [] as Array<Float>;
            _gain = [] as Array<Float>;
            _climbs = [] as Array<Climb>;
            _total = 0.0;
            _gridEnd = 0.0;
            resetLive();
        }

        private function resetLive() as Void {
            _located = false;
            _current = null;
            _next = null;
            _grade = null;
            _distRemaining = null;
            _ascentRemaining = null;
            _distToNext = null;
            _progress = null;
        }

        // -- build helpers ---------------------------------------------------

        //! Linear resample of the elevation profile onto the fixed grid. The
        //! source index only ever moves forward, so this is one pass over both
        //! arrays rather than a search per sample.
        private function resample(
            dist as Array<Float>, ele as Array<Float>, n as Number, count as Number
        ) as Array<Float> {
            var out = new [count] as Array<Float>;
            var j = 0;
            for (var i = 0; i < count; i++) {
                var d = i * _step;
                if (d > _total) { d = _total; }
                while (j < n - 2 && dist[j + 1] < d) { j += 1; }

                var d0 = dist[j];
                var d1 = dist[j + 1];
                var span = d1 - d0;
                if (span <= 0.0) {
                    out[i] = ele[j].toFloat();
                } else {
                    var t = (d - d0) / span;
                    if (t < 0.0) { t = 0.0; }
                    if (t > 1.0) { t = 1.0; }
                    out[i] = (ele[j] + (ele[j + 1] - ele[j]) * t).toFloat();
                }
            }
            return out;
        }

        //! Centred moving average, with the window shrinking at the ends rather
        //! than clamping. Clamping would flatten the first and last samples,
        //! which is exactly where a route that starts on a climb needs accuracy.
        private function smooth(raw as Array<Float>) as Array<Float> {
            var count = raw.size();
            var hw = (_smoothM / _step).toNumber();
            if (hw < 1) { hw = 1; }
            if (count <= 2) { return raw; }

            // Prefix sums rather than re-adding the window at every sample.
            // The naive form is O(n x window) and tripped the Connect IQ
            // watchdog ("Code Executed Too Long") on a 102 km route, which
            // resamples to a 4000-point grid. This is O(n) and gives the same
            // answer.
            var prefix = new [count + 1] as Array<Float>;
            prefix[0] = 0.0;
            for (var i = 0; i < count; i++) {
                prefix[i + 1] = prefix[i] + raw[i];
            }

            var out = new [count] as Array<Float>;
            for (var i = 0; i < count; i++) {
                var from = i - hw;
                var to = i + hw;
                if (from < 0) { from = 0; }
                if (to > count - 1) { to = count - 1; }
                out[i] = ((prefix[to + 1] - prefix[from]) / (to - from + 1)).toFloat();
            }
            return out;
        }

        private function buildGain() as Void {
            var count = _ele.size();
            _gain = new [count] as Array<Float>;
            if (count == 0) { return; }
            _gain[0] = 0.0;
            var run = 0.0;
            for (var i = 1; i < count; i++) {
                var d = _ele[i] - _ele[i - 1];
                if (d > 0.0) { run += d; }
                _gain[i] = run.toFloat();
            }
        }

        private function gradeOfCell(i as Number) as Float {
            return ((_ele[i + 1] - _ele[i]) / _step * 100.0).toFloat();
        }

        //! Segment the smoothed profile into climbs.
        //!
        //! Three stages, in order, because each fixes a failure of the one
        //! before: threshold finds candidate up-runs, merging repairs the runs a
        //! false flat split in two, and the acceptance test throws away the
        //! rollers that were never climbs.
        private function segment() as Array<Climb> {
            var cells = _ele.size() - 1;
            var out = [] as Array<Climb>;
            if (cells < 1) { return out; }

            // 1. Up-runs. Each entry is [firstSample, lastSample].
            var starts = [] as Array<Number>;
            var ends = [] as Array<Number>;
            var i = 0;
            while (i < cells) {
                if (gradeOfCell(i) >= _minGrade) {
                    var s = i;
                    while (i < cells && gradeOfCell(i) >= _minGrade) { i += 1; }
                    starts.add(s);
                    ends.add(i);       // sample index one past the last up cell
                } else {
                    i += 1;
                }
            }

            // 2. Merge across short dips and false flats.
            var merged = true;
            while (merged && starts.size() > 1) {
                merged = false;
                var ns = [] as Array<Number>;
                var ne = [] as Array<Number>;
                var k = 0;
                while (k < starts.size()) {
                    var s = starts[k];
                    var e = ends[k];
                    while (k + 1 < starts.size() && canMerge(e, starts[k + 1], s, ends[k + 1])) {
                        e = ends[k + 1];
                        k += 1;
                        merged = true;
                    }
                    ns.add(s);
                    ne.add(e);
                    k += 1;
                }
                starts = ns;
                ends = ne;
            }

            // 3. Accept only what is really a climb.
            for (var c = 0; c < starts.size(); c++) {
                var climb = buildClimb(starts[c], ends[c]);
                if (climb != null) { out.add(climb as Climb); }
            }
            return out;
        }

        //! Whether the gap between two up-runs is short and shallow enough to be
        //! part of one climb, *and* the merged whole still climbs convincingly.
        private function canMerge(
            endA as Number, startB as Number, startA as Number, endB as Number
        ) as Boolean {
            var gapLen = (startB - endA) * _step;
            if (gapLen > _maxGapM) { return false; }

            var drop = _ele[endA] - _ele[startB];
            if (drop > _maxGapDropM) { return false; }

            var span = (endB - startA) * _step;
            if (span <= 0.0) { return false; }
            var grade = (_ele[endB] - _ele[startA]) / span * 100.0;
            return grade >= _mergeGrade;
        }

        //! Turn a sample range into a Climb, or null if it does not qualify.
        private function buildClimb(from as Number, to as Number) as Climb or Null {
            var length = (to - from) * _step;
            if (length < _minLengthM) { return null; }

            var ascent = _gain[to] - _gain[from];
            if (ascent < _minAscentM) { return null; }

            var avg = (_ele[to] - _ele[from]) / length * 100.0;
            if (avg < _minAvgGrade) { return null; }

            if (length * avg < _minScore) { return null; }

            var climb = new Climb();
            climb.startDistance = (from * _step).toFloat();
            climb.endDistance = (to * _step).toFloat();
            climb.startElevation = _ele[from];
            climb.summitElevation = _ele[to];
            climb.ascent = ascent.toFloat();
            climb.avgGrade = avg.toFloat();
            climb.sampleStep = _step;

            var grades = [] as Array<Float>;
            var eles = [] as Array<Float>;
            var maxGrade = 0.0;
            eles.add(_ele[from]);
            for (var i = from; i < to; i++) {
                var g = gradeOfCell(i);
                grades.add(g);
                eles.add(_ele[i + 1]);
                if (g > maxGrade) { maxGrade = g; }
            }
            climb.grades = grades;
            climb.elevations = eles;
            climb.maxGrade = maxGrade.toFloat();
            return climb;
        }

        // -- queries ---------------------------------------------------------

        public function hasElevation() as Boolean {
            return _ele.size() >= 2;
        }

        public function climbs() as Array<Climb> {
            return _climbs;
        }

        public function climbCount() as Number {
            return _climbs.size();
        }

        //! Smoothed altitude at a distance along the route, metres. Null when
        //! there is no elevation profile.
        public function elevationAt(distance as Float) as Float or Null {
            if (!hasElevation()) { return null; }
            var count = _ele.size();
            var x = distance / _step;
            if (x <= 0.0) { return _ele[0]; }
            if (x >= count - 1) { return _ele[count - 1]; }
            var i = x.toNumber();
            var t = x - i;
            return (_ele[i] + (_ele[i + 1] - _ele[i]) * t).toFloat();
        }

        //! Cumulative positive gain up to a distance, metres. Interpolated
        //! linearly, so it is non-decreasing in `distance` -- which is what
        //! makes remaining ascent fall monotonically as the rider climbs.
        private function gainAt(distance as Float) as Float {
            var count = _gain.size();
            if (count == 0) { return 0.0; }
            var x = distance / _step;
            if (x <= 0.0) { return _gain[0]; }
            if (x >= count - 1) { return _gain[count - 1]; }
            var i = x.toNumber();
            var t = x - i;
            return (_gain[i] + (_gain[i + 1] - _gain[i]) * t).toFloat();
        }

        //! Position the rider on the profile. Called once per update; every
        //! getter below just reads what this cached.
        //!
        //! `distance` is metres travelled along the route, or null when there is
        //! no fix -- in which case everything reverts to "not known".
        public function locate(distance as Float or Null) as Void {
            resetLive();
            if (distance == null || !hasElevation()) { return; }

            var d = (distance as Float);
            if (d < 0.0) { d = 0.0; }
            if (d > _gridEnd) { d = _gridEnd; }
            _located = true;

            _grade = gradeAt(d);

            for (var i = 0; i < _climbs.size(); i++) {
                var c = _climbs[i];
                // The summit itself belongs to the climb only when it is the
                // finish line: a summit finish should still read as "climbing"
                // as you cross it, whereas a mid-route summit hands over to the
                // descent the moment you top out.
                var inside = (d >= c.startDistance)
                    && (d < c.endDistance
                        || (d <= c.endDistance && c.endDistance >= _gridEnd - 0.5));
                if (inside) {
                    _current = c;
                } else if (c.startDistance > d && _next == null) {
                    _next = c;
                }
            }

            if (_current != null) {
                var cur = _current as Climb;
                var rem = cur.endDistance - d;
                _distRemaining = rem > 0.0 ? rem : 0.0;
                var asc = gainAt(cur.endDistance) - gainAt(d);
                _ascentRemaining = asc > 0.0 ? asc : 0.0;
                _progress = cur.progressAt(d);
            }
            if (_next != null) {
                var nxt = _next as Climb;
                var toNext = nxt.startDistance - d;
                _distToNext = toNext > 0.0 ? toNext : 0.0;
            }
        }

        //! Gradient at a distance, percent, measured over `_gradeSpanM` centred
        //! on the point. Activity.Info has no gradient field, so this is the only
        //! source; over a shorter span it would be dominated by altitude noise.
        //! The span shrinks at the route ends rather than reading off the end.
        public function gradeAt(distance as Float) as Float or Null {
            if (!hasElevation()) { return null; }
            var half = _gradeSpanM / 2.0;
            var lo = distance - half;
            var hi = distance + half;
            if (lo < 0.0) { lo = 0.0; }
            if (hi > _gridEnd) { hi = _gridEnd; }
            var span = hi - lo;
            if (span <= 0.0) { return 0.0; }
            var eLo = elevationAt(lo);
            var eHi = elevationAt(hi);
            if (eLo == null || eHi == null) { return null; }
            return (((eHi as Float) - (eLo as Float)) / span * 100.0).toFloat();
        }

        public function isLocated() as Boolean {
            return _located;
        }

        public function inClimb() as Boolean {
            return _current != null;
        }

        public function currentClimb() as Climb or Null {
            return _current;
        }

        public function nextClimb() as Climb or Null {
            return _next;
        }

        public function currentGrade() as Float or Null {
            return _grade;
        }

        public function climbDistanceRemaining() as Float or Null {
            return _distRemaining;
        }

        public function climbAscentRemaining() as Float or Null {
            return _ascentRemaining;
        }

        public function distanceToNextClimb() as Float or Null {
            return _distToNext;
        }

        public function climbProgress() as Float or Null {
            return _progress;
        }
    }
}
