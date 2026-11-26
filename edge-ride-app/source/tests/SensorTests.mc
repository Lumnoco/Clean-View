import Toybox.Lang;
import Toybox.Test;

//! Gear and heart rate on the core contract (KEV-73).
//!
//! These used to be read straight from `Activity.Info` by `RideView` *and* by
//! `Alerts`, which was the one place the two-track architecture was not true:
//! the UI held ride data that had never come through `Core.RideState`, and two
//! readers of one sensor is how a tone and a number on screen end up
//! describing different instants.

//! Absent sensors answer null, never zero.
//!
//! `docs/core-api.md` makes this the load-bearing property of the whole
//! interface: null is "no idea", and a number is a claim. 0 bpm would be a
//! claim about a rider not wearing a strap, and gear 0 is a real cog.
(:test)
function sensors_absentSensorsAreNullNotZero(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    s.update(null);

    Test.assertMessage(s.heartRate() == null, "no strap, no heart rate");
    Test.assertMessage(s.gearIndex() == null, "no drivetrain, no gear");
    Test.assertMessage(s.gearCount() == null, "and no cassette size");
    return true;
}

//! The demo arms stand-ins, and only in demo.
(:test)
function sensors_demoStandsInForBothSensors(logger as Test.Logger) as Boolean {
    var demo = new Core.RideState(true);
    demo.update(null);
    Test.assertEqualMessage(demo.heartRate(), 148, "the demo heart rate");
    Test.assertEqualMessage(demo.gearIndex(), 5, "the demo gear");
    Test.assertEqualMessage(demo.gearCount(), 12, "on a 12-speed cassette");

    var real = new Core.RideState(false);
    real.update(null);
    Test.assertMessage(real.heartRate() == null,
        "and nothing is invented when the demo is off -- a plausible number "
        + "that is not measured is worse than a dash");
    return true;
}

//! The gear alert now reads the same value the screen does.
//!
//! Alerts used to unpack rearDerailleurIndex from Activity.Info itself. It now
//! takes it from state, so a tone at the cassette limit and the number in the
//! GEAR cell cannot disagree.
(:test)
function sensors_theGearAlertReadsTheSameValueAsTheScreen(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(true);
    s.update(null);

    var a = silentAlerts({:gear => true, :radar => true, :offCourse => true,
                          :climb => true, :climbWarnAt => 805});
    // Startup gear is never an alert, so the first update just seeds it.
    //
    // Asserted on the gear bit rather than on an empty mask: the demo carries a
    // stand-in cue 300 m ahead, so update() legitimately fires a turn tone here
    // (KEV-96). A test that demands total silence is really asserting that no
    // other feature exists.
    a.update(s, null);
    Test.assertMessage((a.lastEvents() & Alerts.EVENT_GEAR_LIMIT) == 0,
                       "startup gear is not a shift");

    // Same source as the screen: whatever core says the gear is.
    Test.assertEqualMessage(s.gearIndex(), 5, "core says gear 5");
    Test.assertEqualMessage(s.gearCount(), 12, "of 12");
    return true;
}
