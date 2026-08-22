import Toybox.AntPlus;
import Toybox.Lang;
import Toybox.System;

module Core {

    //! Varia radar.
    //!
    //! Uses the listener rather than polling `getRadarInfo()` because we need a
    //! heartbeat. A silent radar and a clear road both yield an empty target
    //! list, and the UI shows green for "checked, clear" -- painting green when
    //! the sensor is simply absent would be false reassurance. A callback is
    //! evidence the radar is alive; going quiet for STALE_MS means unknown.
    class Radar {

        //! Varia reports roughly once a second; five seconds of silence is a
        //! dropout rather than a gap.
        const STALE_MS = 5000;

        private var _device as AntPlus.BikeRadar or Null = null;
        private var _threats as Array<Threat> = [] as Array<Threat>;
        private var _lastMs as Number or Null = null;

        public function initialize() {
            try {
                _device = new AntPlus.BikeRadar(new RadarListener(self));
            } catch (e) {
                // No ANT permission, or no radar on this device. Stay silent
                // rather than failing the ride.
                _device = null;
            }
        }

        //! Called by the listener when the radar reports.
        public function onRadarData(data as Array<AntPlus.RadarTarget> or Null) as Void {
            var raw = [] as Array<Array>;
            if (data != null) {
                for (var i = 0; i < data.size(); i += 1) {
                    var t = data[i];
                    if (t == null) { continue; }
                    raw.add([t.range, t.speed, t.threat, t.threatSide]);
                }
            }
            ingest(raw, System.getTimer());
        }

        //! Pure mapping from raw values to Core.Threat, split out so it can be
        //! tested without an ANT device -- `AntPlus.RadarTarget` cannot be
        //! constructed in a test.
        //!
        //! @param raw array of [range, speed, threatLevel, threatSide]
        public function ingest(raw as Array<Array>, nowMs as Number) as Void {
            var out = [] as Array<Threat>;

            for (var i = 0; i < raw.size(); i += 1) {
                var r = raw[i];
                var t = new Threat();
                t.range = (r[0] == null) ? 0.0 : (r[0] as Numeric).toFloat();
                t.speed = (r[1] == null) ? 0.0 : (r[1] as Numeric).toFloat();
                t.level = _level(r[2]);
                t.onLeft = (r[3] == AntPlus.THREAT_SIDE_LEFT);
                t.onRight = (r[3] == AntPlus.THREAT_SIDE_RIGHT);
                out.add(t);
            }

            // Nearest first, so the UI can render by proximity without sorting.
            for (var i = 1; i < out.size(); i += 1) {
                var key = out[i];
                var j = i - 1;
                while (j >= 0 && out[j].range > key.range) {
                    out[j + 1] = out[j];
                    j -= 1;
                }
                out[j + 1] = key;
            }

            _threats = out;
            _lastMs = nowMs;
        }

        function _level(raw as Object or Null) as Number {
            if (raw == AntPlus.THREAT_LEVEL_VEHICLE_FAST_APPROACHING) { return THREAT_FAST; }
            if (raw == AntPlus.THREAT_LEVEL_VEHICLE_APPROACHING) { return THREAT_APPROACHING; }
            return THREAT_NONE;
        }

        //! True only while the radar is actively reporting. Distinguishes
        //! "clear" from "we have no idea".
        public function isAvailable(nowMs as Number) as Boolean {
            if (_lastMs == null) { return false; }
            return (nowMs - _lastMs) < STALE_MS;
        }

        public function threats(nowMs as Number) as Array<Threat> {
            if (!isAvailable(nowMs)) { return [] as Array<Threat>; }
            return _threats;
        }

        //! Highest threat among all vehicles, or null when the radar is not
        //! reporting. Worst case wins: one fast car outranks three slow ones.
        public function worst(nowMs as Number) as Number or Null {
            if (!isAvailable(nowMs)) { return null; }
            var worst = THREAT_NONE;
            for (var i = 0; i < _threats.size(); i += 1) {
                if (_threats[i].level > worst) { worst = _threats[i].level; }
            }
            return worst;
        }
    }

    class RadarListener extends AntPlus.BikeRadarListener {
        private var _owner as Radar;

        public function initialize(owner as Radar) {
            BikeRadarListener.initialize();
            _owner = owner;
        }

        public function onBikeRadarUpdate(data as Array<AntPlus.RadarTarget>) as Void {
            _owner.onRadarData(data);
        }
    }
}
