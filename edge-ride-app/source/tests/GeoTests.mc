import Toybox.Lang;
import Toybox.Test;

//! Tests for the geodesic helpers in source/core/Geo.mc.

(:test)
function geo_distanceAlongLatitude(logger as Test.Logger) as Boolean {
    // 0.0001 deg of latitude is ~11.12 m anywhere.
    var d = Core.geoDistance(FIX_LAT0, FIX_LON0, FIX_LAT0 + 0.0001, FIX_LON0);
    logger.debug("0.0001 deg lat = " + d + " m");
    Test.assertMessage(approx(d, FIX_STEP_M, 0.05), "expected ~11.12 m, got " + d);
    return true;
}

(:test)
function geo_distanceIsZeroForSamePoint(logger as Test.Logger) as Boolean {
    Test.assertMessage(
        approx(Core.geoDistance(FIX_LAT0, FIX_LON0, FIX_LAT0, FIX_LON0), 0.0, 0.0001),
        "a point must be zero metres from itself"
    );
    return true;
}

(:test)
function geo_bearingCardinals(logger as Test.Logger) as Boolean {
    var north = Core.geoBearing(FIX_LAT0, FIX_LON0, FIX_LAT0 + 0.001, FIX_LON0);
    var east = Core.geoBearing(FIX_LAT0, FIX_LON0, FIX_LAT0, FIX_LON0 + 0.001);
    var south = Core.geoBearing(FIX_LAT0, FIX_LON0, FIX_LAT0 - 0.001, FIX_LON0);
    var west = Core.geoBearing(FIX_LAT0, FIX_LON0, FIX_LAT0, FIX_LON0 - 0.001);
    logger.debug("N=" + north + " E=" + east + " S=" + south + " W=" + west);
    Test.assertMessage(approx(north, 0.0, 0.5), "north should be ~0, got " + north);
    Test.assertMessage(approx(east, 90.0, 0.5), "east should be ~90, got " + east);
    Test.assertMessage(approx(south, 180.0, 0.5), "south should be ~180, got " + south);
    Test.assertMessage(approx(west, 270.0, 0.5), "west should be ~270, got " + west);
    return true;
}

(:test)
function geo_bearingIsNormalisedAndSafe(logger as Test.Logger) as Boolean {
    // Coincident points must not throw; any bearing is meaningless, so 0 is fine.
    var b = Core.geoBearing(FIX_LAT0, FIX_LON0, FIX_LAT0, FIX_LON0);
    Test.assertMessage(b >= 0.0 && b < 360.0, "bearing must be in [0,360), got " + b);
    Test.assertEqualMessage(Core.geoNormaliseBearing(-90.0), 270.0, "-90 should fold to 270");
    Test.assertEqualMessage(Core.geoNormaliseBearing(450.0), 90.0, "450 should fold to 90");
    return true;
}

//! Edge case named in KEV-35: a point exactly on the line.
(:test)
function geo_pointExactlyOnSegmentIsZero(logger as Test.Logger) as Boolean {
    var latA = FIX_LAT0;
    var latB = FIX_LAT0 + 0.001;
    var mid = (latA + latB) / 2.0;
    var d = Core.geoPointToSegment(mid, FIX_LON0, latA, FIX_LON0, latB, FIX_LON0, FIX_LAT0);
    logger.debug("on-line distance = " + d);
    Test.assertMessage(approx(d, 0.0, 0.01), "a point on the line must measure ~0, got " + d);

    // And exactly at an endpoint.
    var dEnd = Core.geoPointToSegment(latB, FIX_LON0, latA, FIX_LON0, latB, FIX_LON0, FIX_LAT0);
    Test.assertMessage(approx(dEnd, 0.0, 0.01), "a point at an endpoint must measure ~0");
    return true;
}

//! Edge case named in KEV-35: a point beyond a segment endpoint. It must
//! measure to the endpoint, not to the infinite line -- otherwise standing a
//! kilometre past the end of a road would read as on-course.
(:test)
function geo_pointBeyondEndpointClampsToEndpoint(logger as Test.Logger) as Boolean {
    var latA = FIX_LAT0;
    var latB = FIX_LAT0 + 0.001;         // segment runs north
    var latP = FIX_LAT0 + 0.002;         // 0.001 deg (~111 m) past B

    var seg = Core.geoPointToSegment(latP, FIX_LON0, latA, FIX_LON0, latB, FIX_LON0, FIX_LAT0);
    var line = Core.geoPointToLine(latP, FIX_LON0, latA, FIX_LON0, latB, FIX_LON0, FIX_LAT0);
    logger.debug("beyond endpoint: segment=" + seg + " line=" + line);

    Test.assertMessage(approx(seg, 111.19, 0.5), "should measure to the endpoint, got " + seg);
    Test.assertMessage(approx(line, 0.0, 0.01), "the infinite line still passes through it");

    var t = Core.geoSegmentProjection(latP, FIX_LON0, latA, FIX_LON0, latB, FIX_LON0, FIX_LAT0);
    Test.assertMessage(approx(t, 1.0, 0.0001), "projection must clamp to 1.0, got " + t);

    // Symmetric case: before the start.
    var before = Core.geoSegmentProjection(
        FIX_LAT0 - 0.001, FIX_LON0, latA, FIX_LON0, latB, FIX_LON0, FIX_LAT0
    );
    Test.assertMessage(approx(before, 0.0, 0.0001), "projection must clamp to 0.0");
    return true;
}

(:test)
function geo_degenerateSegmentDoesNotThrow(logger as Test.Logger) as Boolean {
    // A zero-length segment appears whenever a route holds a duplicate point.
    var d = Core.geoPointToSegment(
        FIX_LAT0 + 0.001, FIX_LON0, FIX_LAT0, FIX_LON0, FIX_LAT0, FIX_LON0, FIX_LAT0
    );
    Test.assertMessage(approx(d, 111.19, 0.5), "should measure to the point, got " + d);
    var t = Core.geoSegmentProjection(
        FIX_LAT0 + 0.001, FIX_LON0, FIX_LAT0, FIX_LON0, FIX_LAT0, FIX_LON0, FIX_LAT0
    );
    // Compared with a tolerance, not assertEqual: the projection is a Double
    // and assertEqual does not consider 0.0d equal to a Float 0.0.
    Test.assertMessage(approx(t, 0.0, 0.0001), "degenerate projection should be 0.0, got " + t);
    return true;
}

(:test)
function geo_perpendicularDistanceIsLateral(logger as Test.Logger) as Boolean {
    // 0.001 deg of longitude at 45 N is ~78.6 m (111.32 * cos 45).
    var d = Core.geoPointToSegment(
        FIX_LAT0 + 0.0005, FIX_LON0 + 0.001,
        FIX_LAT0, FIX_LON0, FIX_LAT0 + 0.001, FIX_LON0,
        FIX_LAT0
    );
    logger.debug("lateral offset = " + d);
    Test.assertMessage(approx(d, 78.6, 0.5), "expected ~78.6 m, got " + d);
    return true;
}
