import Toybox.Activity;
import Toybox.Lang;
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

        public function initialize(demo as Boolean) {
            _demo = demo;
        }

        //! Called once per second with fresh activity data.
        public function update(info as Activity.Info) as Void {
        }

        // -- route ------------------------------------------------------------

        public function hasRoute() as Boolean {
            return _demo;
        }

        //! Locations for the visible window of the route, already decimated and
        //! windowed to fit memory. The UI rebuilds its MapPolyline only when
        //! windowVersion() changes.
        public function windowLocations() as Array<Position.Location> {
            return [];
        }

        public function windowVersion() as Number {
            return 0;
        }

        public function distanceRemaining() as Float or Null {
            return _demo ? 38400.0 : null;
        }

        public function secondsRemaining() as Number or Null {
            return _demo ? 6540 : null;
        }

        // -- off course -------------------------------------------------------

        public function isOffCourse() as Boolean {
            return false;
        }

        //! Metres from the nearest point on the route.
        public function offCourseDistance() as Float or Null {
            return null;
        }

        //! Compass bearing from here back to the nearest point on the route.
        public function bearingToRoute() as Float or Null {
            return null;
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
            return [];
        }
    }
}
