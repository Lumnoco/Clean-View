import Toybox.Lang;
import Toybox.Test;

//! Tests for Units.
//!
//! The conversions are the whole risk here: a wrong constant does not crash, it
//! quietly tells a rider the junction is 500 of something it is not. So both
//! systems are asserted against hand-checked values.
//!
//! These drive the cached preference directly rather than the device setting --
//! module-level variables are public in Monkey C whether or not one wants them
//! to be, and a test that depended on the simulator's unit setting would pass or
//! fail for reasons that have nothing to do with this code. Every test restores
//! it with Units.refresh().

function useMetric() as Void {
    Units._distanceMetric = true;
    Units._elevationMetric = true;
}

function useStatute() as Void {
    Units._distanceMetric = false;
    Units._elevationMetric = false;
}

(:test)
function units_longDistance(logger as Test.Logger) as Boolean {
    useMetric();
    Test.assertEqualMessage(Units.long(38400.0), "38.4", "metres to km");
    Test.assertEqualMessage(Units.longLabel(), "KM", "metric label");

    useStatute();
    // 38400 m = 23.86 mi
    Test.assertEqualMessage(Units.long(38400.0), "23.9", "metres to miles");
    Test.assertEqualMessage(Units.longLabel(), "MI", "statute label");

    Units.refresh();
    return true;
}

(:test)
function units_nearDistanceSwitchesUnitAsItShrinks(logger as Test.Logger) as Boolean {
    useMetric();
    Test.assertEqualMessage(Units.near(400.0), "400 m", "metres up close");
    Test.assertEqualMessage(Units.near(2500.0), "2.5 km", "km further out");

    useStatute();
    // 400 m = 1312 ft, so still feet; 152 m = 500 ft.
    Test.assertEqualMessage(Units.near(152.4), "500 ft", "feet up close");
    Test.assertEqualMessage(Units.near(2500.0), "1.6 mi", "miles further out");

    Units.refresh();
    return true;
}

//! The crossover must not produce "0.2 mi" where "1000 ft" was meant, or leave
//! a gap where neither branch is taken. Rounding decides it, so the number and
//! the unit cannot disagree at the boundary.
(:test)
function units_nearDistanceCrossoverIsContinuous(logger as Test.Logger) as Boolean {
    useStatute();
    // 1000 ft is the switch: just under is feet, just over is miles.
    var justUnder = 304.0;   // 997.4 ft
    var justOver = 305.5;    // 1002.3 ft
    Test.assertEqualMessage(Units.nearUnit(justUnder), "ft", "under the switch is feet");
    Test.assertEqualMessage(Units.nearUnit(justOver), "mi", "over it is miles");
    logger.debug("crossover: " + Units.near(justUnder) + " -> " + Units.near(justOver));

    useMetric();
    Test.assertEqualMessage(Units.nearUnit(999.0), "m", "under 1 km is metres");
    Test.assertEqualMessage(Units.nearUnit(1000.0), "km", "at 1 km it switches");

    Units.refresh();
    return true;
}

(:test)
function units_speed(logger as Test.Logger) as Boolean {
    useMetric();
    Test.assertEqualMessage(Units.speed(7.5), "27.0", "7.5 m/s is 27 km/h");
    Test.assertEqualMessage(Units.speedLabel(), "KM/H", "metric speed label");

    useStatute();
    // 7.5 m/s = 16.78 mph
    Test.assertEqualMessage(Units.speed(7.5), "16.8", "7.5 m/s is 16.8 mph");
    Test.assertEqualMessage(Units.speedLabel(), "MPH", "statute speed label");

    Units.refresh();
    return true;
}

//! Elevation follows its own device setting: miles of road with metres of
//! climbing is a combination riders really do use.
(:test)
function units_elevationIsIndependentOfDistance(logger as Test.Logger) as Boolean {
    Units._distanceMetric = false;
    Units._elevationMetric = true;
    Test.assertEqualMessage(Units.long(1609.344), "1.0", "miles for distance");
    Test.assertEqualMessage(Units.elevation(110.0), "110 m", "metres for climbing");

    Units._elevationMetric = false;
    // 110 m = 360.9 ft
    Test.assertEqualMessage(Units.elevation(110.0), "361 ft", "and feet when asked");

    Units.refresh();
    return true;
}
