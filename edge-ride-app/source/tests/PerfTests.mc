import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Test;

//! Cost of building a route, measured.
//!
//! The device killed the app with "Watchdog Tripped Error - Code Executed Too
//! Long" while loading a 102 km route. The whole build has to fit in one
//! callback, so its cost is a correctness constraint, not a nicety. The
//! simulator does not enforce the watchdog, but relative timings here show
//! where the budget actually goes.

//! A route of `n` points with rolling elevation, roughly the shape of a real
//! 100 km ride: 1135 points is what the proxy returns for the metric century.
function _bigRoute(n as Number) as Array<Numeric> {
    var out = [] as Array<Numeric>;
    var lat = 47.6062d;
    var lon = -122.3321d;
    for (var i = 0; i < n; i += 1) {
        lat += 0.00025d;
        lon += 0.00018d * ((i % 7 < 4) ? 1.0d : -1.0d);
        var ele = 60.0 + (Math.sin(i / 45.0) * 55.0) + (Math.sin(i / 7.0) * 4.0);
        out.add(lat);
        out.add(lon);
        out.add(ele);
    }
    return out;
}

(:test)
function perf_routeBuildWithoutDecimation(logger as Test.Logger) as Boolean {
    var coords = _bigRoute(1135);
    var s = new Core.RideState(false);

    var t0 = System.getTimer();
    s.loadRouteWithElevation(coords, { :decimate => false });
    var ms = System.getTimer() - t0;

    logger.debug("build WITHOUT decimation: " + ms + " ms, climbs=" + s.climbs().size());
    Test.assert(s.hasRoute());

    // Regression guard. This build must fit inside one Connect IQ callback or
    // the device kills the app with a watchdog trip. Measured at ~85 ms; the
    // 1000 ms ceiling is deliberately loose, since it only needs to catch a
    // return to the 5300 ms behaviour that Douglas-Peucker caused.
    Test.assertMessage(ms < 1000,
        "route build took " + ms + " ms — too slow for one callback");
    return true;
}

(:test)
function perf_routeBuildWithDecimation(logger as Test.Logger) as Boolean {
    var coords = _bigRoute(1135);
    var s = new Core.RideState(false);

    var t0 = System.getTimer();
    s.loadRouteWithElevation(coords, null);
    var ms = System.getTimer() - t0;

    logger.debug("build WITH decimation: " + ms + " ms, climbs=" + s.climbs().size());
    Test.assert(s.hasRoute());
    return true;
}

//! Does the climb grid's size actually cost anything?
//!
//! This compared 400 samples against 4000 for a long time without varying
//! anything: `ClimbProfile.initialize` never read `:maxSamples`, so both runs
//! built the same default grid and the difference between the two numbers was
//! scheduler noise (KEV-76). The option is honoured now. Until someone runs
//! this and reads the two timings, the comment on `_maxSamples` in `Climbs.mc`
//! says the conclusion is unproven, and it is.
//!
//! Deliberately no assertion: this one is here to produce a number, and there
//! is no measured baseline yet to guard against.
(:test)
function perf_climbGridSizeDominates(logger as Test.Logger) as Boolean {
    // Isolates the climb profile from the geometry work.
    var coords = _bigRoute(1135);

    var a = new Core.RideState(false);
    var t0 = System.getTimer();
    a.loadRouteWithElevation(coords, { :decimate => false, :maxSamples => 400 });
    var small = System.getTimer() - t0;

    var b = new Core.RideState(false);
    var t1 = System.getTimer();
    b.loadRouteWithElevation(coords, { :decimate => false, :maxSamples => 4000 });
    var large = System.getTimer() - t1;

    logger.debug("climb grid 400: " + small + " ms   grid 4000: " + large + " ms");
    return true;
}
