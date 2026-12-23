import QtQuick
import Quickshell
import Quickshell.Io

// Install the launcher entry used by the application menu, and finish saves
// the studio started.
// Only entries carrying the X-OmaMotion-Managed marker are changed.
QtObject {
  id: root

  property string omarchyPath: ""
  property var shell: null
  property var manifest: null
  property string sourceDir: ""

  readonly property string dest: Quickshell.env("HOME") + "/.local/share/applications/omamotion.desktop"
  readonly property string marker: "X-OmaMotion-Managed=true"

  property bool installed: false

  // Both files go through the same guarded reader/writer as everything else:
  // dest sits on a predictable path a symlink could be planted at, and the
  // template is read rather than trusted. The entry is regenerated, not
  // edited, so it keeps no backup.
  property string templateText: ""
  property string existingText: ""
  property bool templateIn: false
  property bool existingIn: false

  property SafeFile templateFile: SafeFile {
    id: templateFile
    path: root.sourceDir === "" ? "" : root.sourceDir + "/omamotion.desktop"
    keepBackup: false
    onLoaded: function (ok, text, message) {
      root.templateText = ok ? text : ""
      root.templateIn = true
      root.installDesktopEntry()
    }
  }

  property SafeFile desktopFile: SafeFile {
    id: desktopFile
    path: root.dest
    keepBackup: false
    checkChanges: true
    onLoaded: function (ok, text, message) {
      // Only a missing file may be created. One we could not read might be
      // someone else's.
      if (!ok && readCode !== 24) return
      root.existingText = ok ? text : ""
      root.existingIn = true
      root.installDesktopEntry()
    }
    onWritten: function (ok, message) { if (ok) root.existingText = readText }
  }

  // A .desktop file is line-oriented, so a newline reaching a value would
  // start a new key -- Exec= among them. sourceDir comes from the host, but
  // this entry ends up in the application menu, so it is not taken on trust.
  function safeIconPath() {
    var dir = String(sourceDir)
    if (dir === "" || /[\r\n]/.test(dir)) return ""
    return dir + "/icon.png"
  }

  function installDesktopEntry() {
    if (!installed || sourceDir === "" || !templateIn || !existingIn) return
    if (templateText.trim() === "") return
    var icon = safeIconPath()
    if (icon === "") return
    if (existingText !== "" && existingText.indexOf(marker) === -1) return
    var rendered = templateText.replace(/@ICON@/g, icon)
    if (existingText === rendered) return
    desktopFile.write(rendered)
  }

  // The shell assigns manifest after createObject() has already run
  // Component.onCompleted, and a binding on it has not re-evaluated by the
  // time this fires, so the paths are built here rather than bound.
  onManifestChanged: {
    var dir = manifest && manifest.__sourceDir
    if (installed || !dir) return
    installed = true
    sourceDir = String(dir)
    settle.start()
  }

  // On a plugin reload the outgoing service removes its entry in the
  // background. Look only once that is over, or we would find the entry in
  // place and leave it to be deleted.
  property Timer settle: Timer {
    id: settle
    interval: 1000
    onTriggered: { templateFile.read(); desktopFile.read() }
  }

  // ---- saving on behalf of the studio -----------------------------------------
  // The shell destroys the studio as soon as it closes, along with any save in
  // progress. This writer outlives it.
  property string queuedConfig: ""
  property SafeFile configFile: SafeFile {
    id: configFile
    checkChanges: true
    path: Quickshell.env("HOME") + "/.config/hypr/looknfeel.lua"
    onWritten: function (ok, message) {
      var next = root.queuedConfig
      root.queuedConfig = ""
      if (!ok) console.warn("OmaMotion could not save:", message)
      else if (next !== "") write(next)
    }
  }

  function saveConfig(text) {
    if (configFile.busy) queuedConfig = text
    else configFile.write(text)
  }

  // Reached on disable and on remove alike. rm -f unlinks the path itself,
  // so a symlink planted at dest is never followed. The entry may have been
  // replaced by the user's own since we read it, so look for the marker now.
  Component.onDestruction: {
    if (!installed) return
    if (existingText.indexOf(marker) !== -1)
      Quickshell.execDetached(["sh", "-c",
        "[ -f \"$1\" ] && [ ! -L \"$1\" ] && grep -qF -- \"$2\" \"$1\" && rm -f -- \"$1\"",
        "omamotion-entry", dest, marker])
  }
}
