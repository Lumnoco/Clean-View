import Toybox.Lang;

module Core {

    //! Off-course detection with hysteresis.
    //!
    //! This stands in for rerouting, which Connect IQ simply cannot do -- there
    //! is no routing engine exposed. So the alert *is* the feature, and a
    //! flapping alert is worse than none: it trains you to ignore it.
    //!
    //! Two mechanisms, deliberately, because GPS noise defeats either alone:
    //!
    //! 1. **Split thresholds.** You go off-course at `enterDistance` and only
    //!    come back on at the shorter `exitDistance`. A position dithering
    //!    around a single threshold cannot oscillate across the gap.
    //! 2. **Consecutive samples.** A state change needs several updates in a
    //!    row, so one wild fix -- an urban canyon, a tree tunnel -- cannot
    //!    trigger anything on its own.
    //!
    //! Returning on-course is made *easier* than leaving it (fewer samples): the
    //! cost of a late "you are back" is annoyance, the cost of a late "you are
    //! off" is riding the wrong way.
    class OffCourse {

        private var _enterDistance as Float = 25.0;  // metres
        private var _exitDistance as Float = 12.0;   // metres
        private var _enterSamples as Number = 3;
        private var _exitSamples as Number = 2;

        private var _off as Boolean = false;
        private var _run as Number = 0;      // consecutive samples arguing for a flip
        private var _distance as Float or Null = null;

        public function initialize(options as Dictionary or Null) {
            if (options != null) {
                if (options.hasKey(:enterDistance)) {
                    _enterDistance = (options[:enterDistance] as Numeric).toFloat();
                }
                if (options.hasKey(:exitDistance)) {
                    _exitDistance = (options[:exitDistance] as Numeric).toFloat();
                }
                if (options.hasKey(:enterSamples)) {
                    _enterSamples = (options[:enterSamples] as Numeric).toNumber();
                }
                if (options.hasKey(:exitSamples)) {
                    _exitSamples = (options[:exitSamples] as Numeric).toNumber();
                }
            }
            // An exit threshold at or above the entry threshold is not
            // hysteresis at all, it is a single threshold with extra steps.
            if (_exitDistance >= _enterDistance) {
                _exitDistance = _enterDistance / 2.0;
            }
        }

        //! Feed the current distance from the route, or null when there is no
        //! route or no fix. Null clears the state rather than holding a stale
        //! alert -- we cannot claim you are off a route we do not have.
        public function update(distance as Float or Null) as Void {
            _distance = distance;
            if (distance == null) {
                _off = false;
                _run = 0;
                return;
            }

            var d = distance as Float;
            if (_off) {
                if (d <= _exitDistance) {
                    _run += 1;
                    if (_run >= _exitSamples) {
                        _off = false;
                        _run = 0;
                    }
                } else {
                    _run = 0;
                }
            } else {
                if (d >= _enterDistance) {
                    _run += 1;
                    if (_run >= _enterSamples) {
                        _off = true;
                        _run = 0;
                    }
                } else {
                    _run = 0;
                }
            }
        }

        public function isOffCourse() as Boolean {
            return _off;
        }

        public function distance() as Float or Null {
            return _distance;
        }

        public function reset() as Void {
            _off = false;
            _run = 0;
            _distance = null;
        }
    }
}
