import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Test;

//! Cost of building a route, and of tracking the rider along it, measured.
//!
//! The device killed the app with "Watchdog Tripped Error - Code Executed Too
//! Long" while loading a 102 km route. The whole build has to fit in one
//! callback, so its cost is a correctness constraint, not a nicety. The
//! simulator does not enforce the watchdog, but relative timings here show
//! where the budget actually goes.
//!
//! Route build is a once-per-ride cost and had all the attention. `locate()`
//! is a once-per-second cost, which is worse: a build that overruns kills the
//! app at the moment a rider is standing still with a phone in hand, while an
//! update that overruns kills it somewhere on the road (KEV-67).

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

//! The same geometry with the elevation stripped, for the tracking tests.
//! `locate()` never touches the climb profile, and building one would only put
//! noise in the setup.
function _bigRouteFlat(n as Number) as Array<Double> {
    var triples = _bigRoute(n);
    var out = [] as Array<Double>;
    for (var i = 0; i < n; i += 1) {
        out.add((triples[i * 3] as Numeric).toDouble());
        out.add((triples[i * 3 + 1] as Numeric).toDouble());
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

//! What tracking the rider costs once they leave the route (KEV-67).
//!
//! `locate()` searches a window of segments either side of the last match. Once
//! the rider is further from the route than `_rescanThreshold`, that local
//! search fails its own sanity check and the whole route is scanned instead --
//! and because the full-scan result is also far away, nothing improves and the
//! next tick does exactly the same thing. A full scan every second, for as long
//! as the excursion lasts, which on a 100 km route is about 1134 segments.
//!
//! The on-course timing is logged beside it because a ratio is easier to read
//! than a bare number: the local search is the cost the design assumed, and the
//! off-course figure is what actually runs when a rider misses a turn.
(:test)
function perf_locateWhileOffCourse(logger as Test.Logger) as Boolean {
    // A real 100 km route at the density the proxy delivers, taken as given:
    // the proxy has already simplified, so the app does not decimate again.
    var r = new Core.Route({ :decimate => false });
    r.loadFlat(_bigRouteFlat(1135));
    Test.assertMessage(r.pointCount() > 1000,
        "fixture must stay dense, got " + r.pointCount() + " points");

    var lat = r.latAt(500);
    var lonOn = r.lonAt(500);
    // About 0.0067 deg of longitude near 47.7 N, which is roughly 500 m east:
    // a wrong turn, not a GPS wobble.
    var lonOff = lonOn + 0.0067d;

    // On the line. The local search wins every time and never falls back.
    r.locate(lat, lonOn);
    var t0 = System.getTimer();
    for (var i = 0; i < 100; i += 1) {
        r.locate(lat, lonOn);
    }
    var onMs = System.getTimer() - t0;

    r.locate(lat, lonOff);
    var offDist = r.distanceToRoute();
    Test.assertMessage(
        offDist != null && (offDist as Float) > 150.0,
        "the fixture has to be far enough out to force the rescan, got " + offDist
    );

    var t1 = System.getTimer();
    for (var i = 0; i < 100; i += 1) {
        r.locate(lat, lonOff);
    }
    var offMs = System.getTimer() - t1;

    var perCall = offMs / 100.0;
    var onPerCall = onMs / 100.0;
    logger.debug("locate " + r.pointCount() + " points: on course "
                 + (onMs / 100.0) + " ms/call, off course by " + offDist
                 + " m " + perCall + " ms/call");

    // Regression guard in the spirit of the 1000 ms route-build ceiling:
    // deliberately loose, there to catch a return to pathological behaviour
    // rather than to pin a number. This runs inside the 1 Hz timer callback,
    // in the same second the map is rasterising tiles, and the watchdog has
    // already killed this app once. 50 ms is a twentieth of the tick for a
    // nearest-point search over a thousand short segments.
    Test.assertMessage(perCall < 50.0,
        "locate() off course took " + perCall + " ms/call — too slow to run every second");

    // The tighter guard the cadence fix earns (KEV-67), expressed as a ratio
    // rather than a number of milliseconds.
    //
    // An absolute 15 ms guard was tried first and was flaky within the hour:
    // the same code measured 5.7 ms/call on a quiet host and 15.6 on a busy
    // one. Both figures are the host's mood, not the algorithm's. On-course
    // and off-course are measured in the same run on the same machine, so
    // their *ratio* is the part that means something. Off course now scans the
    // whole route once every `_rescanPeriod` updates instead of every one, so
    // the average tick is the local search plus a tenth of a full scan --
    // comfortably inside 4x the local search, and nowhere near the 10x that
    // scanning every tick would cost.
    Test.assertMessage(perCall < onPerCall * 4.0 + 2.0,
        "locate() off course took " + perCall + " ms/call against " + onPerCall
        + " on course — the fallback looks like it is running every tick again, "
        + "not on its rescan cadence");

    // The on-course case had no assertion at all, only a log line -- and it is
    // the one that runs 3599 seconds out of every 3600. Off course is the
    // expensive path but the rare one; a regression in the *local* search would
    // have slipped past this test entirely (KEV-75).
    Test.assertMessage(onPerCall <= perCall + 1.0,
        "on course must not cost more than off course: the local search exists "
        + "to avoid the full scan, so " + onPerCall + " vs " + perCall
        + " ms/call means it is not being used");
    Test.assertMessage(onPerCall < 20.0,
        "locate() on course took " + onPerCall + " ms/call — this runs every "
        + "second of every ride");
    return true;
}
