import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.System;
import Toybox.Timer;

//! Fetches a route from the proxy and hands it to core.
//!
//! Chunked because Connect IQ caps a web response at roughly 8-32 kB depending
//! on device and paired phone, and inflates the body into Monkey C objects
//! needing about twice that in memory. Chunks arrive as base64 text: there is
//! no binary response type. See docs/wire-format.md.
//!
//! Every request is retried twice before the download gives up, and the chunks
//! already fetched survive a retry: a 200 km route is many BLE round trips
//! through a phone, and one transient -104 used to discard all of them and send
//! the rider back to the picker to start again.
//!
//! A completed download is also written to `Application.Storage` as the base64
//! chunks that arrived, and `loadFromCache` replays them with no network and no
//! proxy configured at all. That is the trailhead case, which is the normal
//! case on gravel rather than the exception. See RouteCache.
class RouteClient {

    //! Bytes per encoded point: int32 lat, int32 lon, int16 elevation.
    const POINT_BYTES = 10;
    const COORD_SCALE = 10000000.0d;

    //! One try plus two retries, per request, not per download.
    //!
    //! Three because the failure this exists for is a transient BLE drop, which
    //! either clears in a couple of seconds or is not transient at all. More
    //! attempts spend the rider's time making a dead link look like a slow one;
    //! a genuine failure -- phone in a jersey pocket two rooms away -- should
    //! reach the pill while there is still time to do something about it.
    const MAX_ATTEMPTS = 3;

    //! Backoff between attempts, in milliseconds.
    //!
    //! Not a sleep: the Connect IQ watchdog kills a long callback, so this is a
    //! one-shot Timer and the callback that saw the failure returns immediately.
    //! The first wait is roughly how long a phone takes to notice a dropped BLE
    //! link and re-establish it; retrying inside that window just fails again
    //! against the same dead connection. Four seconds is the whole budget a
    //! request can add before the rider is told the truth.
    const RETRY_DELAY_1_MS = 1000;
    const RETRY_DELAY_2_MS = 3000;

    //! Which request the retry machinery would re-send.
    const STAGE_IDLE = 0;
    const STAGE_META = 1;
    const STAGE_CHUNK = 2;

    //! Replaying the cache. Nothing is outstanding and nothing is retried:
    //! storage either has the chunk or it does not.
    const STAGE_CACHE = 3;

    //! Gap between cached chunks, in milliseconds.
    //!
    //! Not zero, and not a loop. Decoding a whole route in one callback is the
    //! exact shape the Connect IQ watchdog kills -- it is why RouteLoader has
    //! applyPending at all -- so a cached load decodes one chunk per callback,
    //! which is precisely the watchdog profile the network path already has and
    //! which a real 102 km route is known to survive. The cost is that a replay
    //! takes chunks x 50 ms; at ~30 chunks that is under two seconds, standing
    //! still, before a ride that has not started.
    const CACHE_STEP_MS = 50;

    private var _base as String;
    private var _token as String;

    private var _listener as RouteListener or Null = null;
    private var _routeId as Number = 0;
    private var _chunk as Number = 0;
    private var _chunks as Number = 0;
    private var _coords as Array<Numeric> = [] as Array<Numeric>;
    private var _name as String = "";
    private var _cues as Array or Null = null;

    private var _stage as Number = STAGE_IDLE;
    private var _attempt as Number = 0;
    private var _retryArmed as Boolean = false;

    //! The network and the clock, behind one seam. See RouteTransport.
    private var _transport as RouteTransport = new RouteTransport();

    //! Persistence, behind another. See RouteCache.
    private var _cache as RouteCache = new RouteCache(new RouteStore());

    public function initialize(baseUrl as String, token as String) {
        _base = baseUrl;
        _token = token;
    }

    //! Swap in a test double. Only the tests call this.
    //!
    //! Not a constructor argument because Monkey C has no overloading, and
    //! every caller in the app wants the real one.
    public function setTransport(transport as RouteTransport) as Void {
        _transport = transport;
    }

    //! Swap in a cache over a fake store. Only the tests call this.
    public function setCache(cache as RouteCache) as Void {
        _cache = cache;
    }

    public function isConfigured() as Boolean {
        return _base.length() > 0 && _token.length() > 0;
    }

    private function _options(json as Boolean) as Dictionary {
        return {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :headers => { "x-proxy-token" => _token },
            :responseType => json
                ? Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
                : Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN
        };
    }

    // -- route list -----------------------------------------------------------

    private var _listCallback as Method or Null = null;

    //! @param callback invoked with (routes as Array or Null, error as String or Null)
    public function listRoutes(callback as Method) as Void {
        _listCallback = callback;
        _transport.get(_base + "/routes", _options(true), method(:onList));
    }

    public function onList(code as Number, data as Dictionary or String or Null) as Void {
        var cb = _listCallback;
        _listCallback = null;
        if (cb == null) { return; }

        if (code != 200 || !(data instanceof Lang.Dictionary)) {
            cb.invoke(null, describe(code));
            return;
        }
        var routes = (data as Dictionary)["routes"];
        cb.invoke((routes instanceof Lang.Array) ? routes : [], null);
    }

    // -- route download -------------------------------------------------------

    //! True between load() and the listener's final callback.
    public function isLoading() as Boolean {
        return _listener != null;
    }

    //! Start a download. A second call while one is in flight is ignored.
    //!
    //! Connect IQ cannot cancel an outstanding makeWebRequest, so the old
    //! callbacks would still arrive and append their points into the new
    //! download's `_coords` -- a route spliced together from two different
    //! rides, which would look plausible on the map and be wrong everywhere.
    //! The in-flight download is the one that keeps running, because it is the
    //! one that already has points; every path out of it clears the listener,
    //! so this cannot wedge the picker permanently.
    public function load(id as Number, listener as RouteListener) as Void {
        if (_listener != null) { return; }

        _listener = listener;
        _routeId = id;
        _chunk = 0;
        _chunks = 0;
        _coords = [] as Array<Numeric>;
        _cues = null;
        _name = "";

        _stage = STAGE_META;
        _attempt = 0;
        sendCurrent();
    }

    //! Issue the request for whatever stage we are in, counting the attempt.
    private function sendCurrent() as Void {
        _attempt += 1;
        if (_stage == STAGE_META) {
            _transport.get(_base + "/route/" + _routeId.toString() + "/meta",
                           _options(true), method(:onMeta));
            return;
        }
        _transport.get(
            _base + "/route/" + _routeId.toString() + "/points/" + _chunk.toString(),
            _options(false), method(:onChunk));
    }

    //! Retry the current stage, or give up and report `message`.
    //!
    //! Only ever one request is outstanding: a retry is armed by the failing
    //! request's own callback, so there is no second reply still in flight to
    //! append the same chunk twice.
    private function retryOrFail(message as String) as Void {
        if (_attempt >= MAX_ATTEMPTS) {
            fail(message);
            return;
        }
        var listener = _listener;
        if (listener != null) {
            listener.onRouteRetry((_stage == STAGE_META) ? -1 : _chunk, _attempt);
        }
        armRetry();
    }

    //! Schedule the re-send. Deliberately a timer rather than a recursive call
    //! from inside the failing callback: it gives the retry a callback of its
    //! own, the same reasoning RouteLoader.applyPending uses, and it bounds
    //! callback depth no matter how many times in a row the link drops.
    private function armRetry() as Void {
        var delay = (_attempt <= 1) ? RETRY_DELAY_1_MS : RETRY_DELAY_2_MS;
        _retryArmed = true;
        _transport.after(delay, method(:onRetry));
    }

    //! True while a retry is waiting out its backoff.
    public function isRetryPending() as Boolean {
        return _retryArmed;
    }

    //! Fires from the backoff timer. Public because Monkey C's method() needs it.
    public function onRetry() as Void {
        _retryArmed = false;
        if (_listener == null || _stage == STAGE_IDLE) { return; }
        sendCurrent();
    }

    public function onMeta(code as Number, data as Dictionary or String or Null) as Void {
        if (_listener == null) { return; }
        if (code != 200 || !(data instanceof Lang.Dictionary)) {
            if (worthRetrying(code)) {
                retryOrFail(describe(code));
            } else {
                fail(describe(code));
            }
            return;
        }

        var d = data as Dictionary;
        _chunks = numberOf(d["chunks"], 0);
        // The manifest's own total, handed on for comparison against the sum
        // the device is about to make of the same points (KEV-106).
        var total = d["totalDistance"];
        if (total instanceof Lang.Number || total instanceof Lang.Float) {
            (_listener as RouteListener).onRouteTotal((total as Numeric).toFloat());
        }
        _name = (d["name"] instanceof Lang.String) ? d["name"] as String : "Route";
        var cues = d["cues"];
        _cues = (cues instanceof Lang.Array) ? cues as Array : [];

        if (_chunks <= 0) {
            fail("route has no points");
            return;
        }

        // The old cached route dies here, before a single new chunk is written.
        //
        // Deliberately destructive, and it is the one place this design costs
        // the rider something: a download that fails at chunk 3 leaves them
        // with no cache at all rather than yesterday's route. Keeping both
        // would mean two routes' worth of storage for a device that carries one
        // route per ride, and the alternative -- new chunks over old ones under
        // a manifest still claiming the old route -- is a route spliced from
        // two downloads, which looks plausible on the map and is wrong
        // everywhere. Losing a route the rider has just said they do not want
        // to ride is the cheaper failure, and it is a loud one: the pill says
        // why the download failed.
        _cache.beginSave(_routeId, _name, _chunks, (_cues == null) ? [] : _cues as Array);
        nextChunk();
    }

    private function nextChunk() as Void {
        if (_listener != null) {
            _listener.onRouteProgress(_chunk, _chunks);
        }
        _stage = STAGE_CHUNK;
        _attempt = 0;
        sendCurrent();
    }

    public function onChunk(code as Number, data as Dictionary or String or Null) as Void {
        if (_listener == null) { return; }
        if (code != 200 || !(data instanceof Lang.String)) {
            if (worthRetrying(code)) {
                retryOrFail(describe(code));
            } else {
                fail(describe(code));
            }
            return;
        }

        // A retry only makes sense because the chunks already fetched are still
        // held: re-sending one request is cheap, re-downloading a 200 km route
        // over BLE is not. Every chunk before this one stays in _coords.
        if (!decodeInto(data as String)) {
            // Reported at once, not retried. A body that arrived whole and will
            // not decode is a proxy or wire-format problem, and asking the same
            // proxy the same question gets the same answer -- the same reason
            // 401 and -402 are not retried, and the same rule onMeta already
            // applies to a 200 carrying a body it cannot use. Retrying it would
            // only spend four seconds before saying what could be said now.
            //
            // This is not the transport hedging its bets: HTTP framing means a
            // half-delivered body arrives as a failed request, which *is*
            // retried, rather than as a short 200.
            fail("bad chunk " + (_chunk + 1).toString());
            return;
        }

        // Written as it arrives, not buffered to the end: holding every chunk's
        // base64 in RAM alongside the coordinates it decoded to is roughly a
        // second copy of the route, and memory during decode is the constraint
        // that forced chunking in the first place.
        _cache.putChunk(_chunk, data as String);

        _chunk += 1;
        if (_chunk < _chunks) {
            nextChunk();
            return;
        }

        // Manifest last, so a cache entry never exists without its chunks. An
        // interrupted download leaves orphaned chunks and no manifest, and an
        // orphan is never read -- the next beginSave overwrites it.
        _cache.commit();

        var listener = _listener;
        _listener = null;
        _stage = STAGE_IDLE;
        listener.onRouteLoaded(_name, _coords, (_cues == null) ? [] : _cues as Array);
    }

    // -- cached route ---------------------------------------------------------

    //! Load the last completed download from storage. No network, no phone, no
    //! proxy URL: this is the only path that works standing at a trailhead.
    //!
    //! Returns false when there is nothing cached, or when a download is
    //! already running -- the caller can then say so rather than waiting on a
    //! callback that will never come.
    public function loadFromCache(listener as RouteListener) as Boolean {
        if (_listener != null) { return false; }

        var m = _cache.manifest();
        if (m == null) { return false; }

        var d = m as Dictionary;
        _chunks = numberOf(d[CACHE_F_CHUNKS], 0);
        if (_chunks <= 0) { return false; }

        _listener = listener;
        _routeId = numberOf(d[CACHE_F_ID], 0);
        _name = (d[CACHE_F_NAME] instanceof Lang.String)
            ? d[CACHE_F_NAME] as String : "Route";
        var cues = d[CACHE_F_CUES];
        _cues = (cues instanceof Lang.Array) ? cues as Array : [];
        _chunk = 0;
        _coords = [] as Array<Numeric>;
        _stage = STAGE_CACHE;
        _attempt = 0;

        listener.onRouteFromCache(_name);
        _transport.after(CACHE_STEP_MS, method(:onCacheStep));
        return true;
    }

    //! Decode one cached chunk and schedule the next. Public because method().
    public function onCacheStep() as Void {
        var pending = _listener;
        if (pending == null || _stage != STAGE_CACHE) { return; }

        var b64 = _cache.chunk(_chunk);
        if (!(b64 instanceof Lang.String) || !decodeInto(b64 as String)) {
            // A manifest whose chunks will not decode is a cache that has been
            // truncated or corrupted, and no amount of asking again fixes it --
            // the same rule onChunk applies to an unparseable 200. Drop it, so
            // the next start does not spend two seconds rediscovering this.
            _cache.clear();
            fail("cached route unreadable");
            return;
        }

        _chunk += 1;
        if (_chunk < _chunks) {
            pending.onRouteProgress(_chunk, _chunks);
            _transport.after(CACHE_STEP_MS, method(:onCacheStep));
            return;
        }

        _listener = null;
        _stage = STAGE_IDLE;
        pending.onRouteLoaded(_name, _coords, (_cues == null) ? [] : _cues as Array);
    }

    //! Whether a start with no signal would find anything to load.
    public function hasCachedRoute() as Boolean {
        return _cache.manifest() != null;
    }

    //! Whether re-sending could plausibly produce a different answer.
    //!
    //! A bad token, a missing route or a response over the size ceiling are
    //! deterministic: retrying them only delays a truthful message on the pill
    //! by four seconds. Everything else -- above all -104, the phone connection
    //! dropping mid-sequence, which is the case this whole mechanism exists for
    //! -- is worth another go.
    private function worthRetrying(code as Number) as Boolean {
        if (code == 200) { return false; }       // 200 with an unusable body
        if (code == 401 || code == 403 || code == 404) { return false; }
        if (code == -402 || code == -403) { return false; }
        return true;
    }

    //! Base64 -> ByteArray -> interleaved [lat, lon, elevation, ...].
    //!
    //! Coordinates become Double deliberately: Monkey C's Float is 32-bit and
    //! quantises degrees to about 0.1 m, which measures an 11 m segment 0.8%
    //! short and feeds straight into route length and arrival time.
    private function decodeInto(b64 as String) as Boolean {
        var bytes;
        try {
            bytes = StringUtil.convertEncodedString(b64, {
                :fromRepresentation => StringUtil.REPRESENTATION_STRING_BASE64,
                :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
            });
        } catch (e) {
            return false;
        }
        if (!(bytes instanceof Lang.ByteArray)) { return false; }

        var raw = bytes as ByteArray;
        var count = raw.size() / POINT_BYTES;
        if (count <= 0) { return false; }

        // Where this chunk starts, so a failure part-way through can be undone.
        //
        // Currently unobservable, and kept deliberately: a decode failure ends
        // the download and load() clears _coords, so nothing today can see the
        // half-chunk. It is here so that deciding decode failures *are* worth
        // retrying stays a one-line change instead of quietly putting the first
        // half of a chunk into the route twice -- which would look plausible on
        // the map and be wrong everywhere.
        //
        // Truncation rather than a scratch array: the scratch array costs a
        // chunk's worth of Doubles on every chunk, and memory during decode is
        // the constraint that forced chunking in the first place.
        var mark = _coords.size();
        for (var i = 0; i < count; i += 1) {
            var at = i * POINT_BYTES;
            var lat = raw.decodeNumber(Lang.NUMBER_FORMAT_SINT32,
                                       { :offset => at, :endianness => Lang.ENDIAN_BIG });
            var lon = raw.decodeNumber(Lang.NUMBER_FORMAT_SINT32,
                                       { :offset => at + 4, :endianness => Lang.ENDIAN_BIG });
            var ele = raw.decodeNumber(Lang.NUMBER_FORMAT_SINT16,
                                       { :offset => at + 8, :endianness => Lang.ENDIAN_BIG });
            if (lat == null || lon == null) {
                rollback(mark);
                return false;
            }

            _coords.add(lat.toDouble() / COORD_SCALE);
            _coords.add(lon.toDouble() / COORD_SCALE);
            _coords.add((ele == null) ? 0.0 : ele.toFloat());
        }
        return true;
    }

    //! Drop everything appended since `mark`, so a chunk is all-or-nothing.
    private function rollback(mark as Number) as Void {
        if (_coords.size() > mark) {
            _coords = _coords.slice(0, mark) as Array<Numeric>;
        }
    }

    private function fail(message as String) as Void {
        var listener = _listener;
        _listener = null;
        _stage = STAGE_IDLE;
        _retryArmed = false;
        _transport.cancel();
        if (listener != null) { listener.onRouteError(message); }
    }

    private function numberOf(v as Object or Null, fallback as Number) as Number {
        if (v instanceof Lang.Number) { return v as Number; }
        if (v instanceof Lang.Float or v instanceof Lang.Double) { return (v as Numeric).toNumber(); }
        return fallback;
    }

    //! Turn Garmin's negative response codes into something a rider can act on.
    private function describe(code as Number) as String {
        if (code == 200) { return "ok"; }
        if (code == 401) { return "bad proxy token"; }
        if (code == 404) { return "route not found"; }
        if (code == -104) { return "no phone connection"; }
        if (code == -402) { return "response too large"; }
        if (code == -403) { return "out of memory"; }
        if (code == -400) { return "bad response"; }
        return "error " + code.toString();
    }
}

//! The two things RouteClient does that a test cannot follow it into: talking
//! to the network, and waiting.
//!
//! Behind a seam so the tests can drive both by hand. That is not tidiness --
//! with the retry in place, the *terminal* failure of a download only happens
//! after attempts are exhausted, and exhausting them means time passing. A test
//! cannot wait for a Timer, so without this seam the most important behaviour
//! in this file -- giving up, and saying so -- would be untestable, which is a
//! worse bug than the one the retry fixes.
//!
//! The real implementation is deliberately thin: it holds no state a test would
//! want to inspect, so nothing worth testing lives in the half that tests
//! replace.
class RouteTransport {

    private var _timer as Timer.Timer or Null = null;

    public function initialize() {}

    public function get(url as String, options as Dictionary, callback as Method) as Void {
        Communications.makeWebRequest(url, null, options, callback);
    }

    //! Run `callback` after `delayMs`. Must not block: the Connect IQ watchdog
    //! kills a long callback, so this is a one-shot Timer, never a sleep.
    public function after(delayMs as Number, callback as Method) as Void {
        if (_timer == null) { _timer = new Timer.Timer(); }
        (_timer as Timer.Timer).start(callback, delayMs, false);
    }

    //! Drop a scheduled callback that is no longer wanted.
    public function cancel() as Void {
        if (_timer != null) { (_timer as Timer.Timer).stop(); }
    }
}

// -- the cache ---------------------------------------------------------------

//! Manifest fields. Module-level rather than class constants so that reading
//! one does not depend on Monkey C's rules for static member access.
const CACHE_F_ID = "id";
const CACHE_F_NAME = "name";
const CACHE_F_CHUNKS = "chunks";
const CACHE_F_CUES = "cues";

//! Storage keys. Short on purpose: the key is stored alongside every value.
const CACHE_K_MANIFEST = "rc.m";
const CACHE_K_CHUNK = "rc.c";

//! `Application.Storage`, behind one seam, so the cache can be tested without
//! one -- the same reasoning as RouteTransport, and for the same reason: the
//! interesting behaviour here is *ordering* (what exists after an interrupted
//! save), which a test can only drive if it can watch every write.
//!
//! Deliberately thin, and it swallows write failures. Storage is finite and
//! `setValue` can refuse; a rider whose download succeeded must not be told it
//! failed because there was no room to remember it.
class RouteStore {

    public function initialize() {}

    public function get(key as String) as Object or Null {
        try {
            return Application.Storage.getValue(key);
        } catch (e) {
            // Treated as "nothing cached". A store that cannot be read must
            // cost the rider a cached route, never the ride.
            return null;
        }
    }

    //! @return false if the value could not be stored.
    public function put(key as String, value as Object) as Boolean {
        try {
            Application.Storage.setValue(key, value as Application.PropertyValueType);
            return true;
        } catch (e) {
            return false;
        }
    }

    public function remove(key as String) as Void {
        try {
            Application.Storage.deleteValue(key);
        } catch (e) {
            // Nothing useful to do, and nothing depends on it: a key that
            // refuses to be deleted is one whose manifest is already gone.
        }
    }
}

//! One route, kept across app starts.
//!
//! **Base64 chunks, not decoded coordinates.** A 102 km route is ~24,000
//! Doubles once decoded; putting that array into Storage means materialising
//! the whole of it in one callback on the way back out, which is exactly the
//! shape the watchdog kills, on top of costing about eight bytes a number.
//! The chunks that arrived are already the compact form -- 5336 characters per
//! 400 points -- and replaying them goes through the same `decodeInto` the
//! network path uses, one chunk per callback, so the cached load has the
//! watchdog profile that a real 102 km route is already known to survive. The
//! cache is therefore a recording of the wire, not a second representation of
//! a route that could drift from it.
//!
//! **One route.** Not an LRU of several: Connect IQ does not expose how much
//! room is left, so any eviction policy would be guesswork whose failure
//! arrives mid-download at a trailhead. A rider carries one route per ride.
//!
//! **Invalidation is the rider, not a timestamp.** A route edited in
//! RideWithGPS after it was cached cannot be detected without asking the proxy,
//! and if the proxy can be asked then this is not the case the cache exists
//! for. So a cached route is never silently preferred: any fresh download
//! overwrites it, and RouteLoader keeps CACHED ROUTE on the pill for as long as
//! a cached one is the route being ridden, so "this may be yesterday's line" is
//! on screen rather than inferred.
class RouteCache {

    private var _store as RouteStore;

    private var _id as Number = 0;
    private var _name as String = "";
    private var _chunks as Number = 0;
    private var _cues as Array = [] as Array;

    //! Set when a write has failed. The rest of the save is then skipped rather
    //! than half-done, so no manifest can be committed over missing chunks.
    private var _broken as Boolean = false;

    public function initialize(store as RouteStore) {
        _store = store;
    }

    private function chunkKey(index as Number) as String {
        return CACHE_K_CHUNK + index.toString();
    }

    //! Read the manifest, or null when nothing complete is stored.
    public function manifest() as Dictionary or Null {
        var v = _store.get(CACHE_K_MANIFEST);
        return (v instanceof Lang.Dictionary) ? v as Dictionary : null;
    }

    public function chunk(index as Number) as Object or Null {
        return _store.get(chunkKey(index));
    }

    //! Start a new entry. Drops the previous one *first*, manifest before
    //! chunks, so that at no instant does a readable manifest point at chunks
    //! that are about to be overwritten.
    public function beginSave(id as Number, name as String, chunks as Number,
                              cues as Array) as Void {
        clear();
        _id = id;
        _name = name;
        _chunks = chunks;
        _cues = cues;
        _broken = false;
    }

    public function putChunk(index as Number, b64 as String) as Void {
        if (_broken) { return; }
        if (!_store.put(chunkKey(index), b64)) { _broken = true; }
    }

    //! Publish the entry. After this, and only after this, it can be read back.
    public function commit() as Void {
        if (_broken || _chunks <= 0) { return; }
        _store.put(CACHE_K_MANIFEST, {
            CACHE_F_ID => _id,
            CACHE_F_NAME => _name,
            CACHE_F_CHUNKS => _chunks,
            CACHE_F_CUES => _cues
        });
    }

    //! Forget the cached route. Manifest first: after that line nothing will
    //! read the chunks, however the rest of this goes.
    public function clear() as Void {
        var m = manifest();
        _store.remove(CACHE_K_MANIFEST);
        if (m == null) { return; }
        var n = (m as Dictionary)[CACHE_F_CHUNKS];
        if (!(n instanceof Lang.Number)) { return; }
        for (var i = 0; i < n as Number; i += 1) {
            _store.remove(chunkKey(i));
        }
    }
}

//! Implemented by whoever asked for a route.
//!
//! A base class rather than an interface: Monkey C has no `interface` keyword.
//! The no-op bodies mean a subclass only overrides what it cares about.
class RouteListener {
    public function initialize() {}

    public function onRouteProgress(chunk as Number, total as Number) as Void {}

    //! A request is about to be re-sent after `attempt` failures.
    //!
    //! Reported rather than retried silently, because a silent retry is
    //! indistinguishable from a hang: the pill would sit on the same
    //! "ROUTE 3/7" for four seconds with no way to tell a slow link from a
    //! dead one.
    //!
    //! @param chunk the chunk being retried, or -1 for the manifest
    public function onRouteRetry(chunk as Number, attempt as Number) as Void {}

    //! The route about to be delivered came from storage, not from the proxy.
    //!
    //! Announced rather than left implicit: a cached route may have been edited
    //! in RideWithGPS since it was downloaded, and the device has no way to
    //! know. The rider should be able to see which line they are following.
    public function onRouteFromCache(name as String) as Void {}

    //! The proxy's own total for this route, in metres, from the manifest.
    //!
    //! Reported rather than used (KEV-106). The proxy measures the *simplified*
    //! polyline, in its own flat-earth frame, and remaps the cue distances into
    //! that same frame -- so this is the frame every turn instruction is
    //! expressed in. The device then sums the same points again in its own
    //! frame and rides on that. The two ought to agree closely and nobody has
    //! ever checked, which is why this is logged.
    //!
    //! @param metres the manifest's totalDistance
    public function onRouteTotal(metres as Float) as Void {}

    //! @param coords interleaved [lat, lon, elevation, ...]
    public function onRouteLoaded(name as String, coords as Array<Numeric>, cues as Array) as Void {}

    public function onRouteError(message as String) as Void {}
}
