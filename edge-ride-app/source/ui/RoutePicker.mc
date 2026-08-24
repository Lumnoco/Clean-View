import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

//! Pick a route at the trailhead, from the RideWithGPS list.
//!
//! On-device rather than in phone settings: deciding which way to go is a
//! decision made standing over the bike, not the night before.
module RoutePicker {

    //! The font `Menu2` draws a row label in is not exposed, so the width a
    //! name has to fit into can only be approximated. `FONT_MEDIUM` is the
    //! closest match to what the Edge renders, measured against the row that
    //! exposed this (KEV-107).
    const LABEL_FONT = Graphics.FONT_MEDIUM;

    //! Left inset plus right margin of a Menu2 row, by eye off a screenshot.
    const LABEL_INSET = 22;

    //! @param routes as returned by the proxy: { id, name, distance, elevationGain }
    function build(routes as Array) as WatchUi.Menu2 {
        var menu = new WatchUi.Menu2({ :title => "Route" });
        var dc = measuringDc();

        for (var i = 0; i < routes.size(); i += 1) {
            var r = routes[i];
            if (!(r instanceof Lang.Dictionary)) { continue; }

            var id = r["id"];
            if (!(id instanceof Lang.Number)) { continue; }

            var name = (r["name"] instanceof Lang.String) ? r["name"] as String : "Untitled";
            menu.addItem(new WatchUi.MenuItem(fit(dc, name), subtitle(r), id, {}));
        }
        return menu;
    }

    //! A route name clipped to the row, with an ellipsis when it does not fit.
    //!
    //! `Menu2` clips a long label itself, but mid-word and hard against the
    //! pixel edge, so nothing on screen says the name continues -- a real row
    //! read `Hilary has Stupid Work but we rid`. Every other clip in this app
    //! goes through `TextFit` and ends in an ellipsis; this was the exception.
    //!
    //! The width is an estimate, and deliberately so: the SDK owns the row's
    //! layout and font, and neither is readable from here. Estimating low costs
    //! a character or two of a name that was going to be cut anyway; estimating
    //! high changes nothing, because the SDK's own clip still runs underneath.
    //! Both are better than a truncation that does not admit it is one.
    function fit(dc as Graphics.Dc or Null, name as String) as String {
        if (dc == null) { return name; }
        var avail = System.getDeviceSettings().screenWidth - LABEL_INSET;
        var out = TextFit.clip(dc as Graphics.Dc, name, avail, LABEL_FONT);
        // TextFit returns "" when not even one character and an ellipsis fit.
        // An empty row is worse than an over-long one: the rider cannot pick a
        // route they cannot see. Fall back to the SDK's own clip.
        return (out.length() > 0) ? out : name;
    }

    //! A `Dc` that exists only to measure text in, or null on a device without
    //! buffered bitmaps -- in which case names go to the SDK unclipped, exactly
    //! as they did before.
    //!
    //! One pixel: `getTextWidthInPixels` reads the font, not the buffer, so
    //! there is no reason to allocate a screen's worth of bitmap on a device
    //! with a megabyte to its name.
    function measuringDc() as Graphics.Dc or Null {
        if (!(Graphics has :createBufferedBitmap)) { return null; }
        var bmp = Graphics.createBufferedBitmap({ :width => 1, :height => 1 });
        var ref = bmp.get();
        if (ref == null) { return null; }
        return (ref as Graphics.BufferedBitmap).getDc();
    }

    //! Distance and climbing, in the rider's own units -- the two numbers that
    //! decide whether this is the right route right now.
    //! Distance and climb for one route, in the rider's own units.
    //!
    //! This used to reimplement Units: its own 1609.344 and 3.28084, its own
    //! metric decision, an unguarded read of distanceUnits, and format("%d"),
    //! which truncates rather than rounds -- the bug STATUS.md documents and
    //! Units exists to prevent. It also ignored the separate elevation
    //! preference. A picker row that disagrees with the ride screen about how
    //! long a route is undermines both.
    function subtitle(r as Dictionary) as String {
        var d = r["distance"];
        var up = r["elevationGain"];
        if (!(d instanceof Lang.Number) && !(d instanceof Lang.Float)) { return ""; }

        var dist = Units.long((d as Numeric).toFloat()) + " " + Units.longLabel();
        if (!(up instanceof Lang.Number) && !(up instanceof Lang.Float)) { return dist; }
        return dist + "   " + Units.elevation((up as Numeric).toFloat());
    }
}

class RoutePickerDelegate extends WatchUi.Menu2InputDelegate {

    private var _onPick as Method;

    //! @param onPick invoked with the chosen route id
    public function initialize(onPick as Method) {
        Menu2InputDelegate.initialize();
        _onPick = onPick;
    }

    public function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        if (id instanceof Lang.Number) {
            _onPick.invoke(id as Number);
        }
    }
}
