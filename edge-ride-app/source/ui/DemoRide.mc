import Toybox.AntPlus;
import Toybox.Application;
import Toybox.Lang;
import Toybox.Math;

//! Development scaffolding, and the single switch that arms all of it.
//!
//! The simulator provides no position feed, and Route builds its render window
//! only once locate() has had a fix -- so without this the map would never show
//! a polyline. Feeding synthetic positions also lets us watch the window page
//! and the map track, which a static route would not exercise.
//!
//! ==========================================================================
//!  Everything fake in this app hangs off `enabled()`: the synthetic rider and
//!  route here, the stand-in radar, gear, heart rate and speed in RideView, and
//!  core's own demo values via `new Core.RideState(demo)`.
//!
//!  It is off by default and it must stay that way. Almost nothing on screen is
//!  real until a route loads, and a plausible number that is not measured is
//!  worse than a dash -- on a real ride you would act on it. When it is on, the
//!  ride screen says DEMO for as long as it is on.
//! ==========================================================================
module DemoRide {

    //! Compiled-in switch, for sideloaded builds: a sideloaded app's settings
    //! do not reliably reach Garmin Connect Mobile, so on the physical device
    //! this is the only one of the two that works. Leave it false on main.
    const ENABLED = false;

    //! Either switch arms the demo, and neither can silently disarm it: the
    //! property is how the simulator turns it on without editing source, and
    //! the constant is how a sideloaded build does.
    function enabled() as Boolean {
        if (ENABLED) { return true; }
        var v = Application.Properties.getValue("demoMode");
        return (v instanceof Lang.Boolean) && (v as Boolean);
    }

    //! Flat [lat, lon, ...] in degrees, inside the simulator's seeded map area.
    function coords() as Array<Numeric> {
        return [
            38.85350d, -94.80120d, 38.85372d, -94.80060d,
            38.85391d, -94.79990d, 38.85404d, -94.79920d,
            38.85430d, -94.79880d, 38.85465d, -94.79860d,
            38.85508d, -94.79855d, 38.85545d, -94.79840d,
            38.85575d, -94.79800d, 38.85595d, -94.79745d,
            38.85610d, -94.79690d, 38.85640d, -94.79650d,
            38.85678d, -94.79625d, 38.85700d, -94.79570d,
            38.85690d, -94.79510d, 38.85655d, -94.79470d,
            38.85610d, -94.79455d, 38.85560d, -94.79460d,
            38.85510d, -94.79480d, 38.85465d, -94.79515d,
            38.85430d, -94.79560d, 38.85400d, -94.79615d,
            38.85378d, -94.79680d, 38.85362d, -94.79750d,
            38.85352d, -94.79830d, 38.85348d, -94.79920d,
            38.85345d, -94.80010d
        ];
    }

    //! Walks the route at a steady speed, looping at the end.
    class Rider {
        private var _lat as Array<Double>;
        private var _lon as Array<Double>;
        private var _i as Number = 0;
        private var _t as Double = 0.0d;
        private var _speed as Float;

        //! @param speed metres per second
        public function initialize(speed as Float) {
            _speed = speed;
            var c = coords();
            _lat = [] as Array<Double>;
            _lon = [] as Array<Double>;
            for (var k = 0; k < c.size(); k += 2) {
                _lat.add((c[k] as Numeric).toDouble());
                _lon.add((c[k + 1] as Numeric).toDouble());
            }
        }

        public function speed() as Float { return _speed; }

        //! Advance one second and return [lat, lon].
        public function step() as Array<Double> {
            var n = _lat.size();
            if (n < 2) { return [_lat[0], _lon[0]]; }

            var j = (_i + 1) % n;
            var dLat = _lat[j] - _lat[_i];
            var dLon = _lon[j] - _lon[_i];

            // Crude local metres: good enough to pace a demo.
            var mLat = dLat * 111320.0d;
            var mLon = dLon * 111320.0d * 0.78d;
            var segLen = Math.sqrt((mLat * mLat) + (mLon * mLon));
            if (segLen < 1.0d) { segLen = 1.0d; }

            _t += _speed.toDouble() / segLen;
            while (_t >= 1.0d) {
                _t -= 1.0d;
                _i = (_i + 1) % n;
                j = (_i + 1) % n;
                dLat = _lat[j] - _lat[_i];
                dLon = _lon[j] - _lon[_i];
            }

            return [_lat[_i] + (dLat * _t), _lon[_i] + (dLon * _t)];
        }
    }

    //! A radar that actually reports, rather than a level painted on the band.
    //!
    //! The demo used to hand `RideView` a single threat *level*, which had two
    //! consequences nobody noticed until the ribbon was finally photographed
    //! (KEV-86): the per-target marks were never drawn, because there were no
    //! targets to draw -- and the **no-sensor dashes could not appear at all**,
    //! because a painted level meant the ribbon never saw a silent radar.
    //! Between them that hid three of the ribbon's four states.
    //!
    //! So the demo drives `Core.Radar` through its real ingestion path instead,
    //! and walks the states on a cycle: silent, clear, one car back, a group,
    //! then one closing fast. Everything the ribbon can draw is now reachable
    //! by running the app.
    class RadarWalk {

        //! Seconds per state. Long enough to read, short enough that a full
        //! cycle fits in the time anyone spends looking at the demo.
        const PHASE_S = 8;

        //! Raw targets for this instant, or null to ingest nothing -- which is
        //! how the sensor is made to go stale, since Radar.isAvailable is a
        //! timeout on the last report.
        public function step(nowMs as Number) as Array<Array> or Null {
            var phase = ((nowMs / 1000) / PHASE_S) % 5;

            if (phase == 0) { return null; }
            if (phase == 1) { return [] as Array<Array>; }
            if (phase == 2) {
                return [[120.0, 8.0, AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING, 0]];
            }
            if (phase == 3) {
                return [
                    [110.0, 6.0, AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING, 0],
                    [45.0, 9.0, AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING, 0],
                    [15.0, 4.0, AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING, 0]
                ];
            }
            return [
                [30.0, 18.0, AntPlus.THREAT_LEVEL_VEHICLE_FAST_APPROACHING, 0],
                [95.0, 7.0, AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING, 0]
            ];
        }
    }
}
