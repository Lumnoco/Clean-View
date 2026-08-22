import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;

//! The climb panel: a 44px band overlaying the bottom of the map.
//!
//! Deliberately not ClimbPro. Garmin takes the whole screen, hides heart rate
//! and drops you out of the map — you lose navigation exactly when a wrong turn
//! on a climb costs most. Here the radar ribbon, turn banner and all six
//! metrics stay put, and the only thing spent is the map's lower edge, which
//! with a position-centred map is the ground already behind you.
//!
//! It overlays rather than shrinks the map so the map never rescales when a
//! climb starts or ends. A jumping map mid-climb is disorienting.
module ClimbStrip {

    const H = 44;
    const WARN_H = 18;   // the "climb coming" variant, same position
    const TEXT_H = 16;
    const COLS = 4;      // pixels per profile column; 4 keeps redraw cheap

    //! Gradient bands, monotonically heavier so severity reads on a
    //! transflective panel without relying on hue alone.
    function bandColor(grade as Float) as Graphics.ColorType {
        if (grade >= 12.0) { return Graphics.COLOR_RED; }
        if (grade >= 8.0)  { return Graphics.COLOR_ORANGE; }
        if (grade >= 4.0)  { return Graphics.COLOR_DK_GRAY; }
        return Graphics.COLOR_LT_GRAY;
    }

    //! @param bottom y of the strip's lower edge (the map's bottom)
    //! @param warnAt metres before a climb to start warning; 0 disables
    function draw(dc as Dc, w as Number, bottom as Number,
                  state as Core.RideState, warnAt as Number) as Void {
        var climb = state.currentClimb();
        if (climb != null) {
            _drawPanel(dc, w, bottom, state, climb);
            return;
        }
        _drawWarning(dc, w, bottom, state, warnAt);
    }

    function _drawPanel(dc as Dc, w as Number, bottom as Number,
                        state as Core.RideState, climb as Core.Climb) as Void {
        var top = bottom - H;
        _base(dc, w, top, H);
        _drawNumbers(dc, w, top, state);
        _drawProfile(dc, w, top + TEXT_H, H - TEXT_H, climb, state.climbProgress());
    }

    //! A climb ahead, while there is still time to act on it -- eat, drink,
    //! shift. This is the moment ClimbPro says nothing at all, and it is
    //! arguably worth more than anything it shows once you are already on the
    //! climb and committed.
    function _drawWarning(dc as Dc, w as Number, bottom as Number,
                          state as Core.RideState, warnAt as Number) as Void {
        if (warnAt <= 0) { return; }

        var away = state.distanceToNextClimb();
        var next = state.nextClimb();
        if (away == null || next == null || away > warnAt) { return; }

        var top = bottom - WARN_H;
        _base(dc, w, top, WARN_H);

        dc.setColor(Theme.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(6, top + 2, Graphics.FONT_XTINY,
                    "CLIMB " + _distance(away), Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawText(w - 6, top + 2, Graphics.FONT_XTINY,
                    next.avgGrade.format("%.1f") + "%  " + next.ascent.format("%d") + " m",
                    Graphics.TEXT_JUSTIFY_RIGHT);
    }

    //! Panel background and its hairline top rule. 1px, matching the map's
    //! lower edge rather than the heavier rule under the metric strip.
    function _base(dc as Dc, w as Number, top as Number, h as Number) as Void {
        dc.setColor(Theme.PAPER, Theme.PAPER);
        dc.fillRectangle(0, top, w, h);
        dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        dc.drawLine(0, top, w, top);
    }

    //! Distance to summit, current gradient, ascent remaining. No labels: a
    //! climb profile sits directly beneath them, so the context is unambiguous
    //! and a label row would cost height we do not have.
    function _drawNumbers(dc as Dc, w as Number, top as Number, state as Core.RideState) as Void {
        var toGo = state.climbDistanceRemaining();
        var grade = state.currentGrade();
        var ascent = state.climbAscentRemaining();

        dc.setColor(Theme.INK, Graphics.COLOR_TRANSPARENT);

        var left = (toGo == null) ? "--" : _distance(toGo);
        dc.drawText(6, top + 1, Graphics.FONT_XTINY, left, Graphics.TEXT_JUSTIFY_LEFT);

        var mid = (grade == null) ? "--" : grade.format("%.1f") + "%";
        dc.drawText(w / 2, top + 1, Graphics.FONT_XTINY, mid, Graphics.TEXT_JUSTIFY_CENTER);

        var right = (ascent == null) ? "--" : ascent.format("%d") + " m";
        dc.drawText(w - 6, top + 1, Graphics.FONT_XTINY, right, Graphics.TEXT_JUSTIFY_RIGHT);
    }

    //! Follows the device's unit setting, since a rider who thinks in miles
    //! should be warned in miles.
    function _distance(m as Float) as String {
        if (System.getDeviceSettings().distanceUnits == System.UNIT_METRIC) {
            if (m >= 1000.0) { return (m / 1000.0).format("%.1f") + " km"; }
            return m.format("%d") + " m";
        }
        var miles = m / 1609.344;
        if (miles >= 0.1) { return miles.format("%.1f") + " mi"; }
        return (m * 3.28084).format("%d") + " ft";
    }

    //! The whole climb, not just what is left: you get progress and what is
    //! coming from one glyph. Colour is what makes it useful — a monochrome
    //! silhouette says a climb exists, colour says the 12% ramp is at two
    //! thirds and it eases after, which is what decides whether you shift now.
    function _drawProfile(dc as Dc, w as Number, top as Number, h as Number,
                          climb as Core.Climb, progress as Float or Null) as Void {
        var grades = climb.grades;
        var elevs = climb.elevations;
        var n = grades.size();
        if (n == 0 || elevs.size() < 2) { return; }

        var base = climb.startElevation;
        var rise = climb.summitElevation - base;
        if (rise < 1.0) { rise = 1.0; }

        var bottom = top + h;

        // Sample across the strip rather than per profile entry, so the cost is
        // fixed however long the climb is.
        for (var x = 0; x < w; x += COLS) {
            var i = (x * n) / w;
            if (i >= n) { i = n - 1; }

            var e = elevs[i];
            var frac = (e - base) / rise;
            if (frac < 0.0) { frac = 0.0; }
            if (frac > 1.0) { frac = 1.0; }

            // Floor of 3px so the early, flat part of a climb is still a
            // visible bar rather than nothing.
            var barH = 3 + ((h - 3) * frac).toNumber();

            dc.setColor(bandColor(grades[i]), Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x, bottom - barH, COLS - 1, barH);
        }

        if (progress != null) {
            var px = (w * progress).toNumber();
            if (px > w - 3) { px = w - 3; }
            dc.setColor(Theme.INK, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(px, top, 3, h);
        }
    }
}
