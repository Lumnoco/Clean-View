import Toybox.Activity;
import Toybox.Lang;
import Toybox.System;
import Toybox.Position;

//! The single interface between ride logic and the UI.
//!
//! The UI reads this and nothing else; it never computes ride state itself.
//! Core owns everything below the render layer: the route, off-course
//! detection, climbs, arrival estimates and radar. That split is what lets the
//! UI and the core be developed independently.
//!
//! Every getter must be safe to call at any time and return null (or an empty
//! array) when the answer is not yet known. The UI renders "--" for null and
//! must never crash on missing data.
module Core {

    enum TurnType {
        TURN_NONE = 0,
        TURN_LEFT = 1,
        TURN_RIGHT = 2,
        TURN_SLIGHT_LEFT = 3,
        TURN_SLIGHT_RIGHT = 4,
        TURN_SHARP_LEFT = 5,
        TURN_SHARP_RIGHT = 6,
        TURN_STRAIGHT = 7,
        TURN_UTURN = 8,
        TURN_ARRIVE = 9,

        //! A cue exists here, but its manoeuvre did not map to anything we
        //! recognise. Distinct from TURN_NONE, which means no cue is pending
        //! at all, and emphatically distinct from TURN_STRAIGHT -- rendering
        //! an unmapped manoeuvre as "carry on" is a confident instruction to
        //! ride past a junction you were supposed to turn at.
        TURN_UNKNOWN = 10
    }

    enum ThreatLevel {
        THREAT_NONE = 0,
        THREAT_APPROACHING = 1,
        THREAT_FAST = 2
    }

    //! One vehicle behind the rider, from the Varia radar.
    class Threat {
        public var range as Float = 0.0;      // metres behind
        public var speed as Float = 0.0;      // closing speed, m/s
        public var level as Number = THREAT_NONE;
        public var onLeft as Boolean = false;
        public var onRight as Boolean = false;
    }

    //! Implemented by core. See docs/core-api.md for the contract.
    class RideState {

        private var _demo as Boolean = false;

        private var _route as Route;
        private var _offCourse as OffCourse;
        private var _arrival as Arrival;

        // Cached results. Every getter reads these; nothing is computed on the
        // read path, because the UI calls all of them every frame.
        private var _distanceRemaining as Float or Null = null;
        private var _secondsRemaining as Number or Null = null;
        private var _offCourseDistance as Float or Null = null;
        private var _bearingToRoute as Float or Null = null;
        private var _radar as Radar or Null = null;
        private var _cueSheet as CueSheet or Null = null;

        //! True once the rider has been located on the route at least once.
        //! Distinguishes "not started yet" from "lost the fix", which want
        //! opposite answers from distanceRemaining().
        private var _everLocated as Boolean = false;

        // Climb state, all refreshed by update() from the route's profile.
        private var _inClimb as Boolean = false;
        private var _currentGrade as Float or Null = null;
        private var _climbDistanceRemaining as Float or Null = null;
        private var _climbAscentRemaining as Float or Null = null;
        private var _climbProgress as Float or Null = null;
        private var _distanceToNextClimb as Float or Null = null;
        private var _currentClimb as Climb or Null = null;
        private var _nextClimb as Climb or Null = null;

        //! A stand-in climb used only in demo mode, so that a UI built against
        //! the climb profile has something to draw before a route exists.
        private var _demoClimb as Climb or Null = null;

        // Rider sensors, cached from the same Activity.Info as everything else
        // this tick. Before KEV-73 the view and Alerts each unpacked these
        // themselves, so the tone and the number on screen could describe
        // different instants -- and the UI was reading ride data that had not
        // come through this contract, which is the one place the architecture
        // was not true.
        private var _hr as Number or Null = null;
        private var _gearIndex as Number or Null = null;
        private var _gearCount as Number or Null = null;

        public function initialize(demo as Boolean) {
            _demo = demo;
            _route = new Route(null);
            _offCourse = new OffCourse(null);
            _arrival = new Arrival(null);
            _radar = new Radar();
            _cueSheet = new CueSheet();
            if (demo) { _demoClimb = buildDemoClimb(); }
        }

        //! A plausible 1.8 km, 110 m climb at a rising gradient. Demo values are
        //! shaped like real ones on purpose: a flat 6 % bar teaches the UI
        //! nothing about how a real profile looks.
        private function buildDemoClimb() as Climb {
            var c = new Climb();
            c.startDistance = 12000.0;
            c.endDistance = 13800.0;
            c.startElevation = 320.0;
            c.summitElevation = 430.0;
            c.ascent = 110.0;
            c.avgGrade = 6.1;
            c.maxGrade = 9.5;
            c.sampleStep = 100.0;
            var grades = [] as Array<Float>;
            var eles = [] as Array<Float>;
            var e = 320.0;
            eles.add(e.toFloat());
            for (var i = 0; i < 18; i++) {
                var g = 3.0 + i * 0.38;
                grades.add(g.toFloat());
                e += g * 100.0 / 100.0;
                eles.add(e.toFloat());
            }
            c.grades = grades;
            c.elevations = eles;
            return c;
        }

        //! Load a route from a flat degrees array: [lat0, lon0, lat1, lon1, ...].
        //! Options are passed through to Route (:tolerance, :windowSize, ...).
        public function loadRoute(coords as Array<Numeric>, options as Dictionary or Null) as Void {
            _route = new Route(options);
            _route.loadFlat(coords);
            afterLoad();
        }

        //! As `loadRoute`, but from triples: [lat0, lon0, ele0, lat1, ...],
        //! degrees and metres. Elevation is what the climb model is built from;
        //! without it every climb getter answers null or false.
        public function loadRouteWithElevation(
            coords as Array<Numeric>, options as Dictionary or Null
        ) as Void {
            _route = new Route(options);
            _route.loadFlatWithElevation(coords);
            afterLoad();
        }

        private function afterLoad() as Void {
            _offCourse.reset();
            _everLocated = false;
            _distanceRemaining = null;
            _secondsRemaining = null;
            _offCourseDistance = null;
            _bearingToRoute = null;
            clearClimbState();
        }

        private function clearClimbState() as Void {
            _inClimb = false;
            _currentGrade = null;
            _climbDistanceRemaining = null;
            _climbAscentRemaining = null;
            _climbProgress = null;
            _distanceToNextClimb = null;
            _currentClimb = null;
            _nextClimb = null;
        }

        //! Escape hatch for tests and for the future RideWithGPS ingestion path,
        //! which will build a Route directly rather than through a literal.
        public function setRoute(route as Route) as Void {
            _route = route;
            _offCourse.reset();
            _everLocated = false;
            clearClimbState();
        }


        //! Called once per second with fresh activity data. `info` may be null
        //! before the activity exists, so everything below is guarded.
        //!
        //! All the work happens here; the getters just return what this cached.
        public function update(info as Activity.Info or Null) as Void {
            var lat = null;
            var lon = null;
            var speed = null;

            if (info != null) {
                // Optional Info fields must be probed with `has` -- reading an
                // absent one is a hard crash, not a null, and which fields exist
                // varies by device.
                if (info has :currentLocation && info.currentLocation != null) {
                    var deg = (info.currentLocation as Position.Location).toDegrees();
                    if (deg != null && deg.size() >= 2) {
                        // Double, not Float: 32-bit degrees quantise to ~0.1 m.
                        lat = deg[0].toDouble();
                        lon = deg[1].toDouble();
                    }
                }
                if (info has :currentSpeed && info.currentSpeed != null) {
                    speed = (info.currentSpeed as Numeric).toFloat();
                }

                _hr = (info has :currentHeartRate) ? info.currentHeartRate : null;
                _gearIndex = (info has :rearDerailleurIndex) ? info.rearDerailleurIndex : null;
                _gearCount = (info has :rearDerailleurMax) ? info.rearDerailleurMax : null;
            } else {
                _hr = null;
                _gearIndex = null;
                _gearCount = null;
            }

            updateFrom(lat, lon, speed);
        }

        //! The whole of update() below the `Activity.Info` unpacking.
        //!
        //! Split out so tests can drive core with plain numbers: constructing a
        //! populated `Activity.Info` is not something a test can do, and the
        //! unpacking above is exactly the part that has to run on a device.
        public function updateFrom(
            lat as Double or Null, lon as Double or Null, speed as Float or Null
        ) as Void {
            _arrival.update(speed);

            if (_route.isLoaded() && lat != null && lon != null) {
                _route.locate(lat as Double, lon as Double);
                _distanceRemaining = _route.distanceRemaining();
                if (_distanceRemaining != null) { _everLocated = true; }
                _offCourseDistance = _route.distanceToRoute();
                _bearingToRoute = _route.bearingToRoute(lat as Double, lon as Double);
                updateClimbs(_route.distanceTravelled());
            } else {
                // No position this tick. Drop the fix, so distanceTravelled()
                // stops handing out the last projection: the turn banner used
                // to freeze at "220 m -- Rocky Ridge Rd" and stay there
                // through the junction and beyond. Tree cover and bridges are
                // exactly where fixes drop, and exactly where junctions are.
                _route.clearFix();
                _distanceRemaining = null;
                _offCourseDistance = null;
                _bearingToRoute = null;
                _route.climbProfile().locate(null);
                clearClimbState();
            }

            if (_cueSheet != null) { _cueSheet.locate(_route.distanceTravelled()); }
            _offCourse.update(_offCourseDistance);
            _secondsRemaining = _arrival.secondsFor(_distanceRemaining);
        }

        //! Position the rider on the elevation profile and cache the answers.
        //! All the climb getters are reads of these fields.
        private function updateClimbs(travelled as Float or Null) as Void {
            var profile = _route.climbProfile();
            profile.locate(travelled);
            _inClimb = profile.inClimb();
            _currentGrade = profile.currentGrade();
            _climbDistanceRemaining = profile.climbDistanceRemaining();
            _climbAscentRemaining = profile.climbAscentRemaining();
            _climbProgress = profile.climbProgress();
            _distanceToNextClimb = profile.distanceToNextClimb();
            _currentClimb = profile.currentClimb();
            _nextClimb = profile.nextClimb();
        }

        // -- route ------------------------------------------------------------

        public function hasRoute() as Boolean {
            return _route.isLoaded() || _demo;
        }

        //! Locations for the visible window of the route, already decimated and
        //! windowed to fit memory. The UI rebuilds its MapPolyline only when
        //! windowVersion() changes.
        public function windowLocations() as Array<Position.Location> {
            return _route.windowLocations();
        }

        public function windowVersion() as Number {
            return _route.windowVersion();
        }

        //! Metres to the end of the route.
        //!
        //! Before the first fix this is the whole route, which is not a guess:
        //! a route you have not started has all of itself remaining, and the
        //! number comes from the route's own geometry. Showing "--" there was
        //! worse than useless -- you load a 100 km route and the one number you
        //! want confirmed is missing.
        //!
        //! Losing the fix later is a different thing entirely and still reports
        //! null. Jumping from 20 km left back to 100 would be a lie, and the
        //! kind that is believed.
        public function distanceRemaining() as Float or Null {
            if (_distanceRemaining != null) { return _distanceRemaining; }
            if (_route.isLoaded() && !_everLocated) { return _route.totalDistance(); }
            return (_demo && !_route.isLoaded()) ? 38400.0 : null;
        }

        public function secondsRemaining() as Number or Null {
            if (_secondsRemaining != null) { return _secondsRemaining; }
            return (_demo && !_route.isLoaded()) ? 6540 : null;
        }

        // -- off course -------------------------------------------------------

        public function isOffCourse() as Boolean {
            return _offCourse.isOffCourse();
        }

        //! Metres from the nearest point on the route.
        public function offCourseDistance() as Float or Null {
            return _offCourseDistance;
        }

        //! Compass bearing from here back to the nearest point on the route.
        public function bearingToRoute() as Float or Null {
            return _bearingToRoute;
        }

        //! Total length of the loaded route in metres, null when there is none.
        //!
        //! Taken from the route model's own cumulative distance, so it is right
        //! before the ride starts and cannot drift with GPS noise or a paused
        //! timer. The UI must not reconstruct this as remaining + elapsed:
        //! elapsed distance is odometer distance, which is a different quantity
        //! and is zero on the start line.
        public function routeTotalDistance() as Float or Null {
            if (_route.isLoaded()) { return _route.totalDistance(); }
            return (_demo) ? 42200.0 : null;
        }

        // -- climb ------------------------------------------------------------
        //
        // Climbs come from the route's elevation profile, not from live
        // altitude: the profile is known in advance, which is the only way to
        // warn about a climb *before* it starts. Demo values stand in only while
        // there is no elevation profile to read.

        //! True when the route carries elevation at all. The UI can use this to
        //! hide the climb panel outright rather than paint a row of dashes.
        public function hasElevationProfile() as Boolean {
            return _route.hasElevation() || (_demo && !_route.isLoaded());
        }

        public function inClimb() as Boolean {
            if (usingRealClimbs()) { return _inClimb; }
            return _demo;
        }

        public function currentGrade() as Float or Null {
            if (usingRealClimbs()) { return _currentGrade; }
            return _demo ? 6.4 : null;
        }

        public function climbDistanceRemaining() as Float or Null {
            if (usingRealClimbs()) { return _climbDistanceRemaining; }
            return _demo ? 1250.0 : null;
        }

        public function climbAscentRemaining() as Float or Null {
            if (usingRealClimbs()) { return _climbAscentRemaining; }
            return _demo ? 88.0 : null;
        }

        //! How far through the current climb the rider is, 0..1, or null when
        //! not in one. Cheap for a progress bar; the UI should not divide.
        public function climbProgress() as Float or Null {
            if (usingRealClimbs()) { return _climbProgress; }
            return _demo ? 0.35 : null;
        }

        //! The climb being ridden, or null. Carries its bounds as distances
        //! along the route, its ascent and average/max gradient, and a gradient
        //! profile for rendering. See Core.Climb.
        public function currentClimb() as Climb or Null {
            if (usingRealClimbs()) { return _currentClimb; }
            return _demo ? _demoClimb : null;
        }

        //! The next climb ahead of the rider, or null when none remains. This is
        //! what a "climb coming up" warning is built from, together with
        //! `distanceToNextClimb()`.
        public function nextClimb() as Climb or Null {
            if (usingRealClimbs()) { return _nextClimb; }
            return null;
        }

        //! Metres until the next climb starts, null when there is none ahead.
        public function distanceToNextClimb() as Float or Null {
            if (usingRealClimbs()) { return _distanceToNextClimb; }
            return null;
        }

        //! Every climb on the route, in order. Available as soon as the route is
        //! loaded, before the ride starts -- that is the point of detecting
        //! climbs from the profile rather than from live altitude.
        public function climbs() as Array<Climb> {
            return _route.climbProfile().climbs();
        }

        //! True once there is a real elevation profile to read, at which point
        //! the demo stand-ins step aside.
        private function usingRealClimbs() as Boolean {
            return _route.hasElevation();
        }

        // -- next turn --------------------------------------------------------

        //! Load the cue sheet that came with the route.
        public function loadCues(raw as Array or Null) as Void {
            if (_cueSheet == null) { _cueSheet = new CueSheet(); }
            (_cueSheet as CueSheet).load(raw);
        }

        public function hasCues() as Boolean {
            return (_cueSheet != null) && (_cueSheet as CueSheet).isLoaded();
        }

        public function nextTurnDistance() as Float or Null {
            if (hasCues()) { return (_cueSheet as CueSheet).nextDistance(); }
            return _demo ? 300.0 : null;
        }

        //! Where the next cue is along the route, for anything that has to tell
        //! one cue from another. See CueSheet.nextAt.
        public function nextTurnAt() as Float or Null {
            if (hasCues()) { return (_cueSheet as CueSheet).nextAt(); }
            return _demo ? 300.0 : null;
        }

        public function nextTurnType() as Number {
            if (hasCues()) { return (_cueSheet as CueSheet).nextType(); }
            return _demo ? TURN_RIGHT : TURN_NONE;
        }

        //! The turn after the next one. Null distance means there is not one
        //! ahead, or we cannot place ourselves on the route yet.
        public function turnAfterNextDistance() as Float or Null {
            if (hasCues()) { return (_cueSheet as CueSheet).afterDistance(); }
            return _demo ? 1400.0 : null;
        }

        public function turnAfterNextType() as Number {
            if (hasCues()) { return (_cueSheet as CueSheet).afterType(); }
            return _demo ? TURN_LEFT : TURN_NONE;
        }

        public function nextTurnName() as String or Null {
            if (hasCues()) { return (_cueSheet as CueSheet).nextName(); }
            return _demo ? "Rocky Ridge Rd" : null;
        }

        // -- rider sensors -----------------------------------------------------

        //! Heart rate in bpm, or null when no strap is reporting.
        //!
        //! Null is not zero. A dash is the honest answer for a missing strap,
        //! and 0 bpm would be a claim about a rider who is not wearing one.
        public function heartRate() as Number or Null {
            if (_hr != null) { return _hr; }
            return _demo ? 148 : null;
        }

        //! 0-based cog index, or null when no drivetrain is reporting.
        public function gearIndex() as Number or Null {
            if (_gearIndex != null) { return _gearIndex; }
            return _demo ? 5 : null;
        }

        //! How many cogs, or null when unknown. Needed to know which end of the
        //! cassette an index is at, which is the only thing the alert cares
        //! about.
        public function gearCount() as Number or Null {
            if (_gearCount != null) { return _gearCount; }
            return _demo ? 12 : null;
        }

        // -- radar ------------------------------------------------------------

        public function radarTargets() as Array<Threat> {
            if (_radar == null) { return [] as Array<Threat>; }
            return _radar.threats(System.getTimer());
        }

        //! Highest current threat, or null when the radar is not reporting.
        //! Null is meaningfully different from THREAT_NONE: one means "no idea",
        //! the other means "checked, clear".
        public function radarWorst() as Number or Null {
            if (_radar == null) { return null; }
            return _radar.worst(System.getTimer());
        }

        public function radarAvailable() as Boolean {
            if (_radar == null) { return false; }
            return _radar.isAvailable(System.getTimer());
        }

        //! Test seam: inject raw radar values without an ANT device.
        public function ingestRadar(raw as Array<Array>, nowMs as Number) as Void {
            if (_radar != null) { _radar.ingest(raw, nowMs); }
        }
    }
}
