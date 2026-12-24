import QtQuick
import Quickshell
import "PresetStore.js" as PresetStore

// Omarchy watches the plugin directory and reloads the studio on writes.
// Both views read the same library. Only a missing file permits fallback.
// A save goes ahead only if the library is still as it was read.
SafeFile {
    id: library
    readonly property string config: Quickshell.env("HOME") + "/.config/"
    path: config + "omarchy/omamotion-presets.json"
    checkChanges: true
    property var presets: []
    property bool ready: false
    property string error: ""

    function load() {
        ready = false
        error = ""
        read()
    }

    function accept(ok, text, message) {
        var result = PresetStore.parse(text)
        ready = ok && result.ok
        presets = ready ? result.presets : []
        error = ready ? "" : message || result.error
    }

    onLoaded: function(ok, text, message) {
        if (readCode === 24) previous.read()
        else accept(ok, text, message)
    }

    property SafeFile previous: SafeFile {
        path: library.config + "omarchy/plugins/io.github.cgaray.omamotion/presets.json"
        onLoaded: function(ok, text, message) {
            if (readCode === 24) original.read()
            else library.accept(ok, text, message)
        }
    }

    property SafeFile original: SafeFile {
        path: library.config + "omamotion/presets.json"
        onLoaded: function(ok, text, message) {
            library.accept(ok || readCode === 24 || readCode === 13, text, message)
        }
    }
}
