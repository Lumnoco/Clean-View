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
        _name = (d["name"] instanceof Lang.String) ? d["name"] as String : "Route";
        var cues = d["cues"];
        _cues = (cues instanceof Lang.Array) ? cues as Array : [];

        if (_chunks <= 0) {
            fail("route has no points");
            return;
        }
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

        _chunk += 1;
        if (_chunk < _chunks) {
            nextChunk();
            return;
        }

        var listener = _listener;
        _listener = null;
        _stage = STAGE_IDLE;
        listener.onRouteLoaded(_name, _coords, (_cues == null) ? [] : _cues as Array);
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

    //! @param coords interleaved [lat, lon, elevation, ...]
    public function onRouteLoaded(name as String, coords as Array<Numeric>, cues as Array) as Void {}

    public function onRouteError(message as String) as Void {}
}
