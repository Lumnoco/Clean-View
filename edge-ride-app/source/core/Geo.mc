import Toybox.Lang;
import Toybox.Math;

//! Geodesic helpers for core ride logic.
//!
//! No Graphics, no WatchUi -- this is pure maths over latitude/longitude in
//! degrees, returning SI units (metres, degrees).
//!
//! Over the span of a single ride an equirectangular projection about a fixed
//! reference latitude is accurate to well under a metre, and it turns every
//! segment calculation into flat 2D algebra. That matters: off-course detection
//! runs a nearest-segment search at 1 Hz on a device, so the inner loop has to
//! be cheap. Haversine per segment would not be.
//!
//! **Coordinates are `Double`, and that is not optional.** Monkey C's `Float`
//! is 32-bit: at latitude 45, `45.0001` stores as `45.000099182`, an error of
//! about 0.09 m. That is survivable as an absolute position but ruinous as a
//! difference -- an 11 m step between adjacent route points came out ~0.8 %
//! short in testing, and that error accumulates straight into route length and
//! the arrival estimate. Distances and bearings are returned as `Float`, which
//! is fine: they are small magnitudes where 32 bits still resolves centimetres.
//!
//! Note: Monkey C does not allow `private` on module-level functions, so these
//! are all public by necessity. Treat anything prefixed `geo` as core-internal.
module Core {

    //! Mean Earth radius, metres (IUGG).
    const EARTH_RADIUS_M = 6371008.8d;

    const DEG_TO_RAD = 0.017453292519943295d;
    const RAD_TO_DEG = 57.29577951308232d;

    //! Metres north per degree of latitude. Constant enough for our purposes.
    function geoMetresPerDegLat() as Double {
        return EARTH_RADIUS_M * DEG_TO_RAD;
    }

    //! Metres east per degree of longitude at the given latitude.
    function geoMetresPerDegLon(refLatDeg as Double) as Double {
        return EARTH_RADIUS_M * DEG_TO_RAD * Math.cos(refLatDeg * DEG_TO_RAD);
    }

    //! Great-circle-ish distance in metres between two lat/lon pairs, using the
    //! local flat projection about their midpoint.
    function geoDistance(lat1 as Double, lon1 as Double, lat2 as Double, lon2 as Double) as Float {
        var mLat = geoMetresPerDegLat();
        var mLon = geoMetresPerDegLon((lat1 + lat2) / 2.0);
        var dy = (lat2 - lat1) * mLat;
        var dx = (lon2 - lon1) * mLon;
        return Math.sqrt(dx * dx + dy * dy).toFloat();
    }

    //! Compass bearing in degrees (0 = north, clockwise) from point 1 to 2.
    //! Returns 0.0 for coincident points rather than throwing.
    function geoBearing(lat1 as Double, lon1 as Double, lat2 as Double, lon2 as Double) as Float {
        var mLat = geoMetresPerDegLat();
        var mLon = geoMetresPerDegLon((lat1 + lat2) / 2.0);
        var dy = (lat2 - lat1) * mLat;
        var dx = (lon2 - lon1) * mLon;
        if (dx == 0.0 && dy == 0.0) {
            return 0.0;
        }
        var deg = Math.atan2(dx, dy) * RAD_TO_DEG;
        return geoNormaliseBearing(deg);
    }

    //! Fold a bearing into [0, 360).
    function geoNormaliseBearing(deg as Numeric) as Float {
        var d = deg.toFloat();
        while (d < 0.0) { d += 360.0; }
        while (d >= 360.0) { d -= 360.0; }
        return d;
    }

    //! Perpendicular distance in metres from a point to the *segment* AB.
    //!
    //! Clamped to the segment, so a point beyond an endpoint measures to that
    //! endpoint rather than to the infinite line. A degenerate segment
    //! (A == B) measures to the point.
    function geoPointToSegment(
        latP as Double, lonP as Double,
        latA as Double, lonA as Double,
        latB as Double, lonB as Double,
        refLat as Double
    ) as Float {
        var t = geoSegmentProjection(latP, lonP, latA, lonA, latB, lonB, refLat);
        var latC = latA + (latB - latA) * t;
        var lonC = lonA + (lonB - lonA) * t;
        return geoDistance(latP, lonP, latC, lonC);
    }

    //! Where along AB the closest point to P lies, as a fraction in [0, 1].
    //! Returns 0.0 for a degenerate segment.
    function geoSegmentProjection(
        latP as Double, lonP as Double,
        latA as Double, lonA as Double,
        latB as Double, lonB as Double,
        refLat as Double
    ) as Double {
        var mLat = geoMetresPerDegLat();
        var mLon = geoMetresPerDegLon(refLat);

        var ax = lonA * mLon;
        var ay = latA * mLat;
        var bx = lonB * mLon;
        var by = latB * mLat;
        var px = lonP * mLon;
        var py = latP * mLat;

        var vx = bx - ax;
        var vy = by - ay;
        var len2 = vx * vx + vy * vy;
        if (len2 <= 0.0) {
            return 0.0d;
        }
        var t = ((px - ax) * vx + (py - ay) * vy) / len2;
        if (t < 0.0) { t = 0.0d; }
        if (t > 1.0) { t = 1.0d; }
        return t.toDouble();
    }

    //! Perpendicular distance from P to the *infinite line* through AB, used by
    //! Douglas-Peucker. Douglas-Peucker wants the line, not the segment: the
    //! endpoints are already kept, so clamping would understate the error of a
    //! point that overshoots them.
    function geoPointToLine(
        latP as Double, lonP as Double,
        latA as Double, lonA as Double,
        latB as Double, lonB as Double,
        refLat as Double
    ) as Float {
        var mLat = geoMetresPerDegLat();
        var mLon = geoMetresPerDegLon(refLat);

        var ax = lonA * mLon;
        var ay = latA * mLat;
        var bx = lonB * mLon;
        var by = latB * mLat;
        var px = lonP * mLon;
        var py = latP * mLat;

        var vx = bx - ax;
        var vy = by - ay;
        var len2 = vx * vx + vy * vy;
        if (len2 <= 0.0) {
            var dx0 = px - ax;
            var dy0 = py - ay;
            return Math.sqrt(dx0 * dx0 + dy0 * dy0).toFloat();
        }
        // |cross product| / |v| is the perpendicular distance.
        var cross = (px - ax) * vy - (py - ay) * vx;
        if (cross < 0.0) { cross = -cross; }
        return (cross / Math.sqrt(len2)).toFloat();
    }
}
