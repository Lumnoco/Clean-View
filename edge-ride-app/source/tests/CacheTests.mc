import Toybox.Lang;
import Toybox.Test;

//! The route cache (KEV-68).
//!
//! The case these exist for is the one `STATUS.md` calls the normal case and
//! the app could not serve: a rider at a trailhead, no phone signal, possibly
//! no proxy configured at all, who needs the route they downloaded at home last
//! night. `docs/wire-format.md` claimed this worked for months before anyone
//! checked; these tests are the check.
//!
//! Everything here runs against FakeStore, so no `Application.Storage` is
//! touched and nothing survives between tests. That is deliberate for the same
//! reason RetryTests fakes the Timer: the behaviour worth testing is *ordering*
//! -- what is readable after an interrupted save -- and ordering is only
//! observable if every write can be watched. It does mean the real Storage
//! round trip is not proven here; only the logic on top of it is.
//!
//! Note: Test.assertEqual* takes Lang.Object, so null is not a valid argument.
//! Assert nullness with Test.assert(x == null).

//! A dictionary pretending to be Application.Storage.
//!
//! `failAfter` stands in for a store with no room left, which is a case a real
//! Storage will hit on a long route and which must never turn a download the
//! rider watched succeed into one that reports failure.
class FakeStore extends RouteStore {
    public var map as Dictionary = {} as Dictionary;
    public var writes as Number = 0;
    public var removes as Number = 0;

    //! Refuse every write past this many. Negative means never refuse.
    public var failAfter as Number = -1;

    public function initialize() {
        RouteStore.initialize();
    }

    public function get(key as String) as Object or Null {
        return map[key];
    }

    public function put(key as String, value as Object) as Boolean {
        if (failAfter >= 0 && writes >= failAfter) { return false; }
        writes += 1;
        map.put(key, value);
        return true;
    }

    public function remove(key as String) as Void {
        removes += 1;
        map.remove(key);
    }

    public function holds(key as String) as Boolean {
        return map.hasKey(key);
    }
}

//! Records what a cached load hands back, including that it was cached.
class CacheCapture extends RouteListener {
    public var coords as Array<Numeric> or Null = null;
    public var name as String or Null = null;
    public var cues as Array or Null = null;
    public var error as String or Null = null;
    public var cachedName as String or Null = null;
    public var progress as Number = 0;

    public function initialize() {
        RouteListener.initialize();
    }

    public function onRouteFromCache(n as String) as Void {
        cachedName = n;
    }

    public function onRouteProgress(chunk as Number, total as Number) as Void {
        progress += 1;
    }

    public function onRouteLoaded(n as String, c as Array<Numeric>, q as Array) as Void {
        name = n;
        coords = c;
        cues = q;
    }

    public function onRouteError(message as String) as Void {
        error = message;
    }
}

//! A client wired to a fake network and a fake store, with nothing in flight.
function _cacheClient(fake as FakeTransport, store as FakeStore) as RouteClient {
    var client = new RouteClient("http://proxy.test", "test-token");
    client.setTransport(fake);
    client.setCache(new RouteCache(store));
    return client;
}

//! Run a whole download of `chunks` fixture chunks into `store`.
function _fillCache(store as FakeStore, id as Number, chunks as Number,
                    cues as Array) as Void {
    var cap = new CacheCapture();
    var fake = new FakeTransport();
    var client = _cacheClient(fake, store);
    client.load(id, cap);
    client.onMeta(200, { "chunks" => chunks, "name" => "Fixture", "cues" => cues });
    for (var i = 0; i < chunks; i += 1) {
        client.onChunk(200, WIRE_FIXTURE_B64);
    }
}

//! Step a cached load to completion, one chunk per callback, and say how many
//! callbacks it took.
function _replay(fake as FakeTransport, cap as CacheCapture) as Number {
    var steps = 0;
    while (cap.coords == null && cap.error == null && steps < 50) {
        fake.fireTimer();
        steps += 1;
    }
    return steps;
}

(:test)
function cache_savesACompletedDownload(logger as Test.Logger) as Boolean {
    // The chunks are stored as they arrived -- base64, not decoded Doubles.
    // A decoded 102 km route is ~24,000 numbers, and reading that back means
    // materialising all of it inside one callback, which is the shape the
    // watchdog kills.
    var store = new FakeStore();
    _fillCache(store, 7, 2, [] as Array);

    var m = store.get(CACHE_K_MANIFEST);
    Test.assertMessage(m != null, "a completed download is remembered");

    var d = m as Dictionary;
    Test.assertEqualMessage(d[CACHE_F_ID] as Number, 7, "under the route it came from");
    Test.assertEqualMessage(d[CACHE_F_CHUNKS] as Number, 2, "with its chunk count");
    Test.assertEqualMessage(store.get(CACHE_K_CHUNK + "0") as String, WIRE_FIXTURE_B64,
                            "and the wire bytes verbatim, not a second representation");
    Test.assertEqualMessage(store.get(CACHE_K_CHUNK + "1") as String, WIRE_FIXTURE_B64,
                            "every chunk, not just the last");
    return true;
}

(:test)
function cache_isNotReadableUntilTheDownloadCompletes(logger as Test.Logger) as Boolean {
    // Manifest last. A download interrupted half way leaves chunks with no
    // manifest, and a chunk with no manifest is never read -- otherwise a
    // rider could set off on the first third of a route.
    var store = new FakeStore();
    var cap = new CacheCapture();
    var fake = new FakeTransport();
    var client = _cacheClient(fake, store);

    client.load(1, cap);
    client.onMeta(200, { "chunks" => 2, "name" => "Fixture", "cues" => [] });
    client.onChunk(200, WIRE_FIXTURE_B64);

    Test.assertMessage(store.holds(CACHE_K_CHUNK + "0"), "chunk 0 is already written");
    Test.assertMessage(!store.holds(CACHE_K_MANIFEST), "but nothing points at it yet");

    var other = new CacheCapture();
    var reader = _cacheClient(new FakeTransport(), store);
    Test.assertMessage(!reader.loadFromCache(other), "so a half route cannot be loaded");
    return true;
}

(:test)
function cache_replaysWithoutTheNetwork(logger as Test.Logger) as Boolean {
    // The whole point: the same coordinates, from storage, with no request
    // made. Cues come back too -- a route without its cue sheet is a line on a
    // map with no turn banner, which is most of what this app is for.
    var store = new FakeStore();
    _fillCache(store, 3, 2, [{ "d" => 100.0, "t" => 2, "n" => "Rocky Ridge Rd" }] as Array);

    var cap = new CacheCapture();
    var fake = new FakeTransport();
    var client = _cacheClient(fake, store);

    Test.assertMessage(client.loadFromCache(cap), "there is something cached");
    _replay(fake, cap);

    Test.assertEqualMessage(fake.urls.size(), 0, "and nothing was asked of the network");
    Test.assert(cap.error == null);
    var c = cap.coords as Array<Numeric>;
    Test.assertMessage(c != null, "the route came back");
    Test.assertEqualMessage(c.size(), 18, "six points, both chunks");
    Test.assertEqualMessage(cap.name as String, "Fixture", "with its name");
    Test.assertEqualMessage((cap.cues as Array).size(), 1, "and its cue sheet");
    return true;
}

(:test)
function cache_loadsWithNoProxyConfiguredAtAll(logger as Test.Logger) as Boolean {
    // The trailhead. No URL, no token, no phone -- which is also the state a
    // first run against a dead proxy is in. Before KEV-68 this was the one case
    // the app could not serve, while the docs said it was the normal one.
    var store = new FakeStore();
    _fillCache(store, 9, 2, [] as Array);

    var cap = new CacheCapture();
    var fake = new FakeTransport();
    var client = new RouteClient("", "");
    client.setTransport(fake);
    client.setCache(new RouteCache(store));

    Test.assertMessage(!client.isConfigured(), "no proxy is configured");
    Test.assertMessage(client.hasCachedRoute(), "but a route is remembered");
    Test.assertMessage(client.loadFromCache(cap), "and it loads");

    _replay(fake, cap);
    var c = cap.coords as Array<Numeric>;
    Test.assertMessage(c != null, "a rider with no signal still gets their route");
    Test.assertEqualMessage(c.size(), 18, "all of it");
    return true;
}

(:test)
function cache_decodesOneChunkPerCallback(logger as Test.Logger) as Boolean {
    // The watchdog constraint, asserted rather than hoped for. Decoding a whole
    // cached route inside one callback is precisely the shape that forced
    // RouteLoader.applyPending to exist. One scheduled callback per chunk means
    // the cached load has the same watchdog profile as the network download,
    // which a real 102 km route is known to survive.
    var store = new FakeStore();
    _fillCache(store, 1, 3, [] as Array);

    var cap = new CacheCapture();
    var fake = new FakeTransport();
    var client = _cacheClient(fake, store);

    client.loadFromCache(cap);
    Test.assertEqualMessage(fake.delays.size(), 1, "the first chunk is scheduled, not decoded");
    Test.assertMessage(fake.delays[0] > 0, "and never decoded inside the caller's callback");

    fake.fireTimer();
    Test.assertMessage(cap.coords == null, "one chunk in, not finished");
    Test.assertEqualMessage(fake.delays.size(), 2, "the next chunk got its own callback");

    fake.fireTimer();
    Test.assertMessage(cap.coords == null, "two chunks in, still not finished");
    Test.assertEqualMessage(fake.delays.size(), 3, "and so did the one after that");

    fake.fireTimer();
    var c = cap.coords as Array<Numeric>;
    Test.assertMessage(c != null, "three callbacks, three chunks, done");
    Test.assertEqualMessage(c.size(), 27, "nine points");
    Test.assertEqualMessage(cap.progress, 2, "progress reported between chunks");
    return true;
}

(:test)
function cache_saysTheRouteCameFromStorage(logger as Test.Logger) as Boolean {
    // A cached line may have been edited in RideWithGPS since it was stored,
    // and the device cannot tell. It must not pass for a fresh download.
    var store = new FakeStore();
    _fillCache(store, 1, 1, [] as Array);

    var cap = new CacheCapture();
    var fake = new FakeTransport();
    _cacheClient(fake, store).loadFromCache(cap);

    Test.assertEqualMessage(cap.cachedName as String, "Fixture",
                            "announced before the first chunk, not after the last");
    return true;
}

(:test)
function cache_aFreshDownloadReplacesTheOldRoute(logger as Test.Logger) as Boolean {
    // Invalidation is the rider, not a timestamp: the device cannot detect an
    // edit in RideWithGPS without asking the proxy, and if it can ask the proxy
    // this is not the case the cache exists for. Picking a route is the answer,
    // and it must leave nothing of the old one behind.
    var store = new FakeStore();
    _fillCache(store, 1, 3, [] as Array);
    _fillCache(store, 2, 1, [] as Array);

    var d = store.get(CACHE_K_MANIFEST) as Dictionary;
    Test.assertEqualMessage(d[CACHE_F_ID] as Number, 2, "the new route is the cached one");
    Test.assertEqualMessage(d[CACHE_F_CHUNKS] as Number, 1, "with its own chunk count");
    Test.assertMessage(!store.holds(CACHE_K_CHUNK + "1"),
                       "and the old route's spare chunks are gone, not left to be miscounted");
    Test.assertMessage(!store.holds(CACHE_K_CHUNK + "2"), "all of them");
    return true;
}

(:test)
function cache_anInterruptedDownloadLeavesNothingReadable(logger as Test.Logger) as Boolean {
    // The documented cost of one-route storage: a download that dies part way
    // takes the previous cached route with it, because the alternative is new
    // chunks under a manifest describing the old route -- a route spliced from
    // two downloads, plausible on the map and wrong everywhere. The failure is
    // loud; the splice would not be.
    var store = new FakeStore();
    _fillCache(store, 1, 2, [] as Array);
    Test.assertMessage(store.holds(CACHE_K_MANIFEST), "a route is cached to begin with");

    var cap = new CacheCapture();
    var fake = new FakeTransport();
    var client = _cacheClient(fake, store);
    client.load(2, cap);
    client.onMeta(200, { "chunks" => 2, "name" => "Second", "cues" => [] });
    client.onChunk(200, WIRE_FIXTURE_B64);
    client.onChunk(401, null);

    Test.assertEqualMessage(cap.error as String, "bad proxy token", "the download failed");
    Test.assertMessage(!store.holds(CACHE_K_MANIFEST), "and no manifest survived it");

    var other = new CacheCapture();
    Test.assertMessage(!_cacheClient(new FakeTransport(), store).loadFromCache(other),
                       "so nothing half-written can be ridden");
    return true;
}

(:test)
function cache_aChunkThatWillNotDecodeDropsTheWholeEntry(logger as Test.Logger) as Boolean {
    // A stored chunk that will not decode means the entry is truncated or
    // corrupt, and asking storage again gets the same answer -- the same rule
    // onChunk applies to an unparseable 200. Dropping it stops every future
    // start spending two seconds rediscovering the same corruption.
    var store = new FakeStore();
    store.put(CACHE_K_CHUNK + "0", WIRE_FIXTURE_B64);
    store.put(CACHE_K_CHUNK + "1", "<html>404</html>");
    store.put(CACHE_K_MANIFEST, {
        CACHE_F_ID => 1, CACHE_F_NAME => "Fixture",
        CACHE_F_CHUNKS => 2, CACHE_F_CUES => []
    });

    var cap = new CacheCapture();
    var fake = new FakeTransport();
    var client = _cacheClient(fake, store);

    Test.assertMessage(client.loadFromCache(cap), "the manifest looked fine");
    _replay(fake, cap);

    Test.assertEqualMessage(cap.error as String, "cached route unreadable",
                            "and the rider is told, rather than given a third of a route");
    Test.assert(cap.coords == null);
    Test.assertMessage(!store.holds(CACHE_K_MANIFEST), "the bad entry is dropped");
    Test.assertMessage(!client.isLoading(), "and the client is free again");
    return true;
}

(:test)
function cache_anEmptyStoreLoadsNothingAndSaysSo(logger as Test.Logger) as Boolean {
    // The first ever run. loadFromCache answers synchronously so the caller can
    // say "no route" rather than wait on a callback that never comes.
    var cap = new CacheCapture();
    var fake = new FakeTransport();
    var client = _cacheClient(fake, new FakeStore());

    Test.assertMessage(!client.hasCachedRoute(), "nothing is cached");
    Test.assertMessage(!client.loadFromCache(cap), "and the answer is immediate");
    Test.assertEqualMessage(fake.delays.size(), 0, "nothing was scheduled");
    Test.assert(cap.error == null);
    Test.assert(cap.cachedName == null);
    Test.assertMessage(!client.isLoading(), "and the client was not left holding a listener");
    return true;
}

(:test)
function cache_aFullStoreDoesNotFailTheDownload(logger as Test.Logger) as Boolean {
    // Storage is finite and a 102 km route is not small. A rider who watched a
    // download succeed must not be told it failed because there was no room to
    // remember it -- the ride works either way, only the next start is poorer.
    var store = new FakeStore();
    store.failAfter = 1;                 // chunk 0 fits, chunk 1 does not

    var cap = new CacheCapture();
    var fake = new FakeTransport();
    var client = _cacheClient(fake, store);
    client.load(1, cap);
    client.onMeta(200, { "chunks" => 2, "name" => "Fixture", "cues" => [] });
    client.onChunk(200, WIRE_FIXTURE_B64);
    client.onChunk(200, WIRE_FIXTURE_B64);

    Test.assert(cap.error == null);
    var c = cap.coords as Array<Numeric>;
    Test.assertMessage(c != null, "the download still delivered");
    Test.assertEqualMessage(c.size(), 18, "the whole route");
    Test.assertMessage(!store.holds(CACHE_K_MANIFEST),
                       "but nothing was committed over the chunk that did not fit");
    return true;
}

(:test)
function cache_isNotStartedWhileADownloadIsRunning(logger as Test.Logger) as Boolean {
    // Two sources appending into the same _coords would splice a cached route
    // into a downloading one. The download in flight is the one that wins, for
    // the same reason a second load() is ignored.
    var store = new FakeStore();
    _fillCache(store, 1, 2, [] as Array);

    var downloading = new CacheCapture();
    var fake = new FakeTransport();
    var client = _cacheClient(fake, store);
    client.load(5, downloading);

    var cached = new CacheCapture();
    Test.assertMessage(!client.loadFromCache(cached), "the cache does not cut in");
    Test.assert(cached.cachedName == null);
    return true;
}
