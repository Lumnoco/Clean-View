import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

//! A Modular-style face for the Venu 4, built always-on first.
//!
//! Garmin constrains AMOLED ambient mode far harder than Apple does: one update
//! a minute, and no more than ~10% of the display's luminance may be lit. So
//! this is really two faces -- a dense modular layout awake, and a sparse
//! skeleton asleep -- rather than one design that dims.
class ModularFaceView extends WatchUi.WatchFace {

    const LABEL_FONT = Graphics.FONT_XTINY;
    const VALUE_FONT = Graphics.FONT_SMALL;
    const TIME_FONT  = Graphics.FONT_NUMBER_MEDIUM;
    const GUTTER     = 8;

    private var _lowPower as Boolean = false;

    private var _topL as Number = FaceData.DATE;
    private var _topR as Number = FaceData.BATTERY;
    private var _botL as Number = FaceData.HEART_RATE;
    private var _botR as Number = FaceData.STEPS;
    private var _accent as Graphics.ColorType = Graphics.COLOR_BLUE;
    private var _showSeconds as Boolean = true;

    public function initialize() {
        WatchFace.initialize();
        reloadConfig();
    }

    public function reloadConfig() as Void {
        _topL = _prop("slotTopL", FaceData.DATE);
        _topR = _prop("slotTopR", FaceData.BATTERY);
        _botL = _prop("slotBotL", FaceData.HEART_RATE);
        _botR = _prop("slotBotR", FaceData.STEPS);
        _showSeconds = _propBool("showSeconds", true);
        _accent = _accentColor(_prop("accent", 0));
    }

    function _prop(key as String, fallback as Number) as Number {
        var v = Application.Properties.getValue(key);
        return (v instanceof Lang.Number) ? v : fallback;
    }

    function _propBool(key as String, fallback as Boolean) as Boolean {
        var v = Application.Properties.getValue(key);
        return (v instanceof Lang.Boolean) ? v : fallback;
    }

    function _accentColor(i as Number) as Graphics.ColorType {
        switch (i) {
            case 1: return Graphics.COLOR_GREEN;
            case 2: return Graphics.COLOR_ORANGE;
            case 3: return Graphics.COLOR_RED;
            case 4: return Graphics.COLOR_WHITE;
        }
        return Graphics.COLOR_BLUE;
    }

    public function onEnterSleep() as Void {
        _lowPower = true;
        WatchUi.requestUpdate();
    }

    public function onExitSleep() as Void {
        _lowPower = false;
        WatchUi.requestUpdate();
    }

    public function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        if (_lowPower) {
            _drawAmbient(dc);
        } else {
            _drawActive(dc);
        }
    }

    //! Awake: two complication rows framing the time.
    //!
    //! Laid out symmetrically about the centre and derived from measured font
    //! heights. On a 454px circle this puts every band 174px from centre, well
    //! inside the 219px usable radius -- near the top and bottom of a round
    //! display the chord narrows to under 100px and cannot hold text at all,
    //! which is what killed the earlier date band and wide module.
    function _drawActive(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var cy = h / 2;
        var r = (w / 2) - 8;

        var t = System.getClockTime();

        var labelH = dc.getFontHeight(LABEL_FONT);
        var valueH = dc.getFontHeight(VALUE_FONT);
        var modH = labelH + valueH;
        var timeH = dc.getFontHeight(TIME_FONT);

        var topRowY = cy - (timeH / 2) - GUTTER - modH;
        var botRowY = cy + (timeH / 2) + GUTTER;

        _drawRow(dc, topRowY, modH, cx, cy, r, _topL, _topR);

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cy, TIME_FONT, _hhmm(t),
                    Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        _drawRow(dc, botRowY, modH, cx, cy, r, _botL, _botR);

        // Seconds as a rim arc rather than a number: no layout conflict, and it
        // reads as motion rather than as another thing to parse.
        if (_showSeconds) {
            dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(4);
            var sweep = 90 - ((t.sec * 360) / 60);
            dc.drawArc(cx, cy, (w / 2) - 3, Graphics.ARC_CLOCKWISE, 90, sweep);
        }
    }

    //! Two modules side by side, clipped to the circle at this height.
    function _drawRow(dc as Dc, y as Number, modH as Number, cx as Number, cy as Number,
                      r as Number, left as Number, right as Number) as Void {
        var half = _halfWidth(r, _maxDy(y, modH, cy));
        var gap = 10;
        var modW = ((half * 2) - gap) / 2;
        if (modW <= 20) { return; }
        _drawModule(dc, cx - half, y, modW, modH, left);
        _drawModule(dc, cx + (gap / 2), y, modW, modH, right);
    }

    //! Distance from the vertical centre to whichever edge of the band is
    //! further out -- the narrowest point the band has to fit inside.
    function _maxDy(y as Number, bandH as Number, cy as Number) as Number {
        var top = (y - cy).abs();
        var bottom = ((y + bandH) - cy).abs();
        return (top > bottom) ? top : bottom;
    }

    //! Half-chord of the display circle at a given vertical offset.
    function _halfWidth(r as Number, dy as Number) as Number {
        var v = (r * r) - (dy * dy);
        if (v <= 0) { return 0; }
        return Math.sqrt(v).toNumber();
    }

    //! Asleep: time only, thin, plus one accent tick. Everything else is off,
    //! which is what keeps us inside the ambient luminance budget.
    function _drawAmbient(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var t = System.getClockTime();

        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h / 2, TIME_FONT, _hhmm(t),
                    Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle((w / 2) - 16, (h * 76) / 100, 32, 3);
    }

    //! One complication module. The frame is deliberately dim: the modules are
    //! the monitoring tier, and should never compete with the time.
    function _drawModule(dc as Dc, x as Number, y as Number, w as Number, h as Number, id as Number) as Void {
        if (id == FaceData.NONE) { return; }

        var labelH = dc.getFontHeight(LABEL_FONT);
        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, LABEL_FONT, FaceData.label(id), Graphics.TEXT_JUSTIFY_LEFT);

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y + labelH, VALUE_FONT, FaceData.value(id), Graphics.TEXT_JUSTIFY_LEFT);
    }

    function _hhmm(t as System.ClockTime) as String {
        var h = t.hour;
        if (!System.getDeviceSettings().is24Hour) {
            h = h % 12;
            if (h == 0) { h = 12; }
        }
        return h.format("%02d") + ":" + t.min.format("%02d");
    }
}
