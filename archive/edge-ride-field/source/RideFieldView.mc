import Toybox.Activity;
import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

//! Full-screen ride data field.
//!
//! Layout is four horizontal bands, and every band reads its metric from a
//! setting rather than a constant, so two riders can run the same build with
//! completely different screens.
class RideFieldView extends WatchUi.DataField {

    private var _est as Metrics.Estimator;

    private var _hero as Number = Metrics.DIST_REMAINING;
    private var _pairL as Number = Metrics.ETA;
    private var _pairR as Number = Metrics.SPEED;
    private var _s1 as Number = Metrics.HEART_RATE;
    private var _s2 as Number = Metrics.GEAR;
    private var _s3 as Number = Metrics.CLOCK;
    private var _showProgress as Boolean = true;
    private var _force24 as Boolean = true;

    private var _ridden as Float or Null = null;
    private var _remaining as Float or Null = null;

    public function initialize() {
        DataField.initialize();
        _est = new Metrics.Estimator();
        reloadConfig();
    }

    //! Pull every slot assignment out of app properties. Called at startup and
    //! whenever settings change on the phone.
    public function reloadConfig() as Void {
        _hero  = _prop("slotHero", Metrics.DIST_REMAINING);
        _pairL = _prop("slotPairL", Metrics.ETA);
        _pairR = _prop("slotPairR", Metrics.SPEED);
        _s1    = _prop("slotStrip1", Metrics.HEART_RATE);
        _s2    = _prop("slotStrip2", Metrics.GEAR);
        _s3    = _prop("slotStrip3", Metrics.CLOCK);
        _showProgress = _propBool("showProgress", true);
        _force24      = _propBool("force24Hour", true);
    }

    private function _prop(key as String, fallback as Number) as Number {
        var v = Application.Properties.getValue(key);
        return (v instanceof Lang.Number) ? v : fallback;
    }

    private function _propBool(key as String, fallback as Boolean) as Boolean {
        var v = Application.Properties.getValue(key);
        return (v instanceof Lang.Boolean) ? v : fallback;
    }

    public function compute(info as Activity.Info) as Void {
        _est.update(info);
        _ridden = info.elapsedDistance;
        _remaining = Metrics.distToDest(info);
    }

    public function onUpdate(dc as Dc) as Void {
        var info = Activity.getActivityInfo();
        var dark = (getBackgroundColor() == Graphics.COLOR_BLACK);
        var ink = dark ? Graphics.COLOR_WHITE : Graphics.COLOR_BLACK;
        var muted = dark ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_DK_GRAY;

        dc.setColor(getBackgroundColor(), getBackgroundColor());
        dc.clear();

        if (info == null) { return; }

        var w = dc.getWidth();
        var h = dc.getHeight();
        var pad = Theme.PAD;

        var heroBottom = (h * 42) / 100;
        var barBottom  = _showProgress ? heroBottom + 14 : heroBottom;
        var pairBottom = (h * 72) / 100;

        _drawCell(dc, info, _hero, pad, 0, w - (pad * 2), heroBottom, Theme.F_HERO, ink, muted);

        if (_showProgress) {
            _drawProgress(dc, pad, heroBottom + 2, w - (pad * 2), ink, muted);
        }

        var half = (w - (pad * 2)) / 2;
        _drawCell(dc, info, _pairL, pad, barBottom, half, pairBottom - barBottom, Theme.F_PAIR, ink, muted);
        _drawCell(dc, info, _pairR, pad + half, barBottom, half, pairBottom - barBottom, Theme.F_PAIR, ink, muted);

        dc.setColor(muted, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        dc.drawLine(pad, pairBottom, w - pad, pairBottom);

        var third = (w - (pad * 2)) / 3;
        _drawCell(dc, info, _s1, pad, pairBottom, third, h - pairBottom, Theme.F_STRIP, ink, muted);
        _drawCell(dc, info, _s2, pad + third, pairBottom, third, h - pairBottom, Theme.F_STRIP, ink, muted);
        _drawCell(dc, info, _s3, pad + (third * 2), pairBottom, third, h - pairBottom, Theme.F_STRIP, ink, muted);
    }

    //! One metric cell: small letterspaced label above, value below, left aligned
    //! so the eye always lands in the same place regardless of digit count.
    private function _drawCell(dc as Dc, info as Activity.Info, id as Number,
                               x as Number, y as Number, w as Number, h as Number,
                               font as Graphics.FontDefinition,
                               ink as Graphics.ColorType, muted as Graphics.ColorType) as Void {
        if (id == Metrics.NONE) { return; }

        dc.setColor(muted, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y + 2, Theme.F_LABEL, Metrics.label(id), Graphics.TEXT_JUSTIFY_LEFT);

        var labelH = dc.getFontHeight(Theme.F_LABEL);
        dc.setColor(ink, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y + labelH, font,
                    Metrics.value(id, info, _est, _force24),
                    Graphics.TEXT_JUSTIFY_LEFT);
    }

    //! Ride progress: distance ridden and distance remaining as one element
    //! rather than two competing numbers.
    private function _drawProgress(dc as Dc, x as Number, y as Number, w as Number,
                                   ink as Graphics.ColorType, muted as Graphics.ColorType) as Void {
        if (_ridden == null || _remaining == null) { return; }
        var total = _ridden + _remaining;
        if (total <= 0) { return; }

        var frac = _ridden / total;
        if (frac < 0.0) { frac = 0.0; }
        if (frac > 1.0) { frac = 1.0; }

        dc.setColor(muted, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, y, w, 6);
        dc.setColor(ink, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, y, (w * frac).toNumber(), 6);
    }
}
