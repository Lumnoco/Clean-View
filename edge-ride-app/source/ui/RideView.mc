import Toybox.Activity;
import Toybox.UserProfile;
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

    //! Demo stand-ins. Set only when DemoRide.enabled(), and every read of them
    //! is additionally gated on _demo: a made-up number must not be able to
    //! reach the screen unmarked by any route through this class.
    private var _demo as Boolean = false;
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

    //! Arms the stand-ins and, more importantly, marks the screen. See DemoRide.
    public function setDemo(demo as Boolean) as Void {
        _demo = demo;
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
        _drawPills(dc);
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
        // No radar reporting. Fall back to the demo value if one is armed,
        // otherwise -1, which the ribbon paints grey rather than green.
        return (_demo && _fakeRadar >= 0) ? _fakeRadar : -1;
    }

    //! The pill stack, top-left of the map: the things that are wrong, or not
    //! what they appear, in the order you would want to hear them.
    //!
    //! Dark cockpit, and the stakes are asymmetric: believing you are recording
    //! when you are not costs you the ride, while the reverse costs nothing. So
    //! silence means recording, and anything else is loud.
    private function _drawPills(dc as Dc) as Void {
        var row = 0;

        // A status message outranks the recording state: it is transient, and
        // it is what the rider is waiting on. They share a row because they are
        // never both worth the space.
        if (_status != null) {
            _pill(dc, _status as String, Theme.ACCENT, row);
            row += 1;
        } else if (!_recorder.isRecording()) {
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

            _pill(dc, text, color, row);
            row += 1;
        }

        if (_state.isOffCourse()) {
            _pill(dc, _offCourseText(), Theme.DANGER, row);
            row += 1;
        }

        // Never let made-up numbers go unlabelled. This is the only thing on
        // screen that is louder than it looks important, and deliberately: the
        // rest of the screen is lying while it is up.
        if (_demo) {
            _pill(dc, "DEMO", Theme.WARN, row);
        }
    }

    //! How far off, and which way the route lies.
    //!
    //! The bearing is absolute rather than relative to your heading, because
    //! core reports it that way and the UI must not compute ride state. A
    //! compass point is also the more robust of the two on a bike: it stays
    //! true while you turn around looking for the junction you missed.
    private function _offCourseText() as String {
        var d = _state.offCourseDistance();
        var b = _state.bearingToRoute();
        var text = "OFF COURSE";
        if (d != null) { text += " " + Units.near(d as Float); }
        if (b != null) { text += " " + _compass(b as Float); }
        return text;
    }

    private function _compass(bearing as Float) as String {
        var points = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"];
        var b = bearing;
        while (b < 0.0) { b += 360.0; }
        while (b >= 360.0) { b -= 360.0; }
        var i = ((b + 22.5) / 45.0).toNumber() % 8;
        return points[i];
    }

    private function _pill(dc as Dc, text as String, color as Graphics.ColorType,
                           row as Number) as Void {
        var pad = 5;
        var tw = dc.getTextDimensions(text, Graphics.FONT_XTINY)[0];
        var th = dc.getFontHeight(Graphics.FONT_XTINY);
        var x = 6;
        var y = Theme.MAP_TOP + 6 + (row * (th + 7));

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

        var text = Units.nearValue(dist as Float);
        var numY = top + ((Theme.BANNER_H - 42) / 2);
        dc.setColor(Theme.PAPER, Graphics.COLOR_TRANSPARENT);
        dc.drawText(50, numY, Graphics.FONT_NUMBER_MEDIUM, text, Graphics.TEXT_JUSTIFY_LEFT);

        var numW = dc.getTextDimensions(text, Graphics.FONT_NUMBER_MEDIUM)[0];
        dc.drawText(50 + numW + 3, numY + 22, Graphics.FONT_SMALL, Units.nearUnit(dist as Float),
                    Graphics.TEXT_JUSTIFY_LEFT);

        var name = _state.nextTurnName();
        if (name != null) {
            dc.drawText(w - 6, top + ((Theme.BANNER_H - 14) / 2), Graphics.FONT_TINY, name,
                        Graphics.TEXT_JUSTIFY_RIGHT);
        }
    }

    //! Metric strip, option A: a 2x2 grid of live metrics over one quiet rail.
    //!
    //!   SPEED                 HEART . Z3
    //!   14.2                  148  [zone bar]
    //!   DISTANCE MI           GEAR
    //!   12.4 / 80.5           6
    //!   ------------------------------------
    //!   68.1 TO GO . ARRIVE 09:05 . 09:47
    //!
    //! Speed and heart are the pair that matter, so they take the top row.
    //! Everything time-shaped lands on the rail: those values are all answers
    //! to "when does this end", so they read as a set rather than as three
    //! cells competing with the grid above.
    //!
    //! Positions are vertical *centres*, not text-box tops. Reported font
    //! heights on this device include large internal leading -- THAI_HOT
    //! reports far more than its glyphs occupy -- so laying out from the top
    //! of the box puts everything in the wrong place. TEXT_JUSTIFY_VCENTER
    //! makes the layout independent of leading.
    private function _drawStrip(dc as Dc, w as Number, h as Number) as Void {
        var top = h - Theme.STRIP_H;
        var info = Activity.getActivityInfo();

        dc.setColor(Theme.PAPER, Theme.PAPER);
        dc.fillRectangle(0, top, w, Theme.STRIP_H);
        dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(0, top, w, top);

        var left = 6;
        var right = 150;

        // Vertical centres, tuned against a rendered screenshot rather than
        // computed. TEXT_JUSTIFY_VCENTER centres the text *box*, and these
        // fonts carry a lot of internal leading, so the glyphs do not sit where
        // the arithmetic says they will. The first pass spaced these evenly on
        // paper and came out visibly crowded between each label and its value.
        var lblA = top + 10;   // row 1 labels (right column only)
        var heroY = top + 30;  // speed
        var lblB = top + 60;   // row 2 labels
        var valB = top + 77;   // row 2 values
        var railRule = top + 94;
        var railY = top + 105;

        // -- top row: the two that matter ---------------------------------
        //
        // The speed unit sits beside the number rather than on a label line
        // above it. A 26.5 px hero plus a label row does not fit above the
        // second row without one crowding the other -- tried both, watched
        // both collide -- and unit-to-the-right is the instrument idiom
        // anyway. It also buys the hero the air a hero should have.
        var speed = _speed(info);
        _value(dc, left, heroY, speed, Theme.F_HERO);
        dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(left + dc.getTextWidthInPixels(speed, Theme.F_HERO) + 6, heroY + 7,
                    Theme.F_REF, Units.speedLabel(),
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var hr = _hrValue(info);
        _label(dc, right, lblA, _hrLabel(hr));
        _value(dc, right, top + 28, (hr == null) ? "--" : hr.toString(), Theme.F_MON);
        _hrZoneBar(dc, right, top + 38, 88, 13, hr);

        // -- second row ----------------------------------------------------
        _label(dc, left, lblB, "DISTANCE " + Units.longLabel());
        var ridden = _riddenMetres(info);
        _value(dc, left, valB, (ridden == null) ? "--" : Units.long(ridden as Float),
               Theme.F_MON);
        var total = _state.routeTotalDistance();
        if (total != null && ridden != null) {
            var vw = dc.getTextWidthInPixels(Units.long(ridden as Float), Theme.F_MON);
            dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
            dc.drawText(left + vw + 5, valB, Theme.F_REF,
                        "/ " + Units.long(total as Float),
                        Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        _label(dc, right, lblB, "GEAR");
        _value(dc, right, valB, _gear(info), Theme.F_MON);

        // -- the rail ------------------------------------------------------
        dc.setColor(Theme.RULE, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(0, railRule, w, railRule);
        dc.setColor(Theme.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(left, railY, Theme.F_REF, _rail(info),
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    //! Everything time-shaped, on one line. With a route: how much further, and
    //! when you finish. Without one: how long you have been out. The wall clock
    //! is always last -- it is the one genuinely ambient value on the panel.
    private function _rail(info as Activity.Info or Null) as String {
        var out = "";
        var rem = _state.distanceRemaining();
        if (rem != null) {
            out += Units.long(rem as Float) + " " + Units.longLabel() + " TO GO · ARRIVE "
                 + _eta() + " · ";
        } else {
            var el = _elapsed(info);
            if (el != null) { out += (el as String) + " ELAPSED · "; }
        }
        return out + _clock();
    }

    private function _elapsed(info as Activity.Info or Null) as String or Null {
        if (info == null || !(info has :timerTime) || info.timerTime == null) { return null; }
        var secs = (info.timerTime as Number) / 1000;
        var h = secs / 3600;
        var m = (secs % 3600) / 60;
        if (h > 0) { return h.format("%d") + ":" + m.format("%02d"); }
        return m.format("%d") + ":" + (secs % 60).format("%02d");
    }

    private function _label(dc as Dc, x as Number, cy as Number, text as String) as Void {
        dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, cy, Theme.F_LABEL, text,
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function _value(dc as Dc, x as Number, cy as Number, text as String,
                            font as Graphics.FontDefinition) as Void {
        dc.setColor(Theme.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, cy, font, text,
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // -- heart rate zones -------------------------------------------------
    //
    // Read once and cached: the profile does not change mid-ride, and this
    // runs inside a 1 Hz draw. Classification arguably belongs in core (see
    // KEV-73, which moves gear and heart behind RideState); it sits here for
    // now because the view already reads heart rate directly, so this is the
    // same existing boundary leak rather than a new one.

    private var _zones as Array<Number> or Null = null;
    private var _zonesRead as Boolean = false;

    private function _hrZones() as Array<Number> or Null {
        if (!_zonesRead) {
            _zonesRead = true;
            try {
                _zones = UserProfile.getHeartRateZones(UserProfile.HR_ZONE_SPORT_BIKING);
            } catch (e) {
                _zones = null;
            }
        }
        return _zones;
    }

    private function _hrValue(info as Activity.Info or Null) as Number or Null {
        if (info != null && (info has :currentHeartRate) && info.currentHeartRate != null) {
            return info.currentHeartRate as Number;
        }
        return (_demo && _fakeHr >= 0) ? _fakeHr : null;
    }

    //! 1-based zone, or null when we cannot say.
    private function _hrZoneOf(hr as Number or Null) as Number or Null {
        var z = _hrZones();
        if (hr == null || z == null || (z as Array).size() < 2) { return null; }
        var zones = z as Array<Number>;
        var i = zones.size() - 2;
        while (i > 0 && hr < zones[i]) { i -= 1; }
        return i + 1;
    }

    private function _hrLabel(hr as Number or Null) as String {
        var zone = _hrZoneOf(hr);
        return (zone == null) ? "HEART" : ("HEART · Z" + zone.toString());
    }

    //! One rectangle in the zone's colour, with a line showing position inside
    //! that zone. Two different questions, two channels -- and the number is
    //! still on screen, so colour is never the only carrier.
    private function _hrZoneBar(dc as Dc, x as Number, y as Number, w as Number,
                                barH as Number, hr as Number or Null) as Void {
        var zone = _hrZoneOf(hr);
        if (zone == null) {
            dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawRectangle(x, y, w, barH);
            return;
        }

        var zones = _hrZones() as Array<Number>;
        var lo = zones[zone - 1];
        var hi = zones[zone];
        var f = (hi > lo) ? ((hr as Number) - lo).toFloat() / (hi - lo).toFloat() : 0.0;
        if (f < 0.0) { f = 0.0; }
        if (f > 1.0) { f = 1.0; }

        dc.setColor(Theme.HR_ZONE[zone - 1] as Graphics.ColorType, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, y, w, barH);
        dc.setColor(Theme.INK, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawRectangle(x, y, w, barH);

        // The marker inverts on zone 5: a dark line on Garmin red is the one
        // pairing that loses contrast on an unlit panel.
        dc.setColor((zone >= 5) ? Theme.PAPER : Theme.INK, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        var mx = x + (w * f).toNumber();
        if (mx < x + 2) { mx = x + 2; }
        if (mx > x + w - 2) { mx = x + w - 2; }
        dc.drawLine(mx, y, mx, y + barH);
    }

    private function _riddenMetres(info as Activity.Info or Null) as Float or Null {
        if (info == null || !(info has :elapsedDistance)) { return null; }
        return info.elapsedDistance;
    }

    private function _ridden(info as Activity.Info or Null) as String {
        var m = _riddenMetres(info);
        if (m == null) { return "--"; }
        return Units.long(m as Float);
    }

    //! Always 24-hour, regardless of the device setting.
    private function _clock() as String {
        var t = System.getClockTime();
        return t.hour.format("%02d") + ":" + t.min.format("%02d");
    }

    // -- device values. Raw sensor reads and formatting only; anything derived
    //    belongs in core.

    private function _speed(info as Activity.Info or Null) as String {
        if (_demo && _fakeSpeed != null) { return Units.speed(_fakeSpeed as Float); }
        if (info == null || !(info has :currentSpeed) || info.currentSpeed == null) { return "--"; }
        return Units.speed(info.currentSpeed as Float);
    }

    //! Gear as a plain position number, 1-based. On a 1x drivetrain the cog
    //! index is what you actually think in; tooth counts are noise.
    private function _gear(info as Activity.Info or Null) as String {
        var index = null;
        if (info != null && (info has :rearDerailleurIndex)) {
            index = info.rearDerailleurIndex;
        }
        if (_demo && _fakeGear >= 0) { index = _fakeGear; }
        if (index == null) { return "--"; }
        return (index + 1).toString();
    }

    private function _eta() as String {
        var secs = _state.secondsRemaining();
        if (secs == null) { return "--"; }
        var at = Time.now().add(new Time.Duration(secs));
        var i = Time.Gregorian.info(at, Time.FORMAT_SHORT);
        return i.hour.format("%02d") + ":" + i.min.format("%02d");
    }
}
