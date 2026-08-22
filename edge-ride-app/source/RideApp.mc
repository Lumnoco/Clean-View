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

    public function initialize() {
        AppBase.initialize();
    }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        // Demo mode feeds the UI plausible values so the layout can be built
        // before core lands. Turn off once core is real.
        _state = new Core.RideState(true);
        _recorder = new RideRecorder();
        _view = new RideView(_state);

        _tick = new Timer.Timer();
        _tick.start(method(:onTick), 1000, true);

        return [_view, new RideDelegate(_recorder)];
    }

    //! One hertz: feed core, then repaint.
    public function onTick() as Void {
        if (_state != null) {
            _state.update(Activity.getActivityInfo());
        }
        WatchUi.requestUpdate();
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
