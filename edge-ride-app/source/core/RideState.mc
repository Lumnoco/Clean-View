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
        TURN_ARRIVE = 9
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

        public function initialize(demo as Boolean) {
            _demo = demo;
            _route = new Route(null);
            _offCourse = new OffCourse(null);
            _arrival = new Arrival(null);
            _radar = new Radar();
        }

        //! Load a route from a flat degrees array: [lat0, lon0, lat1, lon1, ...].
        //! Options are passed through to Route (:tolerance, :windowSize, ...).
        public function loadRoute(coords as Array<Numeric>, options as Dictionary or Null) as Void {
            _route = new Route(options);
            _route.loadFlat(coords);
            _offCourse.reset();
            _distanceRemaining = null;
            _secondsRemaining = null;
            _offCourseDistance = null;
            _bearingToRoute = null;
        }

        //! Escape hatch for tests and for the future RideWithGPS ingestion path,
        //! which will build a Route directly rather than through a literal.
        public function setRoute(route as Route) as Void {
            _route = route;
            _offCourse.reset();
        }

        public function route() as Route {
            return _route;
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
                _offCourseDistance = _route.distanceToRoute();
                _bearingToRoute = _route.bearingToRoute(lat as Double, lon as Double);
            } else {
                _distanceRemaining = null;
                _offCourseDistance = null;
                _bearingToRoute = null;
            }

            _offCourse.update(_offCourseDistance);
            _secondsRemaining = _arrival.secondsFor(_distanceRemaining);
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

        public function distanceRemaining() as Float or Null {
            if (_distanceRemaining != null) { return _distanceRemaining; }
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

        // -- climb ------------------------------------------------------------

        public function inClimb() as Boolean {
            return _demo;
        }

        public function currentGrade() as Float or Null {
            return _demo ? 6.4 : null;
        }

        public function climbDistanceRemaining() as Float or Null {
            return _demo ? 1250.0 : null;
        }

        public function climbAscentRemaining() as Float or Null {
            return _demo ? 88.0 : null;
        }

        // -- next turn --------------------------------------------------------

        public function nextTurnDistance() as Float or Null {
            return _demo ? 300.0 : null;
        }

        public function nextTurnType() as Number {
            return _demo ? TURN_RIGHT : TURN_NONE;
        }

        public function nextTurnName() as String or Null {
            return _demo ? "Rocky Ridge Rd" : null;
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
