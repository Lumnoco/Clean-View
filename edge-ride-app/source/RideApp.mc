import Toybox.Activity;
import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class RideApp extends Application.AppBase {

    private var _state as Core.RideState or Null;
    private var _recorder as RideRecorder or Null;
    private var _alerts as Alerts or Null;
    private var _view as RideView or Null;
    private var _tick as Timer.Timer or Null;
    private var _rider as DemoRide.Rider or Null;

    public function initialize() {
        AppBase.initialize();
    }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        _state = new Core.RideState(true);
        _recorder = new RideRecorder(_prop("autoPause", true));
        _alerts = new Alerts(_prop("alertGearLimit", true), _prop("alertRadarState", true));
        _view = new RideView(_state, _recorder);

        _view.setFakeRadar(Core.THREAT_APPROACHING);
        _view.setFakeGear(5);

        // Development scaffolding: load a fixed route and walk it, so the map
        // has a polyline to draw and the render path is actually exercised.
        _state.loadRoute(DemoRide.coords(), null);
        _rider = new DemoRide.Rider(7.5);
        _view.setFakeSpeed(_rider.speed());
        _view.setClimbWarnAt(_propNum("climbWarnAt", 805));
        _view.setFakeHeartRate(148);

        _tick = new Timer.Timer();
        _tick.start(method(:onTick), 1000, true);

        return [_view, new RideDelegate(_recorder)];
    }

    //! One hertz: feed core and the recorder.
    //!
    //! Deliberately does NOT call requestUpdate(). The SDK already drives
    //! onUpdate() at 1Hz for map views, and forcing a second repaint on top of
    //! that exhausts the tile pipeline -- the map renders for a few seconds and
    //! then paints its empty state over everything.
    public function onTick() as Void {
        if (_state == null) { return; }

        var info = Activity.getActivityInfo();
        var speed = null;

        if (_rider != null) {
            var at = _rider.step();
            _state.updateFrom(at[0], at[1], _rider.speed());
            speed = _rider.speed();
        } else {
            _state.update(info);
            if (info != null && (info has :currentSpeed)) { speed = info.currentSpeed; }
        }

        if (_recorder != null) { _recorder.onTick(speed); }
        if (_alerts != null) { _alerts.update(_state, info); }
    }

    public function onStop(state as Dictionary?) as Void {
        if (_tick != null) { _tick.stop(); }
    }

    private function _propNum(key as String, fallback as Number) as Number {
        var v = Application.Properties.getValue(key);
        return (v instanceof Lang.Number) ? v : fallback;
    }

    private function _prop(key as String, fallback as Boolean) as Boolean {
        var v = Application.Properties.getValue(key);
        return (v instanceof Lang.Boolean) ? v : fallback;
    }
}

class RideDelegate extends WatchUi.BehaviorDelegate {

    private var _recorder as RideRecorder;

    public function initialize(recorder as RideRecorder) {
        BehaviorDelegate.initialize();
        _recorder = recorder;
    }

    //! Start/stop, mirroring the native ride control so muscle memory carries
    //! over. Never saves or discards -- those are menu actions.
    public function onSelect() as Boolean {
        _recorder.toggle();
        WatchUi.requestUpdate();
        return true;
    }

    public function onMenu() as Boolean {
        WatchUi.pushView(RideMenu.build(), new RideMenuDelegate(_recorder), WatchUi.SLIDE_UP);
        return true;
    }
}
