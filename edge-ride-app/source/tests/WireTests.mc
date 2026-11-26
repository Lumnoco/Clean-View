import Toybox.Lang;
import Toybox.Test;

//! Wire-format tests for the device end of the route download.
//!
//! Note: Test.assertEqual* takes Lang.Object, so null is not a valid argument.
//! Assert nullness with Test.assert(x == null).
//!
//! `RouteClient.decodeInto` is the single point where a wire-format mismatch
//! corrupts every coordinate in a route, silently. The proxy's encoder and this
//! decoder were previously verified only independently, so a byte-order or
//! offset regression on either side passed both suites.
//!
//! WIRE_FIXTURE_B64 below is the fix. It is the *same literal string* as
//! WIRE_FIXTURE_B64 in route-proxy/test/encode.test.ts: the proxy asserts that
//! encoding the three fixture points produces it, and this file asserts that it
//! decodes back to those same three points. Changing the format on one side
//! without the other is exactly the bug this pair exists to catch, so the two
//! constants must be edited together or not at all.
//!
//! See docs/wire-format.md: big-endian, 10 bytes per point, int32 lat x 1e7,
//! int32 lon x 1e7, int16 elevation in metres.

//! Three points chosen to exercise every sign and both hemispheres:
//!
//!   38.85391,  -94.7963,   312 m   -- northern, western, positive elevation
//!  -33.8688,   151.2093,    -5 m   -- southern, eastern, negative elevation
//!   45.0001,  -122.6784,  1000 m   -- the value from docs/core-api.md that a
//!                                     32-bit Float stores as 45.000099182
const WIRE_FIXTURE_B64 = "Fyii3Md/O4gBOOvQCABaILVI//sa0nhotuDDAAPo";

//! Tight enough that a Float-based decode cannot pass: 32-bit degrees are only
//! good to about 4e-6 at these latitudes, which is the ~0.1 m quantisation that
//! measured an 11 m segment 0.8% short.
const _WIRE_EPS = 0.000000001d;

function _near(actual as Numeric, expected as Numeric, eps as Numeric) as Boolean {
    return (actual.toDouble() - expected.toDouble()).abs() < eps.toDouble();
}

//! Captures whatever RouteClient hands back.
class WireCapture extends RouteListener {
    public var coords as Array<Numeric> or Null = null;
    public var name as String or Null = null;
    public var error as String or Null = null;

    public function initialize() {
        RouteListener.initialize();
    }

    public function onRouteLoaded(n as String, c as Array<Numeric>, cues as Array) as Void {
        name = n;
        coords = c;
    }

    public function onRouteError(message as String) as Void {
        error = message;
    }
}

//! Drive a RouteClient through the real download path with no network.
//!
//! `load()` is the only way to install a listener, so it is called for that and
//! its web request is left to fail on its own: the discard port never answers,
//! and by the time the error callback runs the listener has been cleared, so it
//! returns without touching anything. The responses below are then delivered by
//! hand, which is the whole point -- the bytes under test are ours, not a
//! server's.
function _wireClient(listener as WireCapture, chunks as Number) as RouteClient {
    var client = new RouteClient("http://127.0.0.1:9", "test-token");
    // A fake store, so these tests do not write a route into the simulator's
    // Application.Storage on their way past. See CacheTests.
    client.setCache(new RouteCache(new FakeStore()));
    client.load(1, listener);
    client.onMeta(200, { "chunks" => chunks, "name" => "Fixture", "cues" => [] });
    return client;
}

(:test)
function wire_fixtureDecodesToTheEncodedCoordinates(logger as Test.Logger) as Boolean {
    var cap = new WireCapture();
    var client = _wireClient(cap, 1);
    client.onChunk(200, WIRE_FIXTURE_B64);

    Test.assert(cap.error == null);
    var coords = cap.coords;
    Test.assert(coords != null);

    var c = coords as Array<Numeric>;
    Test.assertEqualMessage(c.size(), 9, "three points, interleaved lat/lon/ele");

    Test.assertMessage(_near(c[0], 38.85391d, _WIRE_EPS), "point 0 latitude");
    Test.assertMessage(_near(c[1], -94.7963d, _WIRE_EPS), "point 0 longitude");
    Test.assertMessage(_near(c[2], 312.0, 0.001), "point 0 elevation");

    Test.assertMessage(_near(c[3], -33.8688d, _WIRE_EPS), "point 1 latitude, southern");
    Test.assertMessage(_near(c[4], 151.2093d, _WIRE_EPS), "point 1 longitude, eastern");
    Test.assertMessage(_near(c[5], -5.0, 0.001), "point 1 elevation, below sea level");

    Test.assertMessage(_near(c[6], 45.0001d, _WIRE_EPS), "point 2 latitude");
    Test.assertMessage(_near(c[7], -122.6784d, _WIRE_EPS), "point 2 longitude");
    Test.assertMessage(_near(c[8], 1000.0, 0.001), "point 2 elevation");
    return true;
}

(:test)
function wire_coordinatesAreDouble(logger as Test.Logger) as Boolean {
    // Not a style point. Monkey C's Float is 32-bit and quantises degrees to
    // about 0.1 m, which feeds straight into route length and arrival time.
    var cap = new WireCapture();
    var client = _wireClient(cap, 1);
    client.onChunk(200, WIRE_FIXTURE_B64);

    var c = cap.coords as Array<Numeric>;
    Test.assertMessage(c[0] instanceof Lang.Double, "latitude is a Double");
    Test.assertMessage(c[1] instanceof Lang.Double, "longitude is a Double");
    return true;
}

(:test)
function wire_latitudeAndLongitudeAreNotSwapped(logger as Test.Logger) as Boolean {
    // The cheapest catastrophic regression: reading the offsets the other way
    // round still decodes cleanly and puts the whole route in the wrong place.
    var cap = new WireCapture();
    var client = _wireClient(cap, 1);
    client.onChunk(200, WIRE_FIXTURE_B64);

    var c = cap.coords as Array<Numeric>;
    Test.assertMessage(c[0].toDouble() > 0.0d, "first value is the northern latitude");
    Test.assertMessage(c[1].toDouble() < 0.0d, "second is the western longitude");
    Test.assertMessage(c[1].toDouble() < -90.0d,
                       "and it is out of latitude range, so it cannot be one");
    return true;
}

(:test)
function wire_chunksAssembleInOrder(logger as Test.Logger) as Boolean {
    // Two chunks of the same fixture: the second must append, not replace, and
    // the listener must not fire until the last one has arrived.
    var cap = new WireCapture();
    var client = _wireClient(cap, 2);

    client.onChunk(200, WIRE_FIXTURE_B64);
    Test.assert(cap.coords == null);

    client.onChunk(200, WIRE_FIXTURE_B64);
    var c = cap.coords as Array<Numeric>;
    Test.assertEqualMessage(c.size(), 18, "six points across two chunks");
    Test.assertMessage(_near(c[9], 38.85391d, _WIRE_EPS),
                       "the second chunk starts where the first began");
    Test.assertEqualMessage(cap.name, "Fixture", "name carried from the manifest");
    return true;
}

(:test)
function wire_rejectsATruncatedChunk(logger as Test.Logger) as Boolean {
    // Four bytes is not a whole point. Reporting an error beats loading a route
    // that is quietly missing its tail.
    var cap = new WireCapture();
    var client = _wireClient(cap, 1);
    client.onChunk(200, "AAAAAA==");

    Test.assert(cap.coords == null);
    Test.assert(cap.error != null);
    return true;
}

(:test)
function wire_rejectsRubbishInsteadOfCrashing(logger as Test.Logger) as Boolean {
    // A proxy that starts returning an error page must fail the load, not take
    // the ride down mid-descent.
    var cap = new WireCapture();
    var client = _wireClient(cap, 1);
    client.onChunk(200, "<html>404</html>");

    Test.assert(cap.coords == null);
    Test.assert(cap.error != null);
    return true;
}
