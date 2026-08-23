import Toybox.Graphics;
import Toybox.Lang;

//! Turn arrows drawn as polygons rather than bitmaps: crisp at any size, no
//! resources to load, and recolourable. The arrow is the most important thing
//! on the banner -- at a gravel junction it is what you actually read.
module TurnArrow {

    //! Draw a manoeuvre arrow inside a size x size box at (x, y).
    function draw(dc as Dc, x as Number, y as Number, size as Number,
                  type as Number, color as Graphics.ColorType) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);

        switch (type) {
            case Core.TURN_RIGHT:       _elbow(dc, x, y, size, true, 0);  break;
            case Core.TURN_LEFT:        _elbow(dc, x, y, size, false, 0); break;
            case Core.TURN_SLIGHT_RIGHT:_elbow(dc, x, y, size, true, 1);  break;
            case Core.TURN_SLIGHT_LEFT: _elbow(dc, x, y, size, false, 1); break;
            case Core.TURN_SHARP_RIGHT: _elbow(dc, x, y, size, true, -1); break;
            case Core.TURN_SHARP_LEFT:  _elbow(dc, x, y, size, false, -1);break;
            case Core.TURN_UTURN:       _uturn(dc, x, y, size);           break;
            case Core.TURN_ARRIVE:      _arrive(dc, x, y, size);          break;
            case Core.TURN_STRAIGHT:    _straight(dc, x, y, size);        break;

            // Nothing pending: draw nothing. An empty slot says "no turn
            // ahead"; an arrow in it would say "go this way".
            case Core.TURN_NONE:                                          break;

            // Anything else is a manoeuvre we failed to map. Say so. This used
            // to fall through to _straight, which made an unmapped cue
            // indistinguishable from a correct instruction to carry on -- the
            // worst available behaviour, because a rider who trusts the banner
            // rides straight past the junction.
            default:                    _unknown(dc, x, y, size);         break;
        }
    }

    //! A ringed question mark: there is a junction here and we do not know
    //! which way. The same honesty as a dash on a missing metric, applied to
    //! an arrow.
    function _unknown(dc as Dc, x as Number, y as Number, size as Number) as Void {
        var cx = x + (size / 2);
        var cy = y + (size / 2);
        dc.setPenWidth(3);
        dc.drawCircle(cx, cy, (size / 2) - 2);
        dc.drawText(cx, cy, Graphics.FONT_SMALL, "?",
                    Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    //! A stem rising from the bottom that turns off to one side.
    //! `lean` tilts the head: 1 slight, 0 square, -1 sharp.
    function _elbow(dc as Dc, x as Number, y as Number, size as Number,
                    right as Boolean, lean as Number) as Void {
        var t = size / 5;                 // stroke thickness
        var cx = x + (size / 2);
        var bottom = y + size;
        var turnY = y + (size * 2 / 5);

        // Vertical stem up to the turn.
        dc.fillRectangle(cx - (t / 2), turnY, t, bottom - turnY);

        var headX = right ? (x + size) : x;
        var armEnd = right ? (x + size - t) : (x + t);

        // Horizontal arm out to the head.
        var armX = right ? (cx - (t / 2)) : armEnd;
        var armW = right ? (armEnd - cx + (t / 2)) : (cx + (t / 2) - armEnd);
        dc.fillRectangle(armX, turnY, armW, t);

        // Head. `lean` shifts the apex vertically to suggest slight or sharp.
        var apexY = turnY + (t / 2) - (lean * (size / 6));
        var baseY1 = turnY + (t / 2) - (t * 3 / 2);
        var baseY2 = turnY + (t / 2) + (t * 3 / 2);
        dc.fillPolygon([[headX, apexY], [armEnd, baseY1], [armEnd, baseY2]]);
    }

    function _straight(dc as Dc, x as Number, y as Number, size as Number) as Void {
        var t = size / 5;
        var cx = x + (size / 2);
        dc.fillRectangle(cx - (t / 2), y + (size / 3), t, size * 2 / 3);
        dc.fillPolygon([[cx, y], [cx - (t * 3 / 2), y + (size / 3)], [cx + (t * 3 / 2), y + (size / 3)]]);
    }

    function _uturn(dc as Dc, x as Number, y as Number, size as Number) as Void {
        var t = size / 5;
        var left = x + (size / 3);
        var right = x + (size * 2 / 3);
        dc.fillRectangle(right - (t / 2), y + (size / 3), t, size * 2 / 3);
        dc.fillRectangle(left, y + (size / 3), right - left, t);
        dc.fillRectangle(left - (t / 2), y + (size / 3), t, size / 4);
        dc.fillPolygon([[left, y], [left - (t * 3 / 2), y + (size / 3)], [left + (t * 3 / 2), y + (size / 3)]]);
    }

    function _arrive(dc as Dc, x as Number, y as Number, size as Number) as Void {
        var r = size / 3;
        var cx = x + (size / 2);
        var cy = y + (size / 2);
        dc.setPenWidth(size / 6);
        dc.drawCircle(cx, cy, r);
        dc.fillCircle(cx, cy, r / 2);
    }
}
