import Toybox.Lang;
import Toybox.Test;

//! Tests for core ride logic. Run with:  ./dev.sh test
//!
//! Core is deliberately free of UI so it can be tested without rendering.
//! Every new core behaviour should arrive with a test here.

(:test)
function rideState_reportsNoRouteByDefault(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(false);
    Test.assertEqualMessage(s.hasRoute(), false, "expected no route without demo data");
    Test.assertEqualMessage(s.distanceRemaining(), null, "expected null distance without a route");
    return true;
}

(:test)
function rideState_isSafeBeforeAnyUpdate(logger as Test.Logger) as Boolean {
    // The UI calls every getter each frame, including before the first update.
    var s = new Core.RideState(false);
    Test.assertEqualMessage(s.isOffCourse(), false, "off-course must default false");
    Test.assertEqualMessage(s.nextTurnType(), Core.TURN_NONE, "turn type must default to none");
    Test.assertEqualMessage(s.radarTargets().size(), 0, "radar must default to empty");
    Test.assertEqualMessage(s.windowLocations().size(), 0, "window must default to empty");
    return true;
}

(:test)
function rideState_demoModeFeedsTheUi(logger as Test.Logger) as Boolean {
    var s = new Core.RideState(true);
    logger.debug("demo distanceRemaining = " + s.distanceRemaining());
    Test.assert(s.hasRoute());
    Test.assert(s.distanceRemaining() != null);
    Test.assert(s.nextTurnName() != null);
    return true;
}
