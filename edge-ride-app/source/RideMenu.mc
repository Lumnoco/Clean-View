import Toybox.Activity;
import Toybox.Application;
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

        if (id == :sport) {
            // Toggle rather than open a second menu: there are two choices and
            // the sub-label already says which one is live.
            var next = (_recorder.subSport() == Activity.SUB_SPORT_GRAVEL_CYCLING)
                ? Activity.SUB_SPORT_ROAD : Activity.SUB_SPORT_GRAVEL_CYCLING;
            if (_recorder.setSubSport(next)) {
                (item as WatchUi.MenuItem).setSubLabel(RideMenu._sportLabel(_recorder));
                WatchUi.requestUpdate();
            }

        } else if (id == :lap) {
            _recorder.addLap();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);

        } else if (id == :save) {
            _recorder.save();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);

        } else if (id == :loadRoute) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            RideMenu.openRoutePicker();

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

    //! The picker is reachable here and nowhere else. It used to appear on its
    //! own the moment the route list came back, which put a menu under a thumb
    //! reaching for START and, once dismissed, could not be reopened at all.
    function build(routesReady as Boolean, recorder as RideRecorder or Null) as WatchUi.Menu2 {
        var menu = new WatchUi.Menu2({:title => "Ride"});
        if (routesReady) {
            menu.addItem(new WatchUi.MenuItem("Load route", null, :loadRoute, {}));
        }

        // Road or gravel, but only while it can still take effect.
        //
        // A session's sub-sport is fixed by createSession() and there is no
        // setter, so once a ride is open the honest thing is not to offer the
        // choice at all -- an item that silently does nothing is worse than an
        // absent one. Before the first start, and after a save or a discard,
        // it is live.
        //
        // This exists because the *setting* cannot be reached on the hardware
        // this app actually runs on: a sideloaded build does not reliably get
        // settings through Garmin Connect Mobile, so the property's default is
        // in practice the compiled-in value. Without this item, changing sport
        // would mean a rebuild and a re-sideload -- for a fact that changes
        // whenever the rider swaps bikes.
        if (recorder != null && !(recorder as RideRecorder).hasRide()) {
            menu.addItem(new WatchUi.MenuItem(
                "Sport", _sportLabel(recorder as RideRecorder), :sport, {}));
        }

        menu.addItem(new WatchUi.MenuItem("Add lap", null, :lap, {}));
        menu.addItem(new WatchUi.MenuItem("Save ride", null, :save, {}));
        menu.addItem(new WatchUi.MenuItem("Discard ride", null, :discard, {}));
        return menu;
    }

    //! The sub-label carries the current choice, so the menu answers "what am I
    //! recording as?" without the rider having to select anything to find out.
    function _sportLabel(recorder as RideRecorder) as String {
        return (recorder.subSport() == Activity.SUB_SPORT_GRAVEL_CYCLING)
            ? "Gravel" : "Road";
    }

    //! Monkey C has no interface keyword, so the delegate reaches the app
    //! through Application.getApp() rather than holding a typed reference.
    function routesReady() as Boolean {
        var app = Application.getApp();
        return (app instanceof RideApp) && (app as RideApp).hasRoutes();
    }

    function openRoutePicker() as Void {
        var app = Application.getApp();
        if (app instanceof RideApp) { (app as RideApp).showRoutePicker(); }
    }
}
