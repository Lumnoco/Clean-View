import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

//! Pick a route at the trailhead, from the RideWithGPS list.
//!
//! On-device rather than in phone settings: deciding which way to go is a
//! decision made standing over the bike, not the night before.
module RoutePicker {

    //! @param routes as returned by the proxy: { id, name, distance, elevationGain }
    function build(routes as Array) as WatchUi.Menu2 {
        var menu = new WatchUi.Menu2({ :title => "Route" });

        for (var i = 0; i < routes.size(); i += 1) {
            var r = routes[i];
            if (!(r instanceof Lang.Dictionary)) { continue; }

            var id = r["id"];
            if (!(id instanceof Lang.Number)) { continue; }

            var name = (r["name"] instanceof Lang.String) ? r["name"] as String : "Untitled";
            menu.addItem(new WatchUi.MenuItem(name, subtitle(r), id, {}));
        }
        return menu;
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
