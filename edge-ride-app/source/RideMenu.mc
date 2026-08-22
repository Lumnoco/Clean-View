import Toybox.Lang;
import Toybox.WatchUi;

//! Ride controls.
//!
//! Save and discard live behind the menu rather than on a button, and discard
//! additionally behind a confirmation. Losing a ride to a mis-press is the one
//! failure this app must not have.
class RideMenuDelegate extends WatchUi.Menu2InputDelegate {

    private var _recorder as RideRecorder;

    public function initialize(recorder as RideRecorder) {
        Menu2InputDelegate.initialize();
        _recorder = recorder;
    }

    public function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();

        if (id == :lap) {
            _recorder.addLap();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);

        } else if (id == :save) {
            _recorder.save();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);

        } else if (id == :discard) {
            WatchUi.pushView(
                new WatchUi.Confirmation("Discard ride?"),
                new DiscardDelegate(_recorder),
                WatchUi.SLIDE_IMMEDIATE
            );
        }
    }
}

//! Defaults to NO. A rider stabbing at buttons should not lose their ride.
class DiscardDelegate extends WatchUi.ConfirmationDelegate {

    private var _recorder as RideRecorder;

    public function initialize(recorder as RideRecorder) {
        ConfirmationDelegate.initialize();
        _recorder = recorder;
    }

    public function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            _recorder.discard();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        }
        return true;
    }
}

module RideMenu {
    function build() as WatchUi.Menu2 {
        var menu = new WatchUi.Menu2({:title => "Ride"});
        menu.addItem(new WatchUi.MenuItem("Add lap", null, :lap, {}));
        menu.addItem(new WatchUi.MenuItem("Save ride", null, :save, {}));
        menu.addItem(new WatchUi.MenuItem("Discard ride", null, :discard, {}));
        return menu;
    }
}
