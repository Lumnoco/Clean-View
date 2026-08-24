import Toybox.Activity;
import Toybox.UserProfile;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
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

    //! How far ahead the band goes loud. STATUS.md lists "is 500 m the right
    //! lead" as an open field-test question, so it is a named constant rather
    //! than a literal buried in a comparison.
    //! How far out the direction band goes loud. A property rather than a
    //! constant because "is 500 m the right lead" is an open field-test
    //! question (KEV-47, KEV-96), and an answer that needs a rebuild and a
    //! sideload to try is an answer nobody tries. Default unchanged.
    private var _bannerLeadM as Float = 500.0;

    //! Full scale of the radar band, metres. A Varia reports to roughly this;
    //! anything further back pins to the left edge rather than falling off it.
    private const RADAR_RANGE_M = 140.0;

    private var _state as Core.RideState;
    private var _recorder as RideRecorder;
    private var _climbWarnAt as Number = 805;
    private var _status as String or Null = null;
    private var _statusKind as Number = 0;
    private var _polyVersion as Number = -1;

    //! Demo stand-ins. Set only when DemoRide.enabled(), and every read of them
    //! is additionally gated on _demo: a made-up number must not be able to
    //! reach the screen unmarked by any route through this class.
    private var _demo as Boolean = false;
    private var _fakeSpeed as Float or Null = null;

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


    public function setFakeSpeed(mps as Float or Null) as Void {
        _fakeSpeed = mps;
    }

    public function setBannerLeadAt(metres as Number) as Void {
        if (metres > 0) { _bannerLeadM = metres.toFloat(); }
    }

    public function setClimbWarnAt(metres as Number) as Void {
        _climbWarnAt = metres;
    }

    //! What kind of thing the status pill is saying.
    //!
    //! Failure and progress used to be styled identically -- `NO ROUTE PROXY`
    //! and `LOADING ROUTES` were the same blue -- so the one element that
    //! distinguishes a broken first run from a normal one did not distinguish
    //! itself. Since KEV-93 removed the automatic picker, this pill is the
    //! *only* thing reporting route state, which makes that worse rather than
    //! cosmetic (KEV-90).
    enum StatusKind {
        STATUS_PROGRESS = 0,   // transient and expected: downloading, building
        STATUS_READY    = 1,   // settled and fine: routes available, cached
        STATUS_FAILURE  = 2    // something did not work and will not fix itself
    }

    //! Transient message shown where the recording state normally sits: route
    //! downloads, proxy errors. Null clears it.
    public function setStatus(text as String or Null, kind as Number) as Void {
        _status = text;
        _statusKind = kind;
        // Guarded: setStatus can be called before the view is on screen, and a
        // repaint request at that point is not valid.
        try {
            WatchUi.requestUpdate();
        } catch (e) {
        }
    }

    private function _statusColor() as Graphics.ColorType {
        if (_statusKind == STATUS_FAILURE) { return Theme.DANGER; }
        if (_statusKind == STATUS_READY) { return Theme.CLEAR; }
        return Theme.ACCENT;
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

    //! Radar band across the top edge.
    //!
    //! Colour alone used to carry all four states, which rule 5 forbids and
    //! which fails hardest on exactly the pair that matters: on an unlit panel
    //! DK_GREEN and DK_GRAY sit close in luminance, so "checked, clear" and
    //! "no sensor reporting" -- the two `docs/core-api.md` works hardest to
    //! keep apart -- were the two most easily confused on screen.
    //!
    //! So height, fill and continuity carry the state and colour reinforces
    //! it. Desaturate these four and they are still 4px solid, an outlined
    //! 8px track, an outlined 12px track, and a broken line.
    private function _drawRadarRibbon(dc as Dc, w as Number) as Void {
        var level = _worstThreat();

        dc.setColor(Theme.PAPER, Theme.PAPER);
        dc.fillRectangle(0, 0, w, Theme.RADAR_H);

        // Nothing reporting. Broken, not solid -- a dashed line reads as
        // absence even in greyscale, where a grey bar reads as a state.
        if (level < 0) {
            dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            var y = Theme.RADAR_H / 2;
            for (var x = 0; x < w; x += 10) {
                dc.drawLine(x, y, x + 4, y);
            }
            return;
        }

        // Checked and clear: the quietest thing on the panel, and the state
        // you are in for hours.
        if (level == Core.THREAT_NONE) {
            dc.setColor(Theme.CLEAR, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(0, 4, w, 4);
            return;
        }

        var fast = (level == Core.THREAT_FAST);
        var color = fast ? Theme.DANGER : Theme.WARN;
        var h = fast ? Theme.RADAR_H : 8;

        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawRectangle(0, 0, w, h);

        // One mark per vehicle, placed by range: left is far back, right is on
        // your wheel. The nearer one is drawn wider as well as further right,
        // so distance survives being read in peripheral vision.
        var targets = _state.radarTargets();
        for (var i = 0; i < targets.size(); i += 1) {
            var t = targets[i];
            var f = 1.0 - ((t.range / RADAR_RANGE_M).toFloat());
            if (f < 0.0) { f = 0.0; }
            if (f > 1.0) { f = 1.0; }
            var mw = 8 + (8 * f).toNumber();
            var mx = ((w - mw) * f).toNumber();
            dc.fillRectangle(mx, 0, mw, h);
        }
    }

    //! Highest threat among all reported vehicles, or -1 when the radar is
    //! silent (no sensor). Worst-case wins: one fast car matters more than
    //! three slow ones.
    private function _worstThreat() as Number {
        var worst = _state.radarWorst();
        if (worst != null) { return worst; }
        // No radar reporting: -1, which the ribbon paints as broken dashes
        // rather than green. The demo used to override this with a painted
        // threat level, which meant this branch -- and the dashes -- could not
        // be reached with the demo on, so the state went unrendered for months
        // (KEV-86). The demo now feeds Core.Radar itself and goes genuinely
        // silent for part of its cycle.
        return -1;
    }

    //! The pill stack, top-left of the map: the things that are wrong, or not
    //! what they appear, in the order you would want to hear them.
    //!
    //! Dark cockpit, and the stakes are asymmetric: believing you are recording
    //! when you are not costs you the ride, while the reverse costs nothing. So
    //! silence means recording, and anything else is loud.
    //! Reserved slots, not a stack.
    //!
    //! These used to pack: each pill drawn took the next row, so the
    //! off-course pill sat at row 0 or row 1 depending on whether a status
    //! message happened to be up. Glance-reading is muscle memory for
    //! location, and the pill that moves under you is the one you most need
    //! to find without hunting.
    private function _drawPills(dc as Dc) as Void {

        // A status message outranks the recording state: it is transient, and
        // it is what the rider is waiting on. They share a row because they are
        // never both worth the space.
        if (_status != null) {
            _pill(dc, _status as String, _statusColor(), 0);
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

            _pill(dc, text, color, 0);
        }

        // Row 1 was the off-course pill. It has the direction band now -- see
        // _drawOffCourseBand -- and saying it twice would only cost map. The
        // row stays reserved rather than being reclaimed: DEMO does not move
        // up to fill it, for the same reason the pills stopped packing.

        // Never let made-up numbers go unlabelled. This is the only thing on
        // screen that is louder than it looks important, and deliberately: the
        // rest of the screen is lying while it is up.
        if (_demo) {
            _pill(dc, "DEMO", Theme.WARN, 2);
        }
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

    //! The direction band. Present for the whole ride whenever a route is
    //! loaded, and absent for the whole ride when one is not.
    //!
    //! It used to hide itself beyond 500 m, which left 16% of the panel blank
    //! for roughly 95% of a ride. That was a misreading of dark cockpit: rule 6
    //! is about *alerts*, not instruments. An altimeter is not hidden until you
    //! are near terrain. A band that appears and disappears also works against
    //! position constancy harder than a permanently-occupied one does.
    //!
    //! So emphasis is graded instead of presence. Far from a turn it is quiet
    //! -- ink on paper, the same weight as the rest of the screen. Inside the
    //! lead distance it inverts, which is what makes it register in peripheral
    //! vision at the moment it matters.
    //!
    //! No route means no turns for the whole session, so the band is not drawn
    //! at all. Loading a route mid-ride brings it back -- a page may
    //! re-configure on an explicit rider action, never on ambient data.
    //!
    //! Off course pre-empts all of it. The band grades emphasis by how close
    //! the next turn is, but that grading only means anything while you are on
    //! the route: off the route the next cue is not yours to follow, so there
    //! is no quiet off-course state and no far-out one. It is an alert, and
    //! rule 6 says an alert announces itself.
    private function _drawBanner(dc as Dc, w as Number) as Void {
        if (!_state.hasRoute()) { return; }
        if (_state.isOffCourse()) {
            _drawOffCourseBand(dc, w);
            return;
        }

        var dist = _state.nextTurnDistance();
        var near = (dist != null) && ((dist as Float) <= _bannerLeadM);

        var top = Theme.RADAR_H;
        var ink = near ? Theme.PAPER : Theme.INK;
        var quiet = near ? Theme.RULE : Theme.MUTED;

        dc.setColor(near ? Theme.INK : Theme.PAPER, near ? Theme.INK : Theme.PAPER);
        dc.fillRectangle(0, top, w, Theme.BANNER_H);
        if (!near) {
            dc.setColor(Theme.MUTED, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawLine(0, top + Theme.BANNER_H, w, top + Theme.BANNER_H);
        }

        dc.setColor(quiet, Graphics.COLOR_TRANSPARENT);
        dc.drawText(6, top + 9, Theme.F_LABEL, "NEXT TURN",
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        TurnArrow.draw(dc, 6, top + 16, 28, _state.nextTurnType(), ink);

        // Distance, then its unit alongside -- same idiom as the speed hero.
        var text = (dist == null) ? "--" : Units.nearValue(dist as Float);
        dc.setColor(ink, Graphics.COLOR_TRANSPARENT);
        dc.drawText(44, top + 34, Theme.F_MON, text,
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        var used = 44 + dc.getTextWidthInPixels(text, Theme.F_MON) + 4;
        if (dist != null) {
            dc.setColor(quiet, Graphics.COLOR_TRANSPARENT);
            dc.drawText(used, top + 38, Theme.F_REF, Units.nearUnit(dist as Float),
                        Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            used += dc.getTextWidthInPixels(Units.nearUnit(dist as Float), Theme.F_REF) + 6;
        }

        // Right-justified with no truncation, the street name runs straight
        // into the distance -- "Old Stagecoach Road" is 19 characters against
        // roughly an 18-character budget. Measure and clip.
        var name = _state.nextTurnName();
        if (name != null) {
            dc.setColor(ink, Graphics.COLOR_TRANSPARENT);
            dc.drawText(w - 6, top + 24, Theme.F_REF, _fit(dc, name as String, w - 6 - used),
                        Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        _drawThen(dc, w, top, quiet);
    }

    //! The turn after the next one, on its own quiet line.
    //!
    //! "Left, then immediate right" is ordinary on gravel, and a banner that
    //! shows only the left lets you commit to the junction with half the
    //! instruction. Deliberately drawn at label weight: it is context for the
    //! decision you are about to make, not the decision itself, and it must
    //! never compete with the manoeuvre you are actually at.
    private function _drawThen(dc as Dc, w as Number, top as Number,
                               quiet as Graphics.ColorType) as Void {
        var d = _state.turnAfterNextDistance();
        var t = _state.turnAfterNextType();
        if (d == null || t == Core.TURN_NONE) { return; }

        var text = Units.nearValue(d as Float) + " " + Units.nearUnit(d as Float);
        dc.setColor(quiet, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w - 6, top + 42, Theme.F_LABEL, text,
                    Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);

        var tw = dc.getTextWidthInPixels(text, Theme.F_LABEL);
        TurnArrow.draw(dc, w - 6 - tw - 18, top + 36, 13, t, quiet);

        dc.drawText(w - 6 - tw - 22, top + 42, Theme.F_LABEL, "THEN",
                    Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    //! Off course, at the size the alert deserves.
    //!
    //! This was a corner pill drawn wholly in F_LABEL -- the smallest type in
    //! the codebase, over a busy map, for the alert `Alerts.mc` calls the most
    //! important in the app. KEV-49 then measured that this hardware has no
    //! vibration motor, so sound and the screen are the only two channels and
    //! the audible one is unproven under wind. There is no rerouting on this
    //! platform either: noticing is the entire mechanism that stops you riding
    //! the wrong way, and it does not survive being said in the label tier.
    //!
    //! So it takes the whole band, inverted red -- distinct from the turn
    //! band's inverted black, which is routine. Rule 5 still holds: on a
    //! sunlit MIP panel the full-bleed inversion and the type sizes are what
    //! carry it, and the colour only says which kind of band this is.
    //!
    //! The distance keeps the turn distance's exact anchor and tier, so the
    //! digits do not move as you go off course -- only their meaning changes.
    //! The word takes the street-name and THEN space, which is free here,
    //! stacked onto two lines: a taller, heavier block than one line, and far
    //! narrower, so it cannot reach the number.
    //!
    //! Direction is said twice on purpose. The dart is the pre-attentive read
    //! but is only true while the map is north-up; the compass point stays
    //! true while you turn round looking for the junction you missed, and
    //! survives a rider who never worked out which way the map faces. The
    //! bearing is absolute because core reports it that way -- the UI does not
    //! compute ride state.
    private function _drawOffCourseBand(dc as Dc, w as Number) as Void {
        var top = Theme.RADAR_H;

        dc.setColor(Theme.DANGER, Theme.DANGER);
        dc.fillRectangle(0, top, w, Theme.BANNER_H);

        dc.setColor(Theme.PAPER, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w - 6, top + 16, Theme.F_REF, "OFF",
                    Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(w - 6, top + 38, Theme.F_REF, "COURSE",
                    Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);

        // Same x, same centre, same tier as the turn band's distance.
        var d = _state.offCourseDistance();
        var text = (d == null) ? "--" : Units.nearValue(d as Float);
        dc.drawText(44, top + 34, Theme.F_MON, text,
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        var used = 44 + dc.getTextWidthInPixels(text, Theme.F_MON) + 4;

        if (d != null) {
            var unit = Units.nearUnit(d as Float);
            dc.drawText(used, top + 38, Theme.F_REF, unit,
                        Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            used += dc.getTextWidthInPixels(unit, Theme.F_REF) + 8;
        }

        // Nothing at all rather than a confident wrong direction. KEV-65 clears
        // the off-course state when the fix drops; this is the same instinct one
        // layer out.
        var b = _state.bearingToRoute();
        if (b == null) { return; }

        dc.drawText(used, top + 38, Theme.F_REF, _compass(b as Float),
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // The dart sits in the turn arrow's column and is drawn larger than it,
        // because here there is no label above it to share the space with.
        // Centred at 22 with a half-height of 18, so the shape stays inside
        // the arrow column at every rotation: at cx 20 with h 20 it reached
        // x = 0 exactly and clipped against the screen edge -- seen rendering
        // it, not derived.
        _bearingArm(dc, 22, top + 26, 36, b as Float);
    }

    //! A dart pointing along an absolute compass bearing, north up, centred on
    //! (cx, cy). Rotated by hand because there is no transform to hand:
    //! fillPolygon takes points, so the points are what we rotate.
    private function _bearingArm(dc as Dc, cx as Number, cy as Number, size as Number,
                                 bearing as Float) as Void {
        var rad = bearing.toDouble() * Math.PI / 180.0;
        var s = Math.sin(rad);
        var c = Math.cos(rad);
        var h = size / 2.0;

        // Tip, right barb, tail notch, left barb, in a north-up frame whose y
        // grows downward as the screen's does.
        //
        // The barbs are deliberately much closer in than the tip. They used to
        // sit at 0.66h across and 0.72h back -- 0.98h from the centre against
        // the tip's 1.0h -- and a shape with three spikes of equal length does
        // not point anywhere: rendered, it read as a trefoil, and at an oblique
        // bearing you could not tell which spike was the front. At 0.45h and
        // 0.55h the tip is 40% longer than either barb and the direction is
        // unambiguous at a glance, which is the entire job of this thing.
        var pts = [[0.0, -h], [h * 0.45, h * 0.55], [0.0, h * 0.12], [-h * 0.45, h * 0.55]];
        var out = [[0, 0], [0, 0], [0, 0], [0, 0]];
        for (var i = 0; i < 4; i += 1) {
            var px = pts[i][0];
            var py = pts[i][1];
            out[i] = [(cx + (c * px) - (s * py)).toNumber(),
                      (cy + (s * px) + (c * py)).toNumber()];
        }

        dc.setColor(Theme.PAPER, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(out);
    }

    //! Trim to fit, with an ellipsis. Measured rather than assumed: character
    //! budgets are a guess and this font is not fixed width.
    //!
    //! Bounded on every side, because this runs inside a 1 Hz draw and a
    //! runaway loop here would take the watchdog with it. `substring` is
    //! nullable in Monkey C, so its result is checked rather than cast.
    //! Kept as a one-line forward to TextFit, which is where the loop lives so
    //! a test can reach it (KEV-95).
    private function _fit(dc as Dc, text as String, avail as Number) as String {
        return TextFit.clip(dc, text, avail, Theme.F_REF);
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

        // The zone bar sits *beside* the number, not under it. Stacked, the
        // two collided twice at different offsets: TEXT_JUSTIFY_VCENTER
        // centres the text box and these glyphs sit low inside it, so the gap
        // that measures right on paper renders as an underline. Alongside, the
        // collision is not a tuning problem any more -- it cannot happen.
        // It also puts this row on the same baseline as DISTANCE opposite.
        // The bar is anchored to the right margin, not offset from the number.
        //
        // It used to sit at right + 42, which is wide enough for two digits: at
        // 148 -- an ordinary riding heart rate -- it was drawn over the 8.
        // Measuring the number and starting the bar after it fixes that but
        // then runs off the panel, and shrinking it to fit makes the bar change
        // length as the heart rate crosses 100. A bar anchored to the margin
        // cannot do either: it is always in the same place at the same size,
        // which is what KEV-88 asks of anything a rider finds by muscle memory.
        // The number grows leftward from its own anchor, and at three digits
        // there is still a gap.
        var hr = _hrValue(info);
        var hrText = (hr == null) ? "--" : hr.toString();
        _label(dc, right, lblA, _hrLabel(hr));
        _value(dc, right, heroY, hrText, Theme.F_MON);
        var barW = 38;
        _hrZoneBar(dc, dc.getWidth() - 6 - barW, heroY - 6, barW, 12, hr);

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
        dc.drawText(left, railY, Theme.F_REF, _rail(dc, info, w - left - 4),
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    //! Everything time-shaped, on one line. With a route: how much further,
    //! and when you finish. Without one: how long you have been out. The wall
    //! clock is always last -- it is the one genuinely ambient value here.
    //!
    //! Built as a ladder of progressively shorter forms rather than one string,
    //! because at 246 px the full version does not fit and a clipped line
    //! silently loses whatever sits at the right end. Dropping a word is
    //! honest; running off the edge is not.
    private function _rail(dc as Dc, info as Activity.Info or Null,
                           avail as Number) as String {
        var clock = _clock();
        var rem = _state.distanceRemaining();

        if (rem == null) {
            var el = _elapsed(info);
            if (el == null) { return clock; }
            return _widest(dc, avail, [
                (el as String) + " ELAPSED · " + clock,
                (el as String) + " · " + clock,
                clock
            ] as Array<String>);
        }

        var d = Units.long(rem as Float);
        var u = Units.longLabel();
        var eta = _eta();
        return _widest(dc, avail, [
            d + " " + u + " TO GO · ARRIVE " + eta + " · " + clock,
            d + " " + u + " TO GO · ETA " + eta + " · " + clock,
            d + " TO GO · ETA " + eta + " · " + clock,
            d + " TO GO · " + eta,
            d + " TO GO"
        ] as Array<String>);
    }

    //! First candidate that fits, in the order given. The last is returned
    //! whether it fits or not -- by then there is nothing left to drop.
    private function _widest(dc as Dc, avail as Number,
                             options as Array<String>) as String {
        for (var i = 0; i < options.size() - 1; i += 1) {
            if (dc.getTextWidthInPixels(options[i], Theme.F_REF) <= avail) {
                return options[i];
            }
        }
        return options[options.size() - 1];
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

    //! The cycling zones, falling back to the generic ones when cycling's are
    //! not usable.
    //!
    //! Measured in the simulator, which is the whole reason this exists:
    //!
    //!   HR_ZONE_SPORT_BIKING  = [128, 153, 179, 204, 230, 185]
    //!   HR_ZONE_SPORT_GENERIC = [93, 111, 130, 148, 167, 185]
    //!
    //! The cycling array is not merely unsorted -- it is incoherent, with four
    //! of its bounds above the 185 max sitting in its own last slot. A boundary
    //! walk over it puts 148 bpm, a threshold effort, in zone 1: the reassuring
    //! direction, which is the worst direction for this particular number to be
    //! wrong in.
    //!
    //! `HrZones.zoneOf` already refuses a non-monotonic array, so the bar was
    //! correctly showing nothing. Falling back to the generic zones is better
    //! than nothing and is *not* a guess: they are the rider's own configured
    //! numbers, from the same heart, and a rider who has set zones for running
    //! but not for cycling is the common case. If both are unusable the answer
    //! stays a dash -- an unmeasured plausible number is worse than no number.
    private function _hrZones() as Array<Number> or Null {
        if (_zonesRead) { return _zones; }
        _zonesRead = true;

        _zones = _zonesFor(UserProfile.HR_ZONE_SPORT_BIKING);
        if (_zones == null) {
            _zones = _zonesFor(UserProfile.HR_ZONE_SPORT_GENERIC);
        }
        return _zones;
    }

    //! One profile's zones, or null when they are absent or not a usable set.
    //! Vetted here rather than at the walk, so the fallback can tell "cycling
    //! is nonsense" from "cycling says zone 3".
    private function _zonesFor(sport as UserProfile.SportHrZone) as Array<Number> or Null {
        var z = null;
        try {
            z = UserProfile.getHeartRateZones(sport);
        } catch (e) {
            return null;
        }
        if (z == null || (z as Array).size() < 2) { return null; }
        return HrZones.isUsable(z as Array<Number>) ? (z as Array<Number>) : null;
    }

    //! From core, not from Activity.Info. The view does not read sensors
    //! (KEV-73): everything on screen and every alert now describes the same
    //! instant because both read the same cached value.
    private function _hrValue(info as Activity.Info or Null) as Number or Null {
        return _state.heartRate();
    }

    //! 1-based zone, or null when we cannot say. The walk itself lives in
    //! HrZones so it can be tested against a known array.
    //! The zone for a given Activity.Info, for telemetry (KEV-100). The view
    //! already owns the cached profile, and reading it twice from two places
    //! is how the tone and the screen end up describing different instants.
    public function hrZone(info as Activity.Info or Null) as Number or Null {
        return _hrZoneOf(_hrValue(info));
    }

    private function _hrZoneOf(hr as Number or Null) as Number or Null {
        return HrZones.zoneOf(_hrZones(), hr);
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
        var index = _state.gearIndex();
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

//! The heart-rate zone walk, split out of RideView.
//!
//! It was private and reachable only through a rendered screen: UserProfile is
//! not injectable, so the only way to ask "what zone does 148 land in" was to
//! look at the panel -- which is how KEV-99 survived. Taking the array as an
//! argument makes every boundary assertable without a simulator; RideView keeps
//! the caching and the profile read.
module HrZones {

    //! 1-based zone, or null when we cannot say.
    function zoneOf(zones as Array<Number> or Null, hr as Number or Null) as Number or Null {
        if (hr == null || zones == null || (zones as Array).size() < 2) { return null; }
        var z = zones as Array<Number>;
        if (!isUsable(z)) { return null; }
        var i = z.size() - 2;
        while (i > 0 && hr < z[i]) { i -= 1; }
        return i + 1;
    }

    //! Strictly ascending, which is the only thing that makes a set of bounds a
    //! set of zones. The simulator's cycling profile returns
    //! [128, 153, 179, 204, 230, 185] -- ascending until it is not -- and a walk
    //! over that reports a threshold heart rate as zone 1.
    function isUsable(zones as Array<Number>) as Boolean {
        if (zones.size() < 2) { return false; }
        for (var k = 1; k < zones.size(); k += 1) {
            if (zones[k] <= zones[k - 1]) { return false; }
        }
        return true;
    }
}
