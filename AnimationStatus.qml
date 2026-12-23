import QtQuick
import Quickshell.Hyprland
import Quickshell.Io
import "MotionState.js" as MotionState

// Whether Hyprland's master animations switch is off. While it is, every leaf
// OmaMotion writes is ignored, whatever turned it off: Omarchy's toggle,
// software rendering or the user's own config. So ask Hyprland directly.
QtObject {
    id: status

    // Every bar has a picker, so ask only while one is on screen.
    property bool active: false
    onActiveChanged: if (active) check()

    property bool off: false
    property bool enabling: false
    // An enable attempt finished and has not taken effect.
    property bool stillOff: false
    property bool verifying: false

    readonly property string message: stillOff
        ? "Animations are still off. Check animations.enabled in your Hyprland config."
        : "Animations are turned off in Hyprland, so motion changes are saved but not visible."

    function check() {
        if (!probe.running) probe.running = true
    }

    // Omarchy's toggle also covers blur and shadows, and reloads Hyprland.
    function enable() {
        if (enabling) return
        enabling = true
        stillOff = false
        toggle.running = true
    }

    property Process probe: Process {
        id: probe
        command: ["hyprctl", "-j", "getoption", "animations:enabled"]
        stdout: StdioCollector {
            onStreamFinished: {
                status.off = MotionState.animationsOff(text)
                status.stillOff = status.off && (status.verifying || status.stillOff)
                status.verifying = false
            }
        }
    }

    property Process toggle: Process {
        id: toggle
        command: ["omarchy", "toggle", "animations", "on"]
        onExited: {
            status.enabling = false
            status.verifying = true
            status.check()
        }
    }

    property Connections reloads: Connections {
        target: Hyprland
        enabled: status.active
        function onRawEvent(event) {
            if (event && String(event.name) === "configreloaded") status.check()
        }
    }
}
