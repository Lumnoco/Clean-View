import Toybox.Activity;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Position;
import Toybox.System;
import Toybox.WatchUi;

//! The ride screen: Garmin cartography with our route line, under a turn
//! banner and over a metric strip.
//!
//! Extends MapView because only a pushed MapView rasterises cartography -- see
//! ARCHITECTURE.md. All ride logic comes from Core.RideState; this class only
//! renders.
class RideView extends WatchUi.MapTrackView {

    private var _state as Core.RideState;
    private var _polyVersion as Number = -1;

    public function initialize(state as Core.RideState) {
        MapTrackView.initialize();
        _state = state;

        setMapMode(WatchUi.MAP_MODE_PREVIEW);

        // A visible area must be set before the first render or the map engine
        // throws "Map visible area top left is not set". MapTrackView re-centres
        // on the rider once there is a fix, so this is only a seed.
        var topLeft = new Position.Location({:latitude => 38.85695, :longitude => -94.80051, :format => :degrees});
        var bottomRight = new Position.Location({:latitude => 38.85391, :longitude => -94.7963, :format => :degrees});
        MapView.setMapVisibleArea(topLeft, bottomRight);

        // Map occupies the band between the turn banner and the metric strip.
        MapView.setScreenVisibleArea(0, Theme.BANNER_H, 246, 322 - Theme.STRIP_H);
    }

    //! Rebuild the route line only when core reports a new window, since
    //! rebuilding a polyline every second would be wasteful.
    private function _syncPolyline() as Void {
        var v = _state.windowVersion();
        if (v == _polyVersion) { return; }
        _polyVersion = v;

        var locs = _state.windowLocations();
        if (locs.size() == 0) { return; }

        var poly = new WatchUi.MapPolyline();
        poly.setColor(Theme.ROUTE);
        poly.setWidth(5);
        for (var i = 0; i < locs.size(); i += 1) {
            poly.addLocation(locs[i]);
        }
        MapView.setPolyline(poly);
    }

    public function onUpdate(dc as Dc) as Void {
        _syncPolyline();
        MapTrackView.onUpdate(dc);

        var w = dc.getWidth();
        var h = dc.getHeight();

        _drawBanner(dc, w);
        _drawStrip(dc, w, h);
    }

    //! Turn banner. Inverted so it reads in peripheral vision, and only present
    //! when a turn is actually close -- the dark-cockpit rule.
    private function _drawBanner(dc as Dc, w as Number) as Void {
        var dist = _state.nextTurnDistance();
        if (dist == null || dist > 500.0) { return; }

        dc.setColor(Theme.INK, Theme.INK);
        dc.fillRectangle(0, 0, w, Theme.BANNER_H);

        dc.setColor(Theme.PAPER, Graphics.COLOR_TRANSPARENT);
        dc.drawText(Theme.PAD, 4, Theme.F_BIG, dist.format("%d"), Graphics.TEXT_JUSTIFY_LEFT);

        var name = _state.nextTurnName();
        if (name != null) {
            dc.drawText(w - Theme.PAD, Theme.BANNER_H - 20, Theme.F_LABEL, name,
                        Graphics.TEXT_JUSTIFY_RIGHT);
        }
    }

    //! Metric strip along the bottom.
    private function _drawStrip(dc as Dc, w as Number, h as Number) as Void {
        var top = h - Theme.STRIP_H;

        dc.setColor(Theme.PAPER, Theme.PAPER);
        dc.fillRectangle(0, top, w, Theme.STRIP_H);

        dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(0, top, w, top);

        var info = Activity.getActivityInfo();
        var speed = "--";
        if (info != null && info.currentSpeed != null) {
            speed = (info.currentSpeed * 3.6).format("%.1f");
        }

        var remaining = _state.distanceRemaining();
        var remStr = (remaining == null) ? "--" : (remaining / 1000.0).format("%.1f");

        _cell(dc, Theme.PAD, top + 4, "REMAINING", remStr);
        _cell(dc, w / 2, top + 4, "SPEED", speed);
    }

    private function _cell(dc as Dc, x as Number, y as Number, label as String, value as String) as Void {
        dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, Theme.F_LABEL, label, Graphics.TEXT_JUSTIFY_LEFT);
        dc.setColor(Theme.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y + dc.getFontHeight(Theme.F_LABEL), Theme.F_BIG, value,
                    Graphics.TEXT_JUSTIFY_LEFT);
    }
}
