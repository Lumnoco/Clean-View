import Toybox.Activity;
import Toybox.Lang;
import Toybox.Test;

//! The pending-route handoff (KEV-103).
//!
//! A downloaded route is stashed, not applied: building it runs Douglas-Peucker
//! and a ~4000-sample climb profile, which exceeds the watchdog inside the
//! network callback that delivered the last chunk. `RouteLoader` holds it and
//! the app tick applies it.
//!
//! On the 2026-08-24 field test that handoff was broken -- the call in
//! `RideApp.onTick` had been deleted, so every download ended at "BUILDING
//! ROUTE" and stayed there. These pin the loader half of the contract.
//!
//! **The half that broke is still not covered**, and cannot be from here:
//! `RideApp` is an `AppBase` driven by a Timer, with no unit-test seam, so
//! "somebody calls applyPending" is guaranteed by nothing but reading. That is
//! a known blind spot, recorded in STATUS.md rather than papered over.

(:test)
function pending_aLoadedRouteIsHeldUntilItIsApplied(logger as Test.Logger) as Boolean {
    var state = new Core.RideState(false);
    var view = new RideView(state, new RideRecorder(true, Activity.SUB_SPORT_ROAD));
    var loader = new RouteLoader(state, view);

    Test.assertMessage(!loader.hasPending(), "nothing pending before a download");

    loader.onRouteLoaded("test", fixtureStraight(40), [] as Array);
    Test.assertMessage(loader.hasPending(), "a delivered route waits for the tick");
    Test.assertMessage(!state.hasRoute(),
        "and must NOT be built inside the callback -- that is what trips the watchdog");

    Test.assertMessage(loader.applyPending(), "applying reports that it did the work");
    Test.assertMessage(state.hasRoute(), "and the route is now in core");
    Test.assertMessage(!loader.hasPending(), "with nothing left pending");
    return true;
}

//! Applying twice must not rebuild a route that is already in.
(:test)
function pending_applyingTwiceIsHarmless(logger as Test.Logger) as Boolean {
    var state = new Core.RideState(false);
    var view = new RideView(state, new RideRecorder(true, Activity.SUB_SPORT_ROAD));
    var loader = new RouteLoader(state, view);

    loader.onRouteLoaded("test", fixtureStraight(40), [] as Array);
    Test.assertMessage(loader.applyPending(), "first apply does the work");
    Test.assertMessage(!loader.applyPending(), "second says there was nothing to do");
    Test.assertMessage(state.hasRoute(), "and the route is still there");
    return true;
}
