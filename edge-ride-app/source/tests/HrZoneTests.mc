import Toybox.Lang;
import Toybox.Test;
import Toybox.UserProfile;

//! Heart rate zones (KEV-99).
//!
//! The strip read `HEART · Z1` at 148 bpm, which is threshold for most riders.
//! Two candidate causes -- an absent profile answering Z1 instead of "unknown",
//! or a wrong boundary walk -- and the fix for one is wrong for the other, so
//! the first thing here is a probe that prints what the device actually returns.

//! What the simulator's cycling profile actually returns. Kept as a literal
//! because it is the evidence for everything below, and because a future SDK
//! quietly returning something sane should not make these tests vacuous.
function simulatorBikingZones() as Array<Number> {
    return [128, 153, 179, 204, 230, 185] as Array<Number>;
}

//! A realistic Garmin array: five zones described by six ascending bounds,
//! from a 185 bpm max. 148 is the zone 4 lower bound.
function realisticZones() as Array<Number> {
    return [93, 111, 130, 148, 167, 185] as Array<Number>;
}

//! The bug this issue was filed for, pinned as a test.
(:test)
function hrZones_thresholdEffortIsNotZoneOne(logger as Test.Logger) as Boolean {
    Test.assertEqualMessage(
        HrZones.zoneOf(realisticZones(), 148), 4,
        "148 against a 185 max is zone 4, and reading it as zone 1 is the "
        + "reassuring direction -- the worst way for this number to be wrong"
    );
    return true;
}

//! The measured cause: not a wrong walk, a nonsense array.
(:test)
function hrZones_incoherentZonesSayNothing(logger as Test.Logger) as Boolean {
    var junk = simulatorBikingZones();
    Test.assertMessage(!HrZones.isUsable(junk), "230 followed by 185 is not a set of bounds");
    Test.assertMessage(HrZones.zoneOf(junk, 148) == null, "so no zone can be claimed");
    Test.assertMessage(HrZones.zoneOf(junk, 90) == null, "at any heart rate");
    Test.assertMessage(HrZones.zoneOf(junk, 200) == null, "including a high one");

    // Had the guard not been there, the walk would have answered zone 1 for a
    // threshold effort: 148 sits inside the first band, 128..153.
    Test.assertMessage(junk[0] < 148 && 148 < junk[1],
                       "which is exactly how 148 landed in zone 1");
    return true;
}

//! Every boundary, because off-by-one at a boundary is the likely shape of a
//! walk like this and no test asserted one before.
(:test)
function hrZones_boundariesLandInTheHigherZone(logger as Test.Logger) as Boolean {
    var z = realisticZones();
    Test.assertEqualMessage(HrZones.zoneOf(z, 111), 2, "a bound belongs to the zone it opens");
    Test.assertEqualMessage(HrZones.zoneOf(z, 130), 3, "130 opens zone 3");
    Test.assertEqualMessage(HrZones.zoneOf(z, 167), 5, "167 opens zone 5");
    Test.assertEqualMessage(HrZones.zoneOf(z, 110), 1, "and one below it is the zone beneath");
    Test.assertEqualMessage(HrZones.zoneOf(z, 129), 2, "129 is still zone 2");
    Test.assertEqualMessage(HrZones.zoneOf(z, 166), 4, "166 is still zone 4");
    return true;
}

//! Outside the profile entirely. A heart rate below zone 1 or above max is a
//! real reading, not an error, and must not fall off either end of the walk.
(:test)
function hrZones_outsideTheProfileStillAnswers(logger as Test.Logger) as Boolean {
    var z = realisticZones();
    Test.assertEqualMessage(HrZones.zoneOf(z, 60), 1, "resting is zone 1, not null and not zone 0");
    Test.assertEqualMessage(HrZones.zoneOf(z, 200), 5, "and a sprint above max is still zone 5");
    return true;
}

//! Nothing to say is said as nothing.
(:test)
function hrZones_absentDataSaysNothing(logger as Test.Logger) as Boolean {
    Test.assertMessage(HrZones.zoneOf(null, 148) == null, "no zones, no zone");
    Test.assertMessage(HrZones.zoneOf(realisticZones(), null) == null, "no heart rate, no zone");
    Test.assertMessage(HrZones.zoneOf([150] as Array<Number>, 148) == null,
                       "a single bound describes no band");
    return true;
}
