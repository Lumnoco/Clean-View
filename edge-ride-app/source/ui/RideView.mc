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
    private var _recorder as RideRecorder;
    private var _climbWarnAt as Number = 805;
    private var _status as String or Null = null;
    private var _polyVersion as Number = -1;

    //! Temporary: lets the radar ribbon be seen before the core radar model
    //! lands. Remove once Core.radarTargets() is real.
    private var _fakeRadar as Number = -1;
    private var _fakeGear as Number = -1;
    private var _fakeSpeed as Float or Null = null;
    private var _fakeHr as Number = -1;

    public function initialize(state as Core.RideState, recorder as RideRecorder) {
        MapTrackView.initialize();
        _state = state;
        _recorder = recorder;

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

    public function setFakeSpeed(mps as Float or Null) as Void {
        _fakeSpeed = mps;
    }

    public function setClimbWarnAt(metres as Number) as Void {
        _climbWarnAt = metres;
    }

    public function setFakeHeartRate(bpm as Number) as Void {
        _fakeHr = bpm;
    }

    //! Transient message shown where the recording state normally sits: route
    //! downloads, proxy errors. Null clears it.
    public function setStatus(text as String or Null) as Void {
        _status = text;
        // Guarded: setStatus can be called before the view is on screen, and a
        // repaint request at that point is not valid.
        try {
            WatchUi.requestUpdate();
        } catch (e) {
        }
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
        _drawRecordingState(dc);
        ClimbStrip.draw(dc, w, Theme.MAP_BOTTOM, _state, _climbWarnAt);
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
        var worst = _state.radarWorst();
        if (worst != null) { return worst; }
        // No radar reporting. Fall back to the preview value if one is set,
        // otherwise -1, which the ribbon paints grey rather than green.
        return (_fakeRadar >= 0) ? _fakeRadar : -1;
    }

    //! Recording state, shown only when we are NOT recording.
    //!
    //! Dark cockpit, and the stakes are asymmetric: believing you are recording
    //! when you are not costs you the ride, while the reverse costs nothing. So
    //! silence means recording, and anything else is loud.
    private function _drawRecordingState(dc as Dc) as Void {
        // A status message outranks the recording state: it is transient, and
        // it is what the rider is waiting on.
        if (_status != null) {
            _pill(dc, _status as String, Theme.ACCENT);
            return;
        }
        if (_recorder.isRecording()) { return; }

        var text = "NOT RECORDING";
        var color = Theme.DANGER;

        if (_recorder.isAutoPaused()) {
            text = "AUTO PAUSE";
            color = Theme.WARN;
        } else if (_recorder.state() == RideRecorder.PAUSED) {
            text = "PAUSED";
            color = Theme.WARN;
        } else if (_recorder.state() == RideRecorder.SAVED) {
            text = "SAVED";
            color = Theme.CLEAR;
        }

        _pill(dc, text, color);
    }

    private function _pill(dc as Dc, text as String, color as Graphics.ColorType) as Void {
        var pad = 5;
        var tw = dc.getTextDimensions(text, Graphics.FONT_XTINY)[0];
        var th = dc.getFontHeight(Graphics.FONT_XTINY);
        var x = 6;
        var y = Theme.MAP_TOP + 6;

        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, y, tw + (pad * 2), th + 4);
        dc.setColor(Theme.PAPER, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + pad, y + 2, Graphics.FONT_XTINY, text, Graphics.TEXT_JUSTIFY_LEFT);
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

    //! Metric strip: two tiers, three columns each.
    //!
    //!   REMAINING · 80.5      HEART      SPEED
    //!   38.4                   148         0.0
    //!   ARRIVE               CLOCK       GEAR
    //!   16:21                14:29          6
    //!
    //! Course total lives in the label rather than beside the number: at 246px
    //! "38.4/80.5" as one value would eat three quarters of the row, and total
    //! is reference information anyway while remaining is the question.
    private function _drawStrip(dc as Dc, w as Number, h as Number) as Void {
        var top = h - Theme.STRIP_H;

        dc.setColor(Theme.PAPER, Theme.PAPER);
        dc.fillRectangle(0, top, w, Theme.STRIP_H);
        dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(0, top, w, top);

        var info = Activity.getActivityInfo();
        var mid = w / 2;
        var right = w - 6;

        var rowA = top + 4;
        _cellL(dc, 6, rowA, _distanceLabel(info), _distanceValue(info), Graphics.FONT_NUMBER_MEDIUM);
        _cellC(dc, mid, rowA, "HEART", _hr(info), Graphics.FONT_NUMBER_MILD);
        _cellR(dc, right, rowA, "SPEED", _speed(info), Graphics.FONT_NUMBER_MEDIUM);

        var rowB = top + 60;
        _cellL(dc, 6, rowB, "ARRIVE", _eta(), Graphics.FONT_MEDIUM);
        _cellC(dc, mid, rowB, "TIME", _clock(), Graphics.FONT_MEDIUM);
        _cellR(dc, right, rowB, "GEAR", _gear(info), Graphics.FONT_MEDIUM);
    }

    private function _cellL(dc as Dc, x as Number, y as Number, label as String,
                            value as String, font as Graphics.FontDefinition) as Void {
        _cell(dc, x, y, label, value, font, Graphics.TEXT_JUSTIFY_LEFT);
    }

    private function _cellC(dc as Dc, x as Number, y as Number, label as String,
                            value as String, font as Graphics.FontDefinition) as Void {
        _cell(dc, x, y, label, value, font, Graphics.TEXT_JUSTIFY_CENTER);
    }

    private function _cellR(dc as Dc, x as Number, y as Number, label as String,
                            value as String, font as Graphics.FontDefinition) as Void {
        _cell(dc, x, y, label, value, font, Graphics.TEXT_JUSTIFY_RIGHT);
    }

    private function _cell(dc as Dc, x as Number, y as Number, label as String,
                           value as String, font as Graphics.FontDefinition,
                           justify as Number) as Void {
        dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, Graphics.FONT_XTINY, label, justify);
        dc.setColor(Theme.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y + 11, font, value, justify);
    }

    //! With a course loaded: remaining, with the total alongside for context.
    //! Without one: simply how far you have ridden.
    private function _distanceLabel(info as Activity.Info or Null) as String {
        if (_state.distanceRemaining() == null) { return "DISTANCE"; }
        var total = _state.routeTotalDistance();
        if (total == null) { return "REMAINING"; }
        return "REMAINING / " + (total / 1000.0).format("%.1f");
    }

    private function _distanceValue(info as Activity.Info or Null) as String {
        var remaining = _state.distanceRemaining();
        if (remaining != null) { return (remaining / 1000.0).format("%.1f"); }
        return _ridden(info);
    }

    private function _riddenMetres(info as Activity.Info or Null) as Float or Null {
        if (info == null || !(info has :elapsedDistance)) { return null; }
        return info.elapsedDistance;
    }

    private function _ridden(info as Activity.Info or Null) as String {
        var m = _riddenMetres(info);
        if (m == null) { return "--"; }
        return (m / 1000.0).format("%.1f");
    }

    //! Always 24-hour, regardless of the device setting.
    private function _clock() as String {
        var t = System.getClockTime();
        return t.hour.format("%02d") + ":" + t.min.format("%02d");
    }

    // -- device values. Raw sensor reads and formatting only; anything derived
    //    belongs in core.

    private function _speed(info as Activity.Info or Null) as String {
        if (_fakeSpeed != null) { return (_fakeSpeed * 3.6).format("%.1f"); }
        if (info == null || !(info has :currentSpeed) || info.currentSpeed == null) { return "--"; }
        return (info.currentSpeed * 3.6).format("%.1f");
    }

    private function _hr(info as Activity.Info or Null) as String {
        if (info != null && (info has :currentHeartRate) && info.currentHeartRate != null) {
            return info.currentHeartRate.toString();
        }
        return (_fakeHr >= 0) ? _fakeHr.toString() : "--";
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
