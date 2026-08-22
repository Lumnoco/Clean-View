import Toybox.Lang;
import Toybox.Test;

//! Tests for Core.Arrival (KEV-37).

(:test)
function arrival_nullBeforeEnoughData(logger as Test.Logger) as Boolean {
    // A wrong arrival time is worse than none, so the estimator must decline to
    // answer until it has something to answer with.
    var a = new Core.Arrival({:minSamples => 5});
    Test.assertMessage(a.averageSpeed() == null, "no speed before any sample");
    Test.assertMessage(a.secondsFor(10000.0) == null, "and therefore no arrival time");

    a.update(8.0);
    a.update(8.0);
    Test.assertMessage(a.averageSpeed() == null, "still not enough at two samples");

    a.update(8.0);
    a.update(8.0);
    a.update(8.0);
    Test.assertMessage(a.averageSpeed() != null, "five samples is enough");
    return true;
}

(:test)
function arrival_nullDistanceGivesNullTime(logger as Test.Logger) as Boolean {
    var a = new Core.Arrival(null);
    for (var i = 0; i < 30; i++) { a.update(8.0); }
    Test.assertMessage(a.secondsFor(null) == null, "no route means no arrival time");
    return true;
}

(:test)
function arrival_convergesOnAConstantSpeed(logger as Test.Logger) as Boolean {
    // Bias correction is what makes this converge quickly despite a very slow
    // filter; without it the first minutes would read far too low.
    var a = new Core.Arrival(null);
    for (var i = 0; i < 60; i++) { a.update(8.0); }
    logger.debug("after 60 samples at 8 m/s: " + a.averageSpeed());
    Test.assertMessage(
        approx(a.averageSpeed(), 8.0, 0.05),
        "should converge on 8 m/s, got " + a.averageSpeed()
    );

    // 8 m/s over 8000 m is 1000 s.
    var secs = a.secondsFor(8000.0);
    logger.debug("secondsFor(8000) = " + secs);
    Test.assertMessage(approx(secs, 1000, 10), "expected ~1000 s, got " + secs);
    return true;
}

(:test)
function arrival_convergesEarly(logger as Test.Logger) as Boolean {
    // The estimate has to be usable a few seconds in, not a few minutes in.
    var a = new Core.Arrival(null);
    for (var i = 0; i < 6; i++) { a.update(10.0); }
    logger.debug("after 6 samples at 10 m/s: " + a.averageSpeed());
    Test.assertMessage(
        approx(a.averageSpeed(), 10.0, 0.1),
        "bias correction should give ~10 m/s immediately, got " + a.averageSpeed()
    );
    return true;
}

//! Edge case named in KEV-37: stopped time must not corrupt the average.
(:test)
function arrival_stopsDoNotCorruptTheAverage(logger as Test.Logger) as Boolean {
    var a = new Core.Arrival(null);
    for (var i = 0; i < 60; i++) { a.update(8.0); }
    var before = a.averageSpeed();

    // Five minutes at a level crossing.
    for (var i = 0; i < 300; i++) { a.update(0.0); }
    var after = a.averageSpeed();

    logger.debug("before stop=" + before + " after stop=" + after);
    Test.assertEqualMessage(after, before, "a stop must not move the moving average at all");
    Test.assertEqualMessage(a.sampleCount(), 60, "and stopped samples are not counted");

    // And the arrival estimate is unchanged, not infinite.
    Test.assertMessage(approx(a.secondsFor(8000.0), 1000, 10), "arrival time survives the stop");
    return true;
}

(:test)
function arrival_nullSpeedIsIgnored(logger as Test.Logger) as Boolean {
    var a = new Core.Arrival(null);
    for (var i = 0; i < 30; i++) {
        a.update(8.0);
        a.update(null);
    }
    Test.assertEqualMessage(a.sampleCount(), 30, "null samples must not be counted");
    Test.assertMessage(approx(a.averageSpeed(), 8.0, 0.1), "nor shift the average");
    return true;
}

//! "Tuned not to swing on every rise": a couple of minutes of climbing at half
//! speed should move the estimate, but nowhere near all the way.
(:test)
function arrival_doesNotSwingOnASingleClimb(logger as Test.Logger) as Boolean {
    var a = new Core.Arrival(null);
    for (var i = 0; i < 600; i++) { a.update(8.0); }
    var flat = a.averageSpeed() as Float;

    for (var i = 0; i < 120; i++) { a.update(4.0); }
    var climbing = a.averageSpeed() as Float;

    var drop = flat - climbing;
    logger.debug("flat=" + flat + " after a 2 min climb=" + climbing + " drop=" + drop);
    Test.assertMessage(drop > 0.05, "the estimate must respond at all, drop=" + drop);
    Test.assertMessage(
        drop < 2.0,
        "but must not chase a single climb toward the climbing speed, drop=" + drop
    );
    return true;
}

(:test)
function arrival_negativeDistanceIsClamped(logger as Test.Logger) as Boolean {
    var a = new Core.Arrival(null);
    for (var i = 0; i < 30; i++) { a.update(8.0); }
    Test.assertEqualMessage(a.secondsFor(-50.0), 0, "past the end means zero, never negative");
    return true;
}

(:test)
function arrival_resetClearsEverything(logger as Test.Logger) as Boolean {
    var a = new Core.Arrival(null);
    for (var i = 0; i < 30; i++) { a.update(8.0); }
    a.reset();
    Test.assertEqualMessage(a.sampleCount(), 0, "sample count cleared");
    Test.assertMessage(a.averageSpeed() == null, "and the speed is unknown again");
    return true;
}
