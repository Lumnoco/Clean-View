import Toybox.Lang;

module Core {

    //! Arrival estimation. `Activity.Info` has no `timeToDestination`, so the
    //! number has to be built here.
    //!
    //! Design notes:
    //!
    //! - **Stopped time is excluded.** Samples below `movingSpeed` are dropped
    //!   entirely rather than averaged in as zeros. A traffic light does not
    //!   make the rest of the ride slower, and a long stop would otherwise drag
    //!   the average toward zero and the estimate toward infinity.
    //! - **The smoothing is slow on purpose.** A short window makes the arrival
    //!   time lurch every time the road tilts, which is exactly when a rider is
    //!   most likely to be looking at it. The default alpha gives a time
    //!   constant of roughly eight minutes, long enough to ride over a rise
    //!   without the estimate chasing it. This was measured, not guessed: at
    //!   alpha 0.01 a two-minute climb at half speed dragged the estimate
    //!   2.8 m/s down, which is exactly the lurch this is meant to avoid. At
    //!   0.002 the same climb moves it by about 1 m/s.
    //! - **Bias correction** (dividing by `1 - (1-alpha)^n`) keeps that slow
    //!   filter from spending the first few minutes reporting a speed near zero
    //!   just because it started there. Without it, a slow EMA and a usable
    //!   early estimate are mutually exclusive.
    //! - **Null beats a guess.** Before `minSamples` moving samples, there is no
    //!   answer, and the UI renders "--". A wrong arrival time is worse than no
    //!   arrival time.
    class Arrival {

        private var _alpha as Float = 0.002;
        private var _movingSpeed as Float = 0.8;   // m/s; below this we are stopped
        private var _minSamples as Number = 5;

        private var _ema as Float = 0.0;
        private var _bias as Float = 0.0;          // 1 - (1-alpha)^n
        private var _samples as Number = 0;

        public function initialize(options as Dictionary or Null) {
            if (options != null) {
                if (options.hasKey(:alpha)) {
                    _alpha = (options[:alpha] as Numeric).toFloat();
                }
                if (options.hasKey(:movingSpeed)) {
                    _movingSpeed = (options[:movingSpeed] as Numeric).toFloat();
                }
                if (options.hasKey(:minSamples)) {
                    _minSamples = (options[:minSamples] as Numeric).toNumber();
                }
            }
            if (_alpha <= 0.0 || _alpha > 1.0) { _alpha = 0.002; }
        }

        //! Feed one speed sample in m/s, or null when speed is unavailable.
        //! Null and stopped samples are both ignored, not zeroed.
        public function update(speed as Float or Null) as Void {
            if (speed == null) { return; }
            var v = speed as Float;
            if (v < _movingSpeed) { return; }

            _ema = _ema + _alpha * (v - _ema);
            _bias = _bias + _alpha * (1.0 - _bias);
            _samples += 1;
        }

        //! Smoothed moving speed in m/s, or null before there is enough data.
        public function averageSpeed() as Float or Null {
            if (_samples < _minSamples || _bias <= 0.0) { return null; }
            return (_ema / _bias).toFloat();
        }

        public function sampleCount() as Number {
            return _samples;
        }

        //! Seconds to cover `distance` metres at the smoothed speed. Null when
        //! either input is missing.
        public function secondsFor(distance as Float or Null) as Number or Null {
            if (distance == null) { return null; }
            var v = averageSpeed();
            if (v == null || (v as Float) <= 0.0) { return null; }
            var d = distance as Float;
            if (d < 0.0) { d = 0.0; }
            return (d / (v as Float)).toNumber();
        }

        public function reset() as Void {
            _ema = 0.0;
            _bias = 0.0;
            _samples = 0;
        }
    }
}
