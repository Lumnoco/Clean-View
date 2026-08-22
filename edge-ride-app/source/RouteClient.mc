import Toybox.Communications;
import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.System;

//! Fetches a route from the proxy and hands it to core.
//!
//! Chunked because Connect IQ caps a web response at roughly 8-32 kB depending
//! on device and paired phone, and inflates the body into Monkey C objects
//! needing about twice that in memory. Chunks arrive as base64 text: there is
//! no binary response type. See docs/wire-format.md.
class RouteClient {

    //! Bytes per encoded point: int32 lat, int32 lon, int16 elevation.
    const POINT_BYTES = 10;
    const COORD_SCALE = 10000000.0d;

    private var _base as String;
    private var _token as String;

    private var _listener as RouteListener or Null = null;
    private var _routeId as Number = 0;
    private var _chunk as Number = 0;
    private var _chunks as Number = 0;
    private var _coords as Array<Numeric> = [] as Array<Numeric>;
    private var _name as String = "";
    private var _cues as Array or Null = null;

    public function initialize(baseUrl as String, token as String) {
        _base = baseUrl;
        _token = token;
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
        Communications.makeWebRequest(_base + "/routes", null, _options(true),
                                      method(:onList));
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

    public function load(id as Number, listener as RouteListener) as Void {
        _listener = listener;
        _routeId = id;
        _chunk = 0;
        _chunks = 0;
        _coords = [] as Array<Numeric>;
        _cues = null;
        _name = "";

        Communications.makeWebRequest(_base + "/route/" + id.toString() + "/meta",
                                      null, _options(true), method(:onMeta));
    }

    public function onMeta(code as Number, data as Dictionary or String or Null) as Void {
        if (_listener == null) { return; }
        if (code != 200 || !(data instanceof Lang.Dictionary)) {
            fail(describe(code));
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
        Communications.makeWebRequest(
            _base + "/route/" + _routeId.toString() + "/points/" + _chunk.toString(),
            null, _options(false), method(:onChunk));
    }

    public function onChunk(code as Number, data as Dictionary or String or Null) as Void {
        if (_listener == null) { return; }
        if (code != 200 || !(data instanceof Lang.String)) {
            fail(describe(code));
            return;
        }

        if (!decodeInto(data as String)) {
            fail("bad chunk " + _chunk.toString());
            return;
        }

        _chunk += 1;
        if (_chunk < _chunks) {
            nextChunk();
            return;
        }

        var listener = _listener;
        _listener = null;
        listener.onRouteLoaded(_name, _coords, (_cues == null) ? [] : _cues as Array);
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

        var big = { :endianness => Lang.ENDIAN_BIG };
        for (var i = 0; i < count; i += 1) {
            var at = i * POINT_BYTES;
            var lat = raw.decodeNumber(Lang.NUMBER_FORMAT_SINT32,
                                       { :offset => at, :endianness => Lang.ENDIAN_BIG });
            var lon = raw.decodeNumber(Lang.NUMBER_FORMAT_SINT32,
                                       { :offset => at + 4, :endianness => Lang.ENDIAN_BIG });
            var ele = raw.decodeNumber(Lang.NUMBER_FORMAT_SINT16,
                                       { :offset => at + 8, :endianness => Lang.ENDIAN_BIG });
            if (lat == null || lon == null) { return false; }

            _coords.add(lat.toDouble() / COORD_SCALE);
            _coords.add(lon.toDouble() / COORD_SCALE);
            _coords.add((ele == null) ? 0.0 : ele.toFloat());
        }
        return true;
    }

    private function fail(message as String) as Void {
        var listener = _listener;
        _listener = null;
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

//! Implemented by whoever asked for a route.
//!
//! A base class rather than an interface: Monkey C has no `interface` keyword.
//! The no-op bodies mean a subclass only overrides what it cares about.
class RouteListener {
    public function initialize() {}

    public function onRouteProgress(chunk as Number, total as Number) as Void {}

    //! @param coords interleaved [lat, lon, elevation, ...]
    public function onRouteLoaded(name as String, coords as Array<Numeric>, cues as Array) as Void {}

    public function onRouteError(message as String) as Void {}
}
