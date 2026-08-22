import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class ModularFaceApp extends Application.AppBase {

    private var _view as ModularFaceView or Null;

    public function initialize() {
        AppBase.initialize();
    }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        _view = new ModularFaceView();
        return [_view];
    }

    public function onSettingsChanged() as Void {
        if (_view != null) {
            _view.reloadConfig();
            WatchUi.requestUpdate();
        }
    }
}
