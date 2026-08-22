import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class RideFieldApp extends Application.AppBase {

    private var _view as RideFieldView or Null;

    public function initialize() {
        AppBase.initialize();
    }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        _view = new RideFieldView();
        return [_view];
    }

    //! Re-read slot assignments as soon as they change on the phone,
    //! so tuning the layout doesn't need a restart.
    public function onSettingsChanged() as Void {
        if (_view != null) {
            _view.reloadConfig();
            WatchUi.requestUpdate();
        }
    }
}
