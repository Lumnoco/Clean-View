import Toybox.Lang;
import Toybox.Test;

//! Retry behaviour for the route download (KEV-69).
//!
//! The case these exist for: a rider at a trailhead on a phone-tethered link,
//! part-way through a multi-chunk download, when the phone connection drops for
//! a second. Before this, that discarded every chunk already fetched and put an
//! error on the pill; the only recovery was the picker, which restarted from
//! chunk 0.
//!
//! Every test here runs against FakeTransport, so no socket is opened and no
//! Timer is started. That is what makes the *terminal* failure testable at all:
//! with a real Timer, giving up only happens after several seconds of wall
//! clock, and a unit test cannot wait. Retrying without being able to test the
//! giving-up path would trade one bug for a worse one, in a file that can lose
//! a rider's route.
//!
//! Note: Test.assertEqual* takes Lang.Object, so null is not a valid argument.
//! Assert nullness with Test.assert(x == null).

//! Records every callback, including the retries the rider would see.
class RetryCapture extends RouteListener {
    public var coords as Array<Numeric> or Null = null;
    public var name as String or Null = null;
    public var error as String or Null = null;
    public var retries as Number = 0;
    public var lastRetryChunk as Number = -99;
    public var lastRetryAttempt as Number = 0;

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

    public function onRouteRetry(chunk as Number, attempt as Number) as Void {
        retries += 1;
        lastRetryChunk = chunk;
        lastRetryAttempt = attempt;
    }

    public var proxyTotal as Float or Null = null;

    public function onRouteTotal(metres as Float) as Void {
        proxyTotal = metres;
    }
}

//! The network and the clock, made inspectable and made to stand still.
//!
//! `get` records the URL and answers nothing -- every response in this file is
//! delivered by hand, which is the point: the codes and bytes under test are
//! ours, not a server's. `after` records the scheduled callback instead of
//! starting a Timer, so `fireRetry()` is this file's substitute for time
//! passing.
class FakeTransport extends RouteTransport {
    public var urls as Array<String> = [] as Array<String>;
    public var delays as Array<Number> = [] as Array<Number>;
    public var cancels as Number = 0;

    private var _pending as Method or Null = null;

    public function initialize() {
        RouteTransport.initialize();
    }

    public function get(url as String, options as Dictionary, callback as Method) as Void {
        urls.add(url);
    }

    public function after(delayMs as Number, callback as Method) as Void {
        delays.add(delayMs);
        _pending = callback;
    }

    public function cancel() as Void {
        cancels += 1;
        _pending = null;
    }

    public function lastUrl() as String {
        return (urls.size() == 0) ? "" : urls[urls.size() - 1];
    }

    //! Run whatever was scheduled. This file's substitute for time passing.
    public function fireTimer() as Void {
        var cb = _pending;
        _pending = null;
        if (cb != null) { cb.invoke(); }
    }

    //! Stand in for the backoff elapsing. Named for the retry because that is
    //! what it means here; CacheTests uses fireTimer for the same mechanism
    //! stepping a cached load.
    public function fireRetry() as Void {
        fireTimer();
    }
}

//! A client wired to a FakeTransport, with the manifest already delivered.
function _retryClient(listener as RetryCapture, fake as FakeTransport,
                      chunks as Number) as RouteClient {
    var client = new RouteClient("http://proxy.test", "test-token");
    client.setTransport(fake);
    // A fake store as well as a fake network: a successful download now writes
    // itself to Application.Storage, and a test suite must not leave a route on
    // the simulator's disk for the next run to trip over.
    client.setCache(new RouteCache(new FakeStore()));
    client.load(1, listener);
    client.onMeta(200, { "chunks" => chunks, "name" => "Fixture", "cues" => [] });
    return client;
}

//! The code for "no phone connection", which is the whole point of this file.
const _RETRY_DROPPED = -104;

(:test)
function retry_keepsChunksAlreadyFetched(logger as Test.Logger) as Boolean {
    // The regression that matters most: chunk 0 is in hand, chunk 1 fails, and
    // the retry must resume at chunk 1 rather than start the route again.
    var cap = new RetryCapture();
    var fake = new FakeTransport();
    var client = _retryClient(cap, fake, 2);

    client.onChunk(200, WIRE_FIXTURE_B64);
    client.onChunk(_RETRY_DROPPED, null);

    Test.assertMessage(cap.error == null, "a transient drop is not a failed download");
    Test.assertMessage(client.isRetryPending(), "a retry is waiting out its backoff");

    fake.fireRetry();
    Test.assertEqualMessage(fake.lastUrl(), "http://proxy.test/route/1/points/1",
                            "the retry asks for chunk 1 again, not chunk 0");

    client.onChunk(200, WIRE_FIXTURE_B64);

    var c = cap.coords as Array<Numeric>;
    Test.assertMessage(c != null, "the download finished");
    Test.assertEqualMessage(c.size(), 18,
                            "six points: chunk 0 survived the retry of chunk 1");
    return true;
}

(:test)
function retry_isReportedToTheRider(logger as Test.Logger) as Boolean {
    // A silent retry is indistinguishable from a hang, and the pill is the only
    // channel this app has.
    var cap = new RetryCapture();
    var fake = new FakeTransport();
    var client = _retryClient(cap, fake, 2);

    client.onChunk(200, WIRE_FIXTURE_B64);
    client.onChunk(_RETRY_DROPPED, null);

    Test.assertEqualMessage(cap.retries, 1, "one retry announced");
    Test.assertEqualMessage(cap.lastRetryChunk, 1, "the chunk being retried, zero-based");
    Test.assertEqualMessage(cap.lastRetryAttempt, 1, "after one failed attempt");

    fake.fireRetry();
    client.onChunk(200, WIRE_FIXTURE_B64);
    Test.assertEqualMessage(cap.retries, 1, "a successful retry announces nothing more");
    return true;
}

(:test)
function retry_backsOffBeforeReSending(logger as Test.Logger) as Boolean {
    // The backoff is the reason a retry is worth anything: an immediate
    // re-send hits the same dead link. Growing, so the second wait covers a
    // phone slower to reconnect than the first wait allowed for.
    var cap = new RetryCapture();
    var fake = new FakeTransport();
    var client = _retryClient(cap, fake, 1);

    client.onChunk(_RETRY_DROPPED, null);
    fake.fireRetry();
    client.onChunk(_RETRY_DROPPED, null);

    Test.assertEqualMessage(fake.delays.size(), 2, "one wait per retry");
    Test.assertMessage(fake.delays[0] > 0, "never re-sent inside the same callback");
    Test.assertMessage(fake.delays[1] > fake.delays[0], "and the second wait is longer");
    return true;
}

(:test)
function retry_givesUpAfterThreeAttempts(logger as Test.Logger) as Boolean {
    // Bounded, because a dead link should reach the pill while the rider still
    // has time to do something about it. Reachable synchronously only because
    // the backoff is injected -- see the file comment.
    var cap = new RetryCapture();
    var fake = new FakeTransport();
    var client = _retryClient(cap, fake, 1);

    client.onChunk(_RETRY_DROPPED, null);
    Test.assert(cap.error == null);
    fake.fireRetry();

    client.onChunk(_RETRY_DROPPED, null);
    Test.assert(cap.error == null);
    fake.fireRetry();

    client.onChunk(_RETRY_DROPPED, null);

    Test.assertEqualMessage(cap.retries, 2, "two retries, three attempts");
    Test.assertMessage(cap.error != null, "then the rider is told");
    Test.assertEqualMessage(cap.error as String, "no phone connection",
                            "and told what actually went wrong");
    Test.assertMessage(!client.isRetryPending(), "nothing left armed");
    return true;
}

(:test)
function retry_doesNotRetryABadToken(logger as Test.Logger) as Boolean {
    // 401 is deterministic. Retrying it only delays a truthful message by four
    // seconds, and the rider cannot fix a token at a trailhead either way.
    var cap = new RetryCapture();
    var fake = new FakeTransport();
    var client = _retryClient(cap, fake, 1);

    client.onChunk(401, null);

    Test.assertEqualMessage(cap.retries, 0, "no retry for a deterministic failure");
    Test.assertEqualMessage(cap.error as String, "bad proxy token", "reported at once");
    Test.assertMessage(!client.isRetryPending(), "and nothing armed");
    return true;
}

(:test)
function retry_doesNotRetryAnOversizeResponse(logger as Test.Logger) as Boolean {
    // -402 means the chunk is over the device's response ceiling. That is a
    // property of the chunk, not of the link, so it will be over it next time
    // as well. Fixing it means smaller chunks from the proxy.
    var cap = new RetryCapture();
    var fake = new FakeTransport();
    var client = _retryClient(cap, fake, 1);

    client.onChunk(-402, null);

    Test.assertEqualMessage(cap.retries, 0, "size is not transient");
    Test.assertEqualMessage(cap.error as String, "response too large",
                            "and the message names the real problem");
    return true;
}

(:test)
function retry_doesNotRetryAChunkThatWillNotDecode(logger as Test.Logger) as Boolean {
    // A body that arrived whole and will not decode is a proxy or wire-format
    // problem, and the same question gets the same answer. This is the contract
    // WireTests has always asserted and it is kept deliberately: an unparseable
    // 200 belongs with 401 and -402, not with a dropped link. A genuinely
    // half-delivered body arrives as a failed *request*, which is retried.
    var cap = new RetryCapture();
    var fake = new FakeTransport();
    var client = _retryClient(cap, fake, 2);

    client.onChunk(200, WIRE_FIXTURE_B64);
    client.onChunk(200, "<html>404</html>");

    Test.assertEqualMessage(cap.retries, 0, "not retried");
    Test.assertEqualMessage(cap.error as String, "bad chunk 2",
                            "named at once, one-based to match the progress text");
    Test.assert(cap.coords == null);
    Test.assertMessage(!client.isRetryPending(), "and nothing armed");
    return true;
}

(:test)
function retry_attemptsAreCountedPerChunkNotPerDownload(logger as Test.Logger) as Boolean {
    // A long route over a marginal link may lose one chunk each. That is a link
    // worth persevering with; a budget shared across the whole download would
    // abandon it half way.
    var cap = new RetryCapture();
    var fake = new FakeTransport();
    var client = _retryClient(cap, fake, 3);

    for (var i = 0; i < 3; i += 1) {
        client.onChunk(_RETRY_DROPPED, null);
        fake.fireRetry();
        client.onChunk(200, WIRE_FIXTURE_B64);
    }

    var c = cap.coords as Array<Numeric>;
    Test.assertMessage(c != null, "three chunks, each retried once, still completes");
    Test.assertEqualMessage(c.size(), 27, "nine points");
    Test.assertEqualMessage(cap.retries, 3, "one retry announced per chunk");
    return true;
}

(:test)
function retry_coversTheManifestToo(logger as Test.Logger) as Boolean {
    // The manifest is one BLE round trip like any other, and it fails the same
    // way. Nothing is lost by retrying it, and the rider who loses it loses the
    // whole route.
    var cap = new RetryCapture();
    var fake = new FakeTransport();
    var client = new RouteClient("http://proxy.test", "test-token");
    client.setTransport(fake);
    client.setCache(new RouteCache(new FakeStore()));
    client.load(1, cap);

    client.onMeta(_RETRY_DROPPED, null);

    Test.assertMessage(cap.error == null, "not a failure yet");
    Test.assertEqualMessage(cap.retries, 1, "the manifest is retried");
    Test.assertEqualMessage(cap.lastRetryChunk, -1, "-1 means the manifest, not a chunk");

    fake.fireRetry();
    Test.assertEqualMessage(fake.lastUrl(), "http://proxy.test/route/1/meta",
                            "and it is the manifest that is asked for again");

    client.onMeta(200, { "chunks" => 1, "name" => "Fixture", "cues" => [] });
    client.onChunk(200, WIRE_FIXTURE_B64);

    Test.assertEqualMessage(cap.name as String, "Fixture", "the download carries on");
    return true;
}

(:test)
function retry_secondLoadIsIgnoredWhileOneIsInFlight(logger as Test.Logger) as Boolean {
    // Connect IQ cannot cancel an outstanding request, so the abandoned
    // download's callbacks would still arrive and append into the new one's
    // coordinates -- a route spliced from two rides, plausible on the map and
    // wrong everywhere.
    var first = new RetryCapture();
    var second = new RetryCapture();
    var fake = new FakeTransport();
    var client = _retryClient(first, fake, 1);
    var before = fake.urls.size();

    client.load(2, second);
    Test.assertEqualMessage(fake.urls.size(), before, "the second load asked for nothing");

    client.onChunk(200, WIRE_FIXTURE_B64);

    Test.assertMessage(first.coords != null, "the in-flight download is the one that runs");
    Test.assertMessage(second.coords == null, "the second load never started");
    Test.assertMessage(second.error == null, "and it did not fail either");
    return true;
}

(:test)
function retry_theClientIsReusableAfterAFailure(logger as Test.Logger) as Boolean {
    // The guard must not wedge the picker: giving up has to release the client
    // for the rider's next attempt.
    var first = new RetryCapture();
    var fake = new FakeTransport();
    var client = _retryClient(first, fake, 1);

    client.onChunk(401, null);
    Test.assertMessage(!client.isLoading(), "failure released the client");

    var second = new RetryCapture();
    client.load(2, second);
    client.onMeta(200, { "chunks" => 1, "name" => "Second", "cues" => [] });
    client.onChunk(200, WIRE_FIXTURE_B64);

    Test.assertEqualMessage(second.name as String, "Second", "a second route loads normally");
    var c = second.coords as Array<Numeric>;
    Test.assertEqualMessage(c.size(), 9, "and carries no points from the failed one");
    return true;
}

(:test)
function retry_abandonsAScheduledRetryWhenItGivesUp(logger as Test.Logger) as Boolean {
    // A backoff left armed after the download ended would wake up and re-send
    // into a listener that is gone.
    var cap = new RetryCapture();
    var fake = new FakeTransport();
    var client = _retryClient(cap, fake, 1);

    client.onChunk(_RETRY_DROPPED, null);
    fake.fireRetry();
    client.onChunk(_RETRY_DROPPED, null);
    fake.fireRetry();
    client.onChunk(_RETRY_DROPPED, null);       // gives up here

    Test.assertMessage(cap.error != null, "the download failed");
    Test.assertMessage(fake.cancels > 0, "and the backoff was cancelled with it");

    var urls = fake.urls.size();
    fake.fireRetry();                            // a stale timer, if one survived
    Test.assertEqualMessage(fake.urls.size(), urls, "nothing was re-sent afterwards");
    return true;
}


// -- KEV-106: the manifest's own total is not thrown away ---------------------

//! Three totals describe one route and the rider is shown two of them: the
//! picker row carries RideWithGPS's, measured on the original track, and the
//! ride screen carries the device's own sum over the simplified points. A route
//! listed as 10.6 MI rode as 10.5.
//!
//! The manifest carries a third -- the proxy's sum over those same simplified
//! points, and the frame every cue distance was remapped into -- and the device
//! read straight past it. It is now handed to the listener so a load can log
//! all three, which is what turns this into a number rather than an argument.
(:test)
function meta_totalDistanceReachesTheListener(logger as Test.Logger) as Boolean {
    var listener = new RetryCapture();
    var fake = new FakeTransport();
    var client = new RouteClient("http://proxy.test", "test-token");
    client.setTransport(fake);
    client.setCache(new RouteCache(new FakeStore()));
    client.load(1, listener);

    client.onMeta(200, {
        "chunks" => 1, "name" => "Fixture", "cues" => [],
        "totalDistance" => 17024
    });

    logger.debug("proxy total reported as " + listener.proxyTotal);
    Test.assertMessage(listener.proxyTotal != null,
        "the manifest's total must reach the listener");
    Test.assertMessage(approx(listener.proxyTotal, 17024.0, 0.5),
        "and unchanged, got " + listener.proxyTotal);
    return true;
}

//! An older proxy, or a manifest that simply does not carry the field, must
//! load exactly as before. This is telemetry, and telemetry may not be the
//! reason a rider has no route.
(:test)
function meta_aManifestWithoutATotalStillLoads(logger as Test.Logger) as Boolean {
    var listener = new RetryCapture();
    var fake = new FakeTransport();
    var client = new RouteClient("http://proxy.test", "test-token");
    client.setTransport(fake);
    client.setCache(new RouteCache(new FakeStore()));
    client.load(1, listener);

    client.onMeta(200, { "chunks" => 1, "name" => "Fixture", "cues" => [] });

    Test.assert(listener.proxyTotal == null);
    Test.assert(listener.error == null);
    Test.assertMessage(fake.urls.size() > 1,
        "the download must have gone on to ask for chunk 0");
    return true;
}
