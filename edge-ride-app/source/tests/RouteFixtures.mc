import Toybox.Lang;
import Toybox.Math;

//! Synthetic routes for the core tests.
//!
//! Synthetic rather than a recorded GPX because the tests assert on exact
//! geometry -- a straight run must decimate to two points, a corner must
//! survive -- and real GPS noise makes those assertions meaningless. The
//! RideWithGPS ingestion path is a separate task and will need its own fixtures.
//!
//! All fixtures sit near 45 N, where one degree of latitude is about 111,195 m
//! and 0.0001 deg is about 11.1 m. Note that Monkey C does not allow `private`
//! on module-level functions, so these are unavoidably public.

const FIX_LAT0 = 45.0d;
const FIX_LON0 = -93.0d;

//! Metres per 0.0001 degree of latitude at the fixture origin, for assertions.
const FIX_STEP_M = 11.119;

//! A dead-straight run of `n` points heading due north, spaced 0.0001 deg apart.
//! Every interior point is exactly collinear, so Douglas-Peucker at any positive
//! tolerance must reduce it to the two endpoints.
function fixtureStraight(n as Number) as Array<Double> {
    var out = [] as Array<Double>;
    for (var i = 0; i < n; i++) {
        out.add(FIX_LAT0 + i * 0.0001d);
        out.add(FIX_LON0);
    }
    return out;
}

//! A right-angle: north for `n` points, then east for `n` points. The corner
//! carries all the shape, so decimation must keep it.
function fixtureCorner(n as Number) as Array<Double> {
    var out = [] as Array<Double>;
    for (var i = 0; i < n; i++) {
        out.add(FIX_LAT0 + i * 0.0001d);
        out.add(FIX_LON0);
    }
    var cornerLat = FIX_LAT0 + (n - 1) * 0.0001d;
    for (var i = 1; i < n; i++) {
        out.add(cornerLat);
        out.add(FIX_LON0 + i * 0.0001d);
    }
    return out;
}

//! A northward run with a lateral zigzag of `amplitudeDeg` on alternate points.
//! Used to check that the decimation tolerance actually decides what survives.
function fixtureZigzag(n as Number, amplitudeDeg as Double) as Array<Double> {
    var out = [] as Array<Double>;
    for (var i = 0; i < n; i++) {
        var off = (i % 2 == 0) ? 0.0d : amplitudeDeg;
        out.add(FIX_LAT0 + i * 0.0001d);
        out.add(FIX_LON0 + off);
    }
    return out;
}

// -- elevation fixtures (KEV-36) ----------------------------------------------
//
// The routes below are all the same dead-straight northward line; only the
// altitude varies, because climb detection is a function of the profile alone.
//
// Every profile carries synthetic noise. That is the whole point: a clean
// analytic profile makes segmentation look easy and hides the failure that
// actually matters -- rolling ground shattering into a dozen "climbs". The
// noise is a fixed sum of incommensurable sines rather than a random draw, so
// it is realistic in shape (about +/- 1.5 m, the order of barometric jitter)
// and identical on every run.

//! Deterministic pseudo-noise in metres for sample `i`.
function fixtureEleNoise(i as Number) as Float {
    var x = i.toFloat();
    return (0.9 * Math.sin(x * 2.399)
          + 0.6 * Math.sin(x * 1.117)
          + 0.4 * Math.sin(x * 0.53)).toFloat();
}

//! Wrap a profile into the flat [lat, lon, ele, ...] triples that
//! `loadFlatWithElevation` takes, on a straight line north from the origin.
function fixtureRouteWithProfile(eles as Array<Float>) as Array<Numeric> {
    var out = [] as Array<Numeric>;
    for (var i = 0; i < eles.size(); i++) {
        out.add(FIX_LAT0 + i * 0.0001d);
        out.add(FIX_LON0);
        out.add(eles[i]);
    }
    return out;
}

//! Level ground at 100 m, plus noise. Must yield no climbs at all.
function fixtureEleFlat(n as Number) as Array<Float> {
    var out = [] as Array<Float>;
    for (var i = 0; i < n; i++) {
        out.add((100.0 + fixtureEleNoise(i)).toFloat());
    }
    return out;
}

//! One unambiguous climb: 1 km flat, 2 km at 6 %, 1 km flat.
//! 361 points at 11.119 m is just over 4 km.
function fixtureEleSingleClimb() as Array<Float> {
    var out = [] as Array<Float>;
    for (var i = 0; i < 361; i++) {
        var d = i * FIX_STEP_M;
        var e = 100.0;
        if (d >= 1000.0 && d < 3000.0) {
            e = 100.0 + (d - 1000.0) * 0.06;
        } else if (d >= 3000.0) {
            e = 220.0;
        }
        out.add((e + fixtureEleNoise(i)).toFloat());
    }
    return out;
}

//! Six kilometres of rolling road: two superposed swells, no net gain. Each
//! rise is a real rise -- this is not flat ground -- but none of them is a
//! climb, and a naive threshold turns this into a dozen of them.
function fixtureEleRolling() as Array<Float> {
    var out = [] as Array<Float>;
    for (var i = 0; i < 540; i++) {
        var d = i * FIX_STEP_M;
        var e = 100.0
            + 6.0 * Math.sin(6.283185307d * d / 600.0)
            + 4.0 * Math.sin(6.283185307d * d / 230.0);
        out.add((e + fixtureEleNoise(i)).toFloat());
    }
    return out;
}

//! Bigger rollers: 400 m rises of about 29 m at 7 %, eight of them. Each one
//! passes a length-and-gradient test on its own; only the difficulty score
//! rejects them. Without this fixture the score threshold looks unmotivated.
function fixtureEleBigRollers() as Array<Float> {
    var out = [] as Array<Float>;
    for (var i = 0; i < 720; i++) {
        var d = i * FIX_STEP_M;
        var e = 100.0
            + 12.0 * Math.sin(6.283185307d * d / 800.0)
            + 5.0 * Math.sin(6.283185307d * d / 300.0);
        out.add((e + fixtureEleNoise(i)).toFloat());
    }
    return out;
}

//! A two-step climb: 800 m at 6 %, a 60 m false flat, then 800 m at 6 % again.
//! One climb, not two.
function fixtureEleFalseFlat() as Array<Float> {
    var out = [] as Array<Float>;
    for (var i = 0; i < 250; i++) {
        var d = i * FIX_STEP_M;
        var e;
        if (d < 300.0) {
            e = 100.0;
        } else if (d < 1100.0) {
            e = 100.0 + (d - 300.0) * 0.06;
        } else if (d < 1160.0) {
            e = 148.0;
        } else if (d < 1960.0) {
            e = 148.0 + (d - 1160.0) * 0.06;
        } else {
            e = 196.0;
        }
        out.add((e + fixtureEleNoise(i)).toFloat());
    }
    return out;
}

//! A route that begins on a climb: 1.5 km at 7 % from the first metre, then
//! level. The start of the route is where a windowed or lagging profile is
//! most likely to be wrong.
function fixtureEleStartsOnClimb() as Array<Float> {
    var out = [] as Array<Float>;
    for (var i = 0; i < 250; i++) {
        var d = i * FIX_STEP_M;
        var e = (d < 1500.0) ? 100.0 + d * 0.07 : 205.0;
        out.add((e + fixtureEleNoise(i)).toFloat());
    }
    return out;
}

//! A route that ends mid-climb: 1 km level, then 7 % to the finish line.
function fixtureEleEndsOnClimb() as Array<Float> {
    var out = [] as Array<Float>;
    for (var i = 0; i < 250; i++) {
        var d = i * FIX_STEP_M;
        var e = (d < 1000.0) ? 100.0 : 100.0 + (d - 1000.0) * 0.07;
        out.add((e + fixtureEleNoise(i)).toFloat());
    }
    return out;
}

//! Latitude of vertex `i` of a straight fixture.
function fixtureLatAt(i as Number) as Double {
    return FIX_LAT0 + i * 0.0001d;
}

//! True when `actual` is within `tol` of `expected`. Float comparison in tests
//! should always be a tolerance, never equality.
function approx(actual as Numeric or Null, expected as Numeric, tol as Numeric) as Boolean {
    if (actual == null) { return false; }
    var d = actual.toDouble() - expected.toDouble();
    if (d < 0) { d = -d; }
    return d <= tol.toDouble();
}

//! An out-and-back: north for `n` points, then back down the same line with a
//! small lateral offset so the two legs are distinct points rather than exact
//! duplicates. The finish sits one offset-width from the start.
//!
//! This is the geometry a nearest-point search cannot resolve on its own -- the
//! start and finish vertices are metres apart, and the opposing leg is nearer
//! than the leg you are on for a stretch either side of the turnaround.
//! `offsetDeg` of 0.00002 is about 1.6 m at the fixture latitude, which is well
//! inside GPS noise.
function fixtureOutAndBack(n as Number, offsetDeg as Double) as Array<Double> {
    var out = [] as Array<Double>;
    for (var i = 0; i < n; i++) {
        out.add(FIX_LAT0 + i * 0.0001d);
        out.add(FIX_LON0);
    }
    for (var i = n - 1; i >= 0; i--) {
        out.add(FIX_LAT0 + i * 0.0001d);
        out.add(FIX_LON0 + offsetDeg);
    }
    return out;
}
