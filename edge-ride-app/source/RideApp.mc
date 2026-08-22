import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class RideApp extends Application.AppBase {

    private var _state as Core.RideState or Null;
    private var _recorder as RideRecorder or Null;
    private var _view as RideView or Null;
    private var _tick as Timer.Timer or Null;
    private var _rider as DemoRide.Rider or Null;
    private var _alerts as Alerts or Null;

    public function initialize() {
        AppBase.initialize();
    }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        // Demo mode feeds the UI plausible values so the layout can be built
        // before core lands. Turn off once core is real.
        _state = new Core.RideState(true);
        _recorder = new RideRecorder();
        _view = new RideView(_state);
        // Temporary: preview the radar ribbon until the core radar model lands.
        _view.setFakeRadar(Core.THREAT_APPROACHING);
        _view.setFakeGear(5);

        // Development scaffolding: load a fixed route and walk it, so the map
        // has a polyline to draw and the render path is actually exercised.
        _state.loadRoute(DemoRide.coords(), null);
        _rider = new DemoRide.Rider(7.5);
        _alerts = new Alerts(_prop("alertGearLimit", true), _prop("alertRadarState", true));
        _view.setFakeSpeed(_rider.speed());

        _tick = new Timer.Timer();
        _tick.start(method(:onTick), 1000, true);

        return [_view, new RideDelegate(_recorder)];
    }

    //! One hertz: feed core with fresh activity data.
    //!
    //! Deliberately does NOT call requestUpdate(). The SDK already drives
    //! onUpdate() at 1Hz for map views, and forcing a second repaint on top of
    //! that appears to exhaust the tile pipeline -- the map renders correctly
    //! for a few seconds and then paints its empty state over everything.
    public function onTick() as Void {
        if (_state == null) { return; }
        var info = Activity.getActivityInfo();
        if (_rider != null) {
            var at = _rider.step();
            _state.updateFrom(at[0], at[1], _rider.speed());
        } else {
            _state.update(info);
        }
        if (_alerts != null) {
            _alerts.update(_state, info);
        }
    }

    private function _prop(key as String, fallback as Boolean) as Boolean {
        var v = Application.Properties.getValue(key);
        return (v instanceof Lang.Boolean) ? v : fallback;
    }

    public function onStop(state as Dictionary?) as Void {
        if (_tick != null) { _tick.stop(); }
    }
}

class RideDelegate extends WatchUi.BehaviorDelegate {

    private var _recorder as RideRecorder;

    public function initialize(recorder as RideRecorder) {
        BehaviorDelegate.initialize();
        _recorder = recorder;
    }

    //! Start/stop on the select key, mirroring the native ride control.
    public function onSelect() as Boolean {
        if (_recorder.isRecording()) {
            _recorder.pause();
        } else {
            _recorder.start();
        }
        WatchUi.requestUpdate();
        return true;
    }
}
