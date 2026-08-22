import Toybox.Activity;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Position;
import Toybox.System;
import Toybox.WatchUi;

//! Plain MapView with an explicit bounding box: unlike MapTrackView this needs
//! no GPS fix, so it isolates "can a DataField rasterise a map at all" from
//! "does the simulator have a position".
class SpikeMap extends WatchUi.MapView {
    public function initialize() {
        MapView.initialize();
        setMapMode(WatchUi.MAP_MODE_PREVIEW);

        // Garmin's Olathe HQ, same coordinates as the SDK MapSample.
        var topLeft = new Position.Location({:latitude => 38.85695, :longitude => -94.80051, :format => :degrees});
        var bottomRight = new Position.Location({:latitude => 38.85391, :longitude => -94.7963, :format => :degrees});
        MapView.setMapVisibleArea(topLeft, bottomRight);
        MapView.setScreenVisibleArea(0, 0, 246, 200);

        var poly = new WatchUi.MapPolyline();
        poly.setColor(Graphics.COLOR_RED);
        poly.setWidth(4);
        poly.addLocation(new Position.Location({:latitude => 38.85391, :longitude => -94.79630, :format => :degrees}));
        poly.addLocation(new Position.Location({:latitude => 38.85465, :longitude => -94.79922, :format => :degrees}));
        poly.addLocation(new Position.Location({:latitude => 38.85508, :longitude => -94.79959, :format => :degrees}));
        poly.addLocation(new Position.Location({:latitude => 38.85557, :longitude => -94.79864, :format => :degrees}));
        MapView.setPolyline(poly);
    }
}

class SpikeField extends WatchUi.DataField {

    private var _map as SpikeMap or Null;
    private var _note as String = "init";
    private var _started as Boolean = false;

    public function initialize() {
        DataField.initialize();
        try {
            _map = new SpikeMap();
            _note = "ctor ok";
        } catch (e) {
            _map = null;
            _note = "ctor fail: " + e.getErrorMessage();
        }
        System.println("SPIKE: " + _note);
    }

    public function compute(info as Activity.Info) as Void {}

    public function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_WHITE);
        dc.clear();

        if (_map != null) {
            // Drive the full View lifecycle once -- the first spike only called
            // onUpdate, which may be why the map engine never initialised.
            if (!_started) {
                _started = true;
                try {
                    _map.onLayout(dc);
                    _note = "onLayout ok";
                } catch (e) {
                    _note = "onLayout fail: " + e.getErrorMessage();
                }
                System.println("SPIKE: " + _note);
                try {
                    _map.onShow();
                    System.println("SPIKE: onShow ok");
                } catch (e) {
                    System.println("SPIKE: onShow fail: " + e.getErrorMessage());
                }
            }
            try {
                _map.onUpdate(dc);
            } catch (e) {
                _note = "draw fail: " + e.getErrorMessage();
            }
        }

        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(4, 240, Graphics.FONT_XTINY, _note, Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawText(4, 262, Graphics.FONT_XTINY, "MapView + bbox + lifecycle", Graphics.TEXT_JUSTIFY_LEFT);
    }
}
