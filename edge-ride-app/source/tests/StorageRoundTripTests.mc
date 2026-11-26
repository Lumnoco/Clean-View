import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

//! The one thing CacheTests cannot prove (KEV-68).
//!
//! Every cache test runs against a fake store, which is what makes the write
//! ordering assertable at all -- and is exactly why nothing had ever put a byte
//! into a real `Application.Storage`. The seam that makes the logic testable is
//! the seam that leaves the platform untested, so these tests use the real
//! `RouteStore` and the real storage underneath it.
//!
//! They clean up after themselves. A test that leaves a route in the simulator's
//! storage would make the *next* run of the suite start from a different state,
//! which is the kind of flakiness that gets a suite ignored.

(:test)
function storage_realStoreRoundTripsAChunk(logger as Test.Logger) as Boolean {
    var store = new RouteStore();
    var key = "test_roundtrip";
    store.remove(key);

    // A real chunk's shape: 5336 base64 characters is what a 400-point chunk
    // actually weighs on the wire, so this is the string length the cache will
    // be asked to hold, not a token value.
    var chunk = "";
    for (var i = 0; i < 667; i += 1) { chunk += "HGIhTLcp"; }
    Test.assertEqualMessage(chunk.length(), 5336, "a realistic chunk length");

    Test.assertMessage(store.put(key, chunk), "storing a chunk must succeed");
    var back = store.get(key);
    Test.assertMessage(back != null, "and it must come back");
    Test.assertEqualMessage(back as String, chunk, "byte for byte");

    store.remove(key);
    Test.assertMessage(store.get(key) == null, "and remove must actually remove");
    return true;
}

//! A dictionary manifest survives the platform, not just our fake.
(:test)
function storage_realStoreRoundTripsAManifest(logger as Test.Logger) as Boolean {
    var store = new RouteStore();
    var key = "test_manifest";
    store.remove(key);

    var m = { "id" => 56075650, "name" => "july11 2026", "chunks" => 3 };
    Test.assertMessage(store.put(key, m), "storing a manifest must succeed");

    var back = store.get(key) as Dictionary;
    Test.assertMessage(back != null, "and come back");
    Test.assertEqualMessage(back["id"] as Number, 56075650, "with its id");
    Test.assertEqualMessage(back["name"] as String, "july11 2026", "and its name");
    Test.assertEqualMessage(back["chunks"] as Number, 3, "and its chunk count");

    store.remove(key);
    return true;
}

//! Whether a whole route fits, measured rather than assumed.
//!
//! The flagged risk on KEV-68 is that a 102 km route is ~30 chunks of 5336
//! characters -- about 160 kB of strings -- against an Edge 540 storage budget
//! nobody has measured. This writes that many and reads them back.
//!
//! It is written to *report* rather than to fail: a store that fills up is a
//! real answer, and `RouteStore.put` already returns false rather than throwing
//! so that a full store costs a cached route and never the ride. What must not
//! happen is a silent truncation -- a chunk that reads back wrong.
(:test)
function storage_aWholeRouteFitsOrFailsHonestly(logger as Test.Logger) as Boolean {
    var store = new RouteStore();
    var chunk = "";
    for (var i = 0; i < 667; i += 1) { chunk += "HGIhTLcp"; }

    var written = 0;
    for (var i = 0; i < 30; i += 1) {
        if (!store.put("test_bulk_" + i, chunk)) { break; }
        written += 1;
    }
    logger.debug("chunks stored before the store refused: " + written
                 + " of 30 (" + (written * 5336 / 1024) + " kB)");

    // Whatever fit must be intact. A short read is the failure that would make
    // a cached route decode into a wrong line on the map.
    for (var i = 0; i < written; i += 1) {
        var back = store.get("test_bulk_" + i);
        Test.assertMessage(back != null, "chunk " + i + " must still be there");
        Test.assertEqualMessage((back as String).length(), 5336,
                                "and must not have been truncated");
    }

    for (var i = 0; i < 30; i += 1) { store.remove("test_bulk_" + i); }

    Test.assertMessage(written > 0, "a store that holds nothing at all is a bug");
    return true;
}
