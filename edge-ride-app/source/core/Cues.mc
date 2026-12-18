import Toybox.Lang;

module Core {

    //! The turn-by-turn cue sheet, from RideWithGPS via the proxy.
    //!
    //! This exists because the Garmin SDK exposes **no** turn manoeuvre type —
    //! only `nameOfNextPoint` as a string. Without an outside cue sheet the
    //! turn banner could say a turn was coming but never which way.
    //!
    //! Stored as three parallel arrays rather than an array of objects: a few
    //! hundred cues as objects is a few hundred allocations, and this runs on a
    //! device where the whole app has 1 MB.
    class CueSheet {

        private var _dist as Array<Float> = [] as Array<Float>;
        private var _type as Array<Number> = [] as Array<Number>;
        private var _name as Array<String> = [] as Array<String>;

        //! Index of the next cue at or ahead of the rider, or -1 when past the end.
        private var _idx as Number = -1;
        private var _travelled as Float or Null = null;

        public function initialize() {}

        //! @param raw array of dictionaries: { "d" => metres, "t" => Core.TURN_*, "n" => name }
        public function load(raw as Array or Null) as Void {
            reset();
            if (raw == null) { return; }

            for (var i = 0; i < raw.size(); i += 1) {
                var c = raw[i];
                if (!(c instanceof Lang.Dictionary)) { continue; }
                var d = c["d"];
                var t = c["t"];
                if (!(d instanceof Lang.Number) && !(d instanceof Lang.Float)
                    && !(d instanceof Lang.Double)) { continue; }

                _dist.add((d as Numeric).toFloat());
                // A missing or non-numeric type is not a straight-on. We do
                // not know what it is, and saying so is the only honest
                // option at a junction.
                _type.add((t instanceof Lang.Number) ? t as Number : TURN_UNKNOWN);
                var n = c["n"];
                _name.add((n instanceof Lang.String) ? n as String : "");
            }
            _idx = (_dist.size() > 0) ? 0 : -1;
        }

        public function reset() as Void {
            _dist = [] as Array<Float>;
            _type = [] as Array<Number>;
            _name = [] as Array<String>;
            _idx = -1;
            _travelled = null;
        }

        public function isLoaded() as Boolean {
            return _dist.size() > 0;
        }

        public function size() as Number {
            return _dist.size();
        }

        //! Advance to the next cue ahead of `travelled` metres along the route.
        //!
        //! Walks forward from the last position rather than rescanning, so the
        //! 1 Hz cost does not grow with route length. Rewinds only when the
        //! rider has actually gone backwards — which happens after an off-route
        //! excursion rejoins earlier, and would otherwise leave the banner
        //! pointing at a turn already taken.
        public function locate(travelled as Float or Null) as Void {
            if (travelled == null || _dist.size() == 0) {
                _travelled = travelled;
                return;
            }

            if (_travelled != null && travelled < (_travelled as Float) - 5.0) {
                _idx = 0;
            }
            _travelled = travelled;

            if (_idx < 0) { _idx = 0; }
            while (_idx < _dist.size() && _dist[_idx] < travelled) {
                _idx += 1;
            }
            if (_idx >= _dist.size()) { _idx = -1; }
        }

        //! Metres to the next turn, or null when there is none ahead.
        public function nextDistance() as Float or Null {
            if (_idx < 0 || _travelled == null) { return null; }
            var d = _dist[_idx] - (_travelled as Float);
            return (d < 0.0) ? 0.0 : d;
        }

        //! Guarded on `_travelled` as well as `_idx`, exactly as nextDistance
        //! is. Without that the pair disagree: a real manoeuvre with no
        //! distance beside it, which is a confident arrow at a junction whose
        //! whereabouts we have just admitted we do not know. An earlier bug was this
        //! one a layer up -- a banner frozen at a stale distance through a
        //! junction -- and this is the same shape left in the source.
        //! Where the current cue sits along the route, in metres from the
        //! start. The cue's *identity*, as opposed to nextDistance()'s "how far
        //! from here" -- which shrinks and then jumps, so nothing can dedupe on
        //! it. The climb alert dedupes on startDistance for the same reason.
        public function nextAt() as Float or Null {
            if (_idx < 0) { return null; }
            return _dist[_idx];
        }

        public function nextType() as Number {
            if (_idx < 0 || _travelled == null) { return TURN_NONE; }
            return _type[_idx];
        }

        //! The turn *after* the next one.
        //!
        //! On gravel "left, then immediate right" is common, and committing to
        //! a junction knowing only the first half of it is how you end up on
        //! the wrong road with the banner still insisting you were right.
        //! Everything needed is already here -- this reads one index further
        //! along the same list.
        public function afterDistance() as Float or Null {
            var j = _idx + 1;
            if (_idx < 0 || j >= _dist.size() || _travelled == null) { return null; }
            var d = _dist[j] - (_travelled as Float);
            return (d < 0.0) ? 0.0 : d;
        }

        public function afterType() as Number {
            var j = _idx + 1;
            if (_idx < 0 || j >= _type.size() || _travelled == null) { return TURN_NONE; }
            return _type[j];
        }

        //! Guarded on `_travelled` as well as `_idx`, exactly as `nextDistance`
        //! and `nextType` are.
        //!
        //! It was not, and the three disagreed on screen: with a route loaded
        //! and no fix yet, the band drew "NEXT TURN -- Wall Street" -- no
        //! arrow, no distance, and a confident street name. Naming the road you
        //! are to turn onto while admitting you cannot say where it is is worse
        //! than saying nothing, which is the same argument the comment above
        //! `nextAt` makes about the arrow, and the same bug as the earlier one, a
        //! layer up. The view should not have to re-derive that the three
        //! fields belong together.
        public function nextName() as String or Null {
            if (_idx < 0 || _travelled == null) { return null; }
            var n = _name[_idx];
            return (n.length() > 0) ? n : null;
        }
    }
}
