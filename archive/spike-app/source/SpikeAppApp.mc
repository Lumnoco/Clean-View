import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Position;
import Toybox.System;
import Toybox.WatchUi;

//! Same map setup as the data field spike, but as a device app where the
//! MapView is the actual pushed view rather than something we render into.
//! This isolates "can this device draw cartography for a CIQ app at all"
//! from "can a DataField do it".
class SpikeMapView extends WatchUi.MapView {
    public function initialize() {
        MapView.initialize();
        setMapMode(WatchUi.MAP_MODE_PREVIEW);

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

    //! Draw our own UI in the area below the map's screen-visible region --
    //! this is the metric strip in miniature.
    public function onUpdate(dc as Dc) as Void {
        MapView.onUpdate(dc);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(4, 240, Graphics.FONT_XTINY, "device app + MapView", Graphics.TEXT_JUSTIFY_LEFT);
    }
}

class SpikeAppApp extends Application.AppBase {
    public function initialize() { AppBase.initialize(); }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        return [new SpikeMapView(), new WatchUi.BehaviorDelegate()];
    }
}
