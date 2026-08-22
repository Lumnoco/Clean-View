import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

//! Spike: can a DataField host a MapTrackView? The docs list Data Field among
//! MapView's supported app types, but DataField and MapView are sibling
//! branches of View, so no class can be both. This tests whether a DataField
//! can own a MapTrackView instance and delegate rendering to it.
class SpikeApp extends Application.AppBase {
    public function initialize() { AppBase.initialize(); }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        return [new SpikeField()];
    }
}
