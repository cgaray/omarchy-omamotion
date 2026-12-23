import Quickshell
import "LuaConfig.js" as LuaConfig
import "MotionState.js" as MotionState

// Omarchy's own animation defaults. They change between releases, so read them
// from the installed copy; the values in MotionState are only a fallback.
SafeFile {
    id: stock

    // Emitted once the defaults are in place, whether or not they were found.
    signal ready()

    path: (Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy") + "/default/hypr/looknfeel.lua"
    onLoaded: function (ok, text, message) {
        var state = ok ? LuaConfig.readStock(text) : null
        if (state) MotionState.useStock(state)
        stock.ready()
    }
}
