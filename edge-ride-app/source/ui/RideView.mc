import Toybox.Activity;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Position;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

//! The ride screen: Garmin cartography with our route line, under a radar
//! ribbon and turn banner, over a metric strip.
//!
//! Extends MapTrackView because only a pushed map view rasterises cartography
//! -- see ARCHITECTURE.md. All ride logic comes from Core.RideState; this class
//! renders and nothing else.
class RideView extends WatchUi.MapTrackView {

    private var _state as Core.RideState;
    private var _polyVersion as Number = -1;

    //! Temporary: lets the radar ribbon be seen before the core radar model
    //! lands. Remove once Core.radarTargets() is real.
    private var _fakeRadar as Number = -1;
    private var _fakeGear as Number = -1;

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
        MapView.setScreenVisibleArea(0, Theme.MAP_TOP, 246, Theme.MAP_BOTTOM);
    }

    public function setFakeRadar(level as Number) as Void {
        _fakeRadar = level;
    }

    public function setFakeGear(index as Number) as Void {
        _fakeGear = index;
    }

    //! Rebuild the route line only when core reports a new window; rebuilding a
    //! polyline every second would be wasteful.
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

        _drawRadarRibbon(dc, w);
        _drawBanner(dc, w);
        _drawStrip(dc, w, h);
    }

    //! Stoplight ribbon across the top edge. One glance, no parsing: green is
    //! clear, amber is a vehicle approaching, red is closing fast -- check your
    //! mirror. Grey means the radar is not reporting, which is deliberately
    //! distinct from clear.
    private function _drawRadarRibbon(dc as Dc, w as Number) as Void {
        var level = _worstThreat();

        var color = Theme.MUTED;
        if (level == Core.THREAT_NONE)             { color = Theme.CLEAR; }
        else if (level == Core.THREAT_APPROACHING) { color = Theme.WARN; }
        else if (level == Core.THREAT_FAST)        { color = Theme.DANGER; }

        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(0, 0, w, Theme.RADAR_H);
    }

    //! Highest threat among all reported vehicles, or -1 when the radar is
    //! silent (no sensor). Worst-case wins: one fast car matters more than
    //! three slow ones.
    private function _worstThreat() as Number {
        if (_fakeRadar >= 0) { return _fakeRadar; }

        var targets = _state.radarTargets();
        if (targets.size() == 0) { return -1; }

        var worst = Core.THREAT_NONE;
        for (var i = 0; i < targets.size(); i += 1) {
            if (targets[i].level > worst) { worst = targets[i].level; }
        }
        return worst;
    }

    //! Turn banner: arrow, distance, street. Inverted so it reads in peripheral
    //! vision, and only present when a turn is actually close -- dark cockpit.
    private function _drawBanner(dc as Dc, w as Number) as Void {
        var dist = _state.nextTurnDistance();
        if (dist == null || dist > 500.0) { return; }

        var top = Theme.RADAR_H;
        dc.setColor(Theme.INK, Theme.INK);
        dc.fillRectangle(0, top, w, Theme.BANNER_H);

        TurnArrow.draw(dc, 6, top + 8, 36, _state.nextTurnType(), Theme.PAPER);

        var text = dist.format("%d");
        var numY = top + ((Theme.BANNER_H - 42) / 2);
        dc.setColor(Theme.PAPER, Graphics.COLOR_TRANSPARENT);
        dc.drawText(50, numY, Graphics.FONT_NUMBER_MEDIUM, text, Graphics.TEXT_JUSTIFY_LEFT);

        var numW = dc.getTextDimensions(text, Graphics.FONT_NUMBER_MEDIUM)[0];
        dc.drawText(50 + numW + 3, numY + 22, Graphics.FONT_SMALL, "m", Graphics.TEXT_JUSTIFY_LEFT);

        var name = _state.nextTurnName();
        if (name != null) {
            dc.drawText(w - 6, top + ((Theme.BANNER_H - 14) / 2), Graphics.FONT_TINY, name,
                        Graphics.TEXT_JUSTIFY_RIGHT);
        }
    }

    //! Metric strip: two tiers. Planning numbers large on top, monitoring
    //! values small beneath, each in a fixed position so they are found by
    //! location rather than read.
    private function _drawStrip(dc as Dc, w as Number, h as Number) as Void {
        var top = h - Theme.STRIP_H;

        dc.setColor(Theme.PAPER, Theme.PAPER);
        dc.fillRectangle(0, top, w, Theme.STRIP_H);
        dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(0, top, w, top);

        var info = Activity.getActivityInfo();

        var remaining = _state.distanceRemaining();
        _big(dc, 6, top + 4, "REMAINING", (remaining == null) ? "--" : (remaining / 1000.0).format("%.1f"));
        _big(dc, 128, top + 4, "SPEED", _speed(info));

        var row2 = top + 60;
        _small(dc, 6, row2, "ARRIVE", _eta());
        _small(dc, 90, row2, "HEART", _hr(info));
        _small(dc, 170, row2, "GEAR", _gear(info));
    }

    private function _big(dc as Dc, x as Number, y as Number, label as String, value as String) as Void {
        dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_LEFT);
        dc.setColor(Theme.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y + 11, Graphics.FONT_NUMBER_MEDIUM, value, Graphics.TEXT_JUSTIFY_LEFT);
    }

    private function _small(dc as Dc, x as Number, y as Number, label as String, value as String) as Void {
        dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_LEFT);
        dc.setColor(Theme.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y + 11, Graphics.FONT_MEDIUM, value, Graphics.TEXT_JUSTIFY_LEFT);
    }

    // -- device values. Raw sensor reads and formatting only; anything derived
    //    belongs in core.

    private function _speed(info as Activity.Info or Null) as String {
        if (info == null || !(info has :currentSpeed) || info.currentSpeed == null) { return "--"; }
        return (info.currentSpeed * 3.6).format("%.1f");
    }

    private function _hr(info as Activity.Info or Null) as String {
        if (info == null || !(info has :currentHeartRate) || info.currentHeartRate == null) { return "--"; }
        return info.currentHeartRate.toString();
    }

    //! Gear as a plain position number, 1-based. On a 1x drivetrain the cog
    //! index is what you actually think in; tooth counts are noise.
    private function _gear(info as Activity.Info or Null) as String {
        var index = null;
        if (info != null && (info has :rearDerailleurIndex)) {
            index = info.rearDerailleurIndex;
        }
        if (_fakeGear >= 0) { index = _fakeGear; }
        if (index == null) { return "--"; }
        return (index + 1).toString();
    }

    private function _eta() as String {
        var secs = _state.secondsRemaining();
        if (secs == null) { return "--"; }
        var at = Time.now().add(new Time.Duration(secs));
        var i = Time.Gregorian.info(at, Time.FORMAT_SHORT);
        return i.hour.format("%d") + ":" + i.min.format("%02d");
    }
}
