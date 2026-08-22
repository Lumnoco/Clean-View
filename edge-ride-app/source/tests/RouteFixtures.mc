import Toybox.Lang;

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
