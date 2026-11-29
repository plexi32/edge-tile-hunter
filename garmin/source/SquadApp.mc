import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class SquadApp extends Application.AppBase {
    var _view = null;

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() {
        _view = new SquadView();
        return [ _view ];
    }

    function onStop(state) {
        if (_view != null) {
            _view.save();
        }
    }
}
