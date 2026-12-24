import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "MotionState.js" as MotionState
import "LuaConfig.js" as LuaConfig
import "PresetStore.js" as PresetStore

// OmaMotion visual motion studio for Hyprland animations.
// Edits a single managed block in ~/.config/hypr/looknfeel.lua.
Item {
    id: root

    // ---- plugin lifecycle ---------------------------------------------------
    property bool closingFromHost: false
    property var shell: null
    // Our service, which outlives the studio.
    property var service: null

    // Between open() and close(). Opening again must not reload over an edit.
    property bool started: false

    function open(payloadJson) {
        closingFromHost = false
        if (started) {
            window.visible = true
            focusScope.forceActiveFocus()
            return
        }
        started = true
        restoreDiff = null
        lockReason = "Loading settings…"
        window.visible = true
        stockMotion.read()
        configWriter.probe()
        focusScope.forceActiveFocus()
    }

    function close() {
        // The shell destroys the studio next, so hand over an unsaved edit.
        if ((saveTimer.running || heldSave) && !configLocked) {
            var text = LuaConfig.applyToText(fileText, LuaConfig.generateBody(state))
            // Nothing to do if the edit was undone, unless a save is under way.
            if (text !== fileText || configWriter.busy) {
                if (service && service.saveConfig) service.saveConfig(text)
                else configWriter.write(text)
            }
        }
        saveTimer.stop()
        heldSave = false
        started = false
        closingFromHost = true
        window.visible = false
        closingFromHost = false
    }

    function requestClose() {
        window.visible = false
        if (shell && typeof shell.hide === "function") shell.hide(root.pluginId)
    }

    readonly property string pluginId: "io.github.cgaray.omamotion"

    // ---- state --------------------------------------------------------------
    property var state: MotionState.defaultState()
    property string selectedLeaf: "windowsIn"
    property string activeCurve: "easeOutQuint"
    property string statusText: ""
    property string fileText: ""
    property bool advancedMode: false
    property string customPresetName: ""
    property bool pendingRemoval: false
    readonly property bool configLocked: lockReason !== ""
    property string lockReason: ""
    property bool backupAvailable: false
    // State of the preset under the pointer, played instead of the current one.
    property var hoveredState: null
    // Leaves outside Omarchy's defaults, listed in Advanced mode. Kept apart
    // from state so that editing a value does not rebuild every row.
    property var extraLeaves: []
    // Lines a restore would change, or null when none is being reviewed.
    property var restoreDiff: null
    // Shown instead of the usual status once the next load finishes.
    property string loadedNote: ""

    readonly property string activeVibe: {
        return configLocked ? "" : MotionState.currentVibe(state)
    }
    readonly property var customBodies: presetFile.presets.map(function (p) {
        return { name: p.name, body: LuaConfig.generateBody(MotionState.completed(p.state)) }
    })
    readonly property string activeCustom: {
        if (configLocked || customBodies.length === 0) return ""
        var current = LuaConfig.generateBody(state)
        var match = customBodies.filter(function (p) { return p.body === current })[0]
            || customBodies.filter(function (p) { return LuaConfig.matchesSaved(current, p.body) })[0]
        return match ? match.name : ""
    }
    // Follows additions and removals only, so dragging a handle does not
    // rebuild the shelf under the pointer.
    property var curveNames: []

    function refreshCurveNames() {
        var names = Object.keys(state.curves)
        if (names.join() !== curveNames.join()) curveNames = names
    }
    onStateChanged: refreshCurveNames()
    Component.onCompleted: refreshCurveNames()

    // Tracked by key: applying a preset recomputes its state object, and
    // changing the library replaces the hovered card without a leave event.
    property string hoveredKey: ""

    function hoverPreset(key, preset, hovered) {
        if (!hovered && hoveredKey !== key) return
        hoveredKey = hovered ? key : ""
        hoveredState = hovered ? preset : null
    }

    // Selecting a leaf also brings its curve into the editor.
    function selectLeaf(leaf) {
        selectedLeaf = leaf
        var curve = entryVal(leaf, "bezier", "")
        if (state.curves[curve] && curve !== activeCurve) selectCurve(curve)
    }

    // ---- persistence --------------------------------------------------------
    // No FileView is pointed at looknfeel.lua or at its backup: FileView
    // opens and loads before QML can check anything, so a planted symlink,
    // fifo or oversized file would already have been followed or slurped.
    // Every read and write of both paths goes through SafeFile's helper.
    readonly property string configPath:
        Quickshell.env("HOME") + "/.config/hypr/looknfeel.lua"

    readonly property var configWriter: service && service.configFile ? service.configFile : ownWriter
    SafeFile {
        id: ownWriter
        checkChanges: true
        path: root.configPath
    }
    Connections {
        target: root.configWriter
        function onLoaded(ok, text, message) { root.ingestDisk(ok, text, message) }
        function onWritten(ok, message) { root.onConfigWritten(ok, message) }
        function onProbed(available) { root.backupAvailable = available }
    }

    StockMotion {
        id: stockMotion
        onReady: { root.readConfig(); presetFile.load() }
    }

    // A save from the previous session may still be on its way to the disk.
    property bool readWhenWritten: false
    function readConfig() {
        readWhenWritten = configWriter.busy
        if (!readWhenWritten) configWriter.read()
    }

    PresetFile {
        id: presetFile
        onErrorChanged: if (error) root.statusText = error
        onPresetsChanged: { root.hoveredKey = ""; root.hoveredState = null }
        onWritten: function(ok, message) {
            if (ok) {
                accept(true, readText, "")
                if (root.presetDone === "Preset saved") {
                    root.customPresetName = ""
                    // New presets land at the end of the strip.
                    Qt.callLater(function () {
                        presetStrip.contentX = Math.max(0, presetStrip.contentWidth - presetStrip.width)
                    })
                }
            }
            // Changed elsewhere: show what is there now, for another try.
            var changed = !ok && writeCode === 26
            if (changed) load()
            root.statusText = ok ? root.presetDone
                : changed ? "Presets changed on disk, so nothing was saved. They are now up to date; try again."
                : "Could not update presets — " + message
        }
    }

    AnimationStatus { id: animationStatus; active: window.visible }

    // Reads both sides of the restore preview fresh from disk.
    SafeFile {
        id: backupReader
        path: root.configPath + ".omamotion.bak"
        onLoaded: function (ok, text, message) {
            if (!ok || LuaConfig.exceedsLimit(text))
                root.cancelRestore("Could not read the backup — " + (message || "it is larger than 1 MiB"))
            else currentReader.read()
        }
    }
    SafeFile {
        id: currentReader
        path: root.configPath
        // Restoring goes ahead only if the file is still the one reviewed,
        // or still missing if there was none.
        checkChanges: true
        onWritten: function (ok, message) { root.onConfigRestored(ok, message) }
        onLoaded: function (ok, text, message) {
            // Code 24: there is no current file, so the backup only adds lines.
            if ((!ok && readCode !== 24) || LuaConfig.exceedsLimit(text)) {
                root.cancelRestore("Could not compare with the backup — " + (message || "looknfeel.lua is larger than 1 MiB"))
                return
            }
            var diff = LuaConfig.diffLines(text, backupReader.readText)
            if (ok && diff.length === 0) root.cancelRestore("The backup matches the current file")
            else root.restoreDiff = diff
        }
    }

    // Outcome of the preset write in flight, applied once it succeeds.
    property string presetDone: ""

    function writePresets(result, done) {
        if (!result.ok) {
            statusText = result.error
            return
        }
        presetDone = done
        statusText = "Saving presets…"
        presetFile.write(result.text)
    }

    function renamePreset(from, to) {
        if (!presetFile.ready || presetFile.busy || to.trim() === from) return
        writePresets(PresetStore.rename(presetFile.presets, from, to), "Preset renamed")
    }

    function deletePreset(name) {
        if (!presetFile.ready || presetFile.busy) return
        writePresets(PresetStore.remove(presetFile.presets, name), "Preset deleted")
    }

    // Name that saving again will replace.
    property string confirmReplace: ""
    Timer { id: replaceArm; interval: 5000; onTriggered: root.confirmReplace = "" }

    function saveCustomPreset() {
        if (!presetFile.ready || presetFile.busy || configLocked) return
        var name = customPresetName.trim()
        if (name === "") {
            statusText = "Enter a name for this preset"
            return
        }
        var exists = presetFile.presets.some(function (p) { return p.name === name })
        if (exists && confirmReplace !== name) {
            confirmReplace = name
            replaceArm.restart()
            statusText = "\"" + name + "\" already exists. Save it again to replace it."
            return
        }
        confirmReplace = ""
        writePresets(PresetStore.upsert(presetFile.presets, name, root.state), "Preset saved")
    }

    function markChanged(label) {
        if (configLocked) { statusText = lockReason; return }
        statusText = label + " — unsaved"
        root.stateChanged()
        saveTimer.restart()
    }

    Timer {
        id: saveTimer
        interval: 400
        onTriggered: root.saveNow()
    }

    // The editor's view of the file only advances once SafeFile reports
    // the bytes are down, so a refused or failed write leaves fileText
    // matching what is actually on disk.
    function saveNow() {
        if (reviewing) { heldSave = true; return }
        if (configWriter.busy) { saveTimer.restart(); return }
        if (root.configLocked) {
            root.statusText = root.lockReason
            return
        }
        var body = LuaConfig.generateBody(root.state)
        var nextText = LuaConfig.applyToText(root.fileText, body)
        root.pendingRemoval = false
        if (nextText === fileText) {
            // Writing it again would replace the backup with the same text.
            root.statusText = "Saved"
            return
        }
        root.statusText = "Saving..."
        configWriter.write(nextText)
    }

    function onConfigWritten(ok, message) {
        if (readWhenWritten) { readConfig(); return }
        if (!ok) {
            saveTimer.stop()
            root.lockReason = "Save failed — " + message
            root.statusText = lockReason
            return
        }
        root.fileText = configWriter.readText
        root.statusText = root.pendingRemoval
            ? "Managed block removed — stock Omarchy motion restored"
            : animationStatus.off
                ? "Saved — not visible while animations are turned off"
                : "Saved — Hyprland applies live"
        root.backupAvailable = true      // the write just snapshotted one
    }

    function onConfigRestored(ok, message) {
        lockReason = lockBeforeRestore
        if (ok) {
            heldSave = false
            loadedNote = "Restored looknfeel.lua — the replaced version is now the backup"
            reloadFromDisk()
        } else {
            // A held edit is saved now, or reported if that fails too.
            cancelRestore("")
            statusText = "Could not restore — " + message
        }
    }

    // Recover from a refused save without closing the studio. The edits that
    // could not be saved are dropped in favour of what is on disk.
    function reloadFromDisk() {
        if (configWriter.busy || currentReader.busy) return
        saveTimer.stop()
        lockReason = "Reloading settings…"
        readConfig()
    }

    // A save during the review would replace the backup being reviewed, so
    // hold a pending one until the restore is called off.
    property bool reviewing: false
    property bool heldSave: false
    property string lockBeforeRestore: ""

    function reviewRestore() {
        if (reviewing || currentReader.busy) return
        reviewing = true
        heldSave = saveTimer.running
        saveTimer.stop()
        statusText = "Comparing with the backup…"
        backupReader.read()
    }

    function cancelRestore(reason) {
        reviewing = false
        restoreDiff = null
        statusText = lockReason || reason
        if (heldSave) saveTimer.restart()
        heldSave = false
    }

    function restoreBackup() {
        reviewing = false
        restoreDiff = null
        heldSave = heldSave || saveTimer.running
        saveTimer.stop()
        // An edit saved now would race the restore for the same file.
        lockBeforeRestore = lockReason
        lockReason = "Restoring backup…"
        root.statusText = lockReason
        currentReader.write(backupReader.readText)
    }

    function ingestDisk(ok, text, message) {
        var result = ok ? LuaConfig.readState(text) : { error: message }
        root.lockReason = result.error
        root.fileText = configLocked ? "" : text
        root.state = result.state || MotionState.defaultState()
        root.statusText = lockReason || loadedNote
            || (result.upgraded ? "Some styles here are not supported by Hyprland. Your next change replaces them."
                : result.found ? "Saved" : "Using desktop defaults")
        root.loadedNote = ""
        refreshExtraLeaves()
        if (!root.state.curves[activeCurve]) activeCurve = "easeOutQuint"
        refreshEditor()
    }

    function refreshExtraLeaves() {
        extraLeaves = MotionState.extraLeaves(state)
        if (!state.animations[selectedLeaf]) selectedLeaf = "windowsIn"
    }

    // ---- curve editor sync --------------------------------------------------
    function refreshEditor() {
        var cv = root.state.curves[root.activeCurve]
        if (!cv) return
        curveEditor.p1x = cv.p1[0]; curveEditor.p1y = cv.p1[1]
        curveEditor.p2x = cv.p2[0]; curveEditor.p2y = cv.p2[1]
    }

    function round2(v) { return Math.round(v * 100) / 100 }

    function commitCurve() {
        var cv = root.state.curves[root.activeCurve]
        if (!cv) return
        cv.p1 = [round2(curveEditor.p1x), round2(curveEditor.p1y)]
        cv.p2 = [round2(curveEditor.p2x), round2(curveEditor.p2y)]
        markChanged("Curve updated")
    }

    function selectCurve(name) {
        root.activeCurve = name
        refreshEditor()
    }

    function addCustomCurve() {
        var base = root.state.curves[root.activeCurve] || { p1: [0.23, 1], p2: [0.32, 1] }
        var wanted = newCurveName.text.trim() || "custom"
        if (Object.keys(state.curves).length >= MotionState.MAX_CURVES) { statusText = "Curve limit reached"; return }
        if (!PresetStore.validToken(wanted) || wanted === "default") {
            statusText = wanted === "default"
                ? "\"default\" is Hyprland's own curve — choose another name"
                : "Curve names can only use letters, numbers, - and _"
            return
        }
        var name = wanted, n = 2
        while (root.state.curves[name]) { name = wanted + n; n++ }
        root.state.curves[name] = { p1: base.p1.slice(), p2: base.p2.slice() }
        root.selectCurve(name)
        newCurveName.text = ""
        markChanged("Curve " + name + " added")
    }

    function removeCustomCurve() {
        if (MotionState.isEditableCurve(root.activeCurve) || curveUsage(root.activeCurve)) return
        delete root.state.curves[root.activeCurve]
        root.selectCurve("easeOutQuint")
        markChanged("Curve removed")
    }

    function curveOptions() {
        var opts = MotionState.CURVE_KINDS.slice()
        for (var name in root.state.curves)
            if (!MotionState.isEditableCurve(name) && opts.indexOf(name) === -1) opts.push(name)
        return opts
    }

    function curveUsage(name) {
        var n = 0
        for (var leaf in root.state.animations)
            if (root.state.animations[leaf].bezier === name) n++
        return n
    }

    // ---- leaf mutations -------------------------------------------------------
    function setEnabled(leaf, v) { MotionState.enableLeaf(state.animations[leaf], v); markChanged(leaf) }
    function setSpeed(leaf, v)   { state.animations[leaf].speed = MotionState.clampSpeed(round2(v)); markChanged(leaf) }
    function setBezier(leaf, nm) { state.animations[leaf].bezier = nm; selectLeaf(leaf); markChanged(leaf) }
    function setStyle(leaf, s)   { state.animations[leaf].style = s; markChanged(leaf) }

    function entryVal(leaf, key, dflt) {
        var e = state.animations[leaf]
        if (!e || e[key] === undefined) return dflt
        return e[key]
    }

    function previewDurationHint() {
        var e = state.animations[selectedLeaf]
        if (!e || e.speed === undefined) return 300
        return Math.max(120, e.speed * 100)
    }

    function leavesInGroup(group) {
        return MotionState.LEAVES
            .filter(function (m) { return m.group === group })
            .map(function (m) { return m.leaf })
            .concat(extraLeaves.filter(function (leaf) {
                return MotionState.leafMeta(leaf).group === group
            }))
    }

    // ---- presets / reset --------------------------------------------------------
    function applyPreset(name) {
        if (configLocked || configWriter.busy) return
        saveTimer.stop()
        root.state = MotionState.applyPreset(root.state, name)
        refreshExtraLeaves()
        refreshEditor()
        saveNow()
    }

    function applyCustomPreset(preset) {
        if (configLocked || configWriter.busy) return
        var next = MotionState.applySaved(root.state, preset.state)
        if (!next) {
            statusText = "Too many curves to add this preset's. Delete some you do not use first."
            return
        }
        saveTimer.stop()
        root.state = next
        refreshExtraLeaves()
        refreshEditor()
        saveNow()
    }

    property bool confirmReset: false
    Timer { id: resetArm; interval: 3000; onTriggered: root.confirmReset = false }

    function resetAll() {
        if (configWriter.busy) return
        if (root.configLocked) {
            statusText = root.lockReason
            return
        }
        if (!confirmReset) {
            confirmReset = true
            resetArm.restart()
            return
        }
        confirmReset = false
        saveTimer.stop()          // a pending save must not resurrect the block
        var nextText = LuaConfig.applyToText(fileText, null)
        root.pendingRemoval = true
        var changed = nextText !== fileText
        state = MotionState.defaultState()
        refreshExtraLeaves()
        selectCurve("easeOutQuint")
        selectedLeaf = "windowsIn"
        statusText = changed ? "Removing managed block..." : "Using desktop defaults"
        if (changed) configWriter.write(nextText)
    }

    // ---- building blocks ---------------------------------------------------------
    // Themes can make Color.muted too faint to read, so secondary text is a
    // softened foreground instead.
    readonly property color soft: Qt.alpha(Commons.Color.foreground, 0.65)
    readonly property real corner: Math.min(Style.cornerRadius, 12)

    component Label: Text {
        // Status and names can quote file contents; never sniff them as HTML.
        textFormat: Text.PlainText
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
    }
    component Heading: Label {
        color: root.soft
        font.pixelSize: Style.font.caption
        font.weight: Font.DemiBold
        font.capitalization: Font.AllUppercase
        font.letterSpacing: 1
    }
    component Card: Rectangle {
        radius: root.corner
        color: Qt.alpha(Commons.Color.foreground, 0.04)
        border.width: 1
        border.color: Qt.alpha(Commons.Color.foreground, 0.1)
    }
    // Picking an option assigns the kit dropdown's value, which would detach it
    // from later reloads and presets. Re-attach it each time.
    component Picker: Dropdown {
        id: picker
        property string current: ""
        signal picked(string value)
        showLabel: false
        value: current
        onChanged: function(v) {
            picker.picked(v)
            picker.value = Qt.binding(function () { return picker.current })
        }
    }

    // One leaf. Curve and style stay folded away until it is selected.
    component LeafRow: Rectangle {
        id: leafRow

        property string leafName: ""
        property bool simple: false
        readonly property var meta: MotionState.leafMeta(leafName) || {}
        readonly property bool on: !!root.entryVal(leafName, "enabled", false)
        readonly property bool hasSpeed: meta.speed !== undefined
            || (root.entryVal(leafName, "speed", null) !== null)
        readonly property string styleValue: String(root.entryVal(leafName, "style", ""))
        readonly property bool hasStyles: simple
            ? MotionState.simpleStylesFor(meta.family || "") !== null
            : MotionState.stylesFor(meta.family || "").length > 1 || styleValue !== ""
        readonly property bool selected: root.selectedLeaf === leafName
        readonly property bool unfolded: selected && (hasStyles || !simple)

        radius: root.corner
        color: selected ? Qt.alpha(Commons.Color.accent, 0.12)
             : rowHover.hovered ? Qt.alpha(Commons.Color.foreground, 0.06) : "transparent"
        implicitHeight: head.height + (unfolded ? details.implicitHeight + Style.space(12) : 0)
        clip: true
        Behavior on color { ColorAnimation { duration: Style.duration(120) } }
        Behavior on implicitHeight { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }

        HoverHandler { id: rowHover }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.selectLeaf(leafRow.leafName)
        }
        Rectangle {
            width: 3
            height: parent.height
            color: Commons.Color.accent
            visible: leafRow.selected
        }

        RowLayout {
            id: head
            x: Style.space(14)
            width: parent.width - Style.space(20)
            height: Style.space(42)
            spacing: Style.space(10)

            Label {
                Layout.fillWidth: true
                text: leafRow.simple ? MotionState.leafLabel(leafRow.leafName) : leafRow.leafName
                color: leafRow.on ? Commons.Color.foreground : root.soft
                font.weight: leafRow.selected ? Font.DemiBold : Font.Normal
            }
            Label {
                visible: leafRow.hasSpeed
                Layout.preferredWidth: Style.space(leafRow.simple ? 68 : 58)
                horizontalAlignment: Text.AlignRight
                text: !leafRow.on ? "Off"
                    : leafRow.simple ? MotionState.speedWord(root.entryVal(leafRow.leafName, "speed", 0))
                    : Math.round(root.entryVal(leafRow.leafName, "speed", 0) * 100) + " ms"
                color: root.soft
                font.pixelSize: Style.font.caption
            }
            PanelSlider {
                visible: leafRow.hasSpeed
                Layout.preferredWidth: Style.space(120)
                Layout.preferredHeight: Style.space(24)
                opacity: leafRow.on ? 1 : 0.35
                trackColor: Qt.alpha(Commons.Color.foreground, 0.16)
                // Opaque, so the track does not show through the knob.
                fillColor: leafRow.selected ? Commons.Color.accent
                    : Qt.tint(Commons.Color.background, Qt.alpha(Commons.Color.foreground, 0.7))
                knobColor: fillColor
                minimum: MotionState.SPEED_MIN
                maximum: MotionState.SPEED_MAX
                step: 0.1
                value: root.entryVal(leafRow.leafName, "speed", 1)
                onMoved: function(v) {
                    root.selectLeaf(leafRow.leafName)
                    root.setSpeed(leafRow.leafName, v)
                }
            }
            ToggleSwitch {
                checked: leafRow.on
                accent: Commons.Color.accent
                onToggled: {
                    root.selectLeaf(leafRow.leafName)
                    root.setEnabled(leafRow.leafName, !checked)
                }
            }
        }

        Item {
            id: details
            visible: leafRow.unfolded
            anchors.top: head.bottom
            x: Style.space(14)
            width: parent.width - Style.space(28)
            implicitHeight: leafRow.simple ? chips.childrenRect.height : pickers.implicitHeight

            Flow {
                id: chips
                visible: leafRow.simple
                width: parent.width
                spacing: Style.space(6)
                Repeater {
                    model: leafRow.simple && leafRow.selected
                        ? MotionState.simpleStyleOptions(leafRow.meta.family || "", leafRow.styleValue) : []
                    Button {
                        required property string modelData
                        text: modelData
                        bordered: true
                        fontSize: Style.font.bodySmall
                        selected: MotionState.simpleStyleLabel(leafRow.meta.family || "", leafRow.styleValue) === modelData
                        onClicked: root.setStyle(leafRow.leafName,
                                                 MotionState.simpleStyleToken(leafRow.meta.family || "", modelData))
                    }
                }
            }
            RowLayout {
                id: pickers
                visible: !leafRow.simple
                width: parent.width
                spacing: Style.space(10)
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    spacing: Style.space(4)
                    Label { text: "Curve"; color: root.soft; font.pixelSize: Style.font.caption }
                    Picker {
                        Layout.fillWidth: true
                        current: String(root.entryVal(leafRow.leafName, "bezier", "default"))
                        options: root.curveOptions()
                        onPicked: function(v) { root.setBezier(leafRow.leafName, v) }
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    opacity: leafRow.hasStyles ? 1 : 0
                    enabled: leafRow.hasStyles
                    spacing: Style.space(4)
                    Label { text: "Style"; color: root.soft; font.pixelSize: Style.font.caption }
                    Picker {
                        Layout.fillWidth: true
                        current: leafRow.styleValue
                        options: MotionState.styleOptions(leafRow.meta.family || "", leafRow.styleValue)
                            .map(function (s) { return { value: s, label: s || "none" } })
                        onPicked: function(v) { root.setStyle(leafRow.leafName, v) }
                    }
                }
            }
        }
    }

    // ---- window -----------------------------------------------------------------
    FloatingWindow {
        id: window
        title: "OmaMotion — Hyprland motion studio"
        color: Commons.Color.background
        implicitWidth: 1180
        implicitHeight: 780
        minimumSize: Qt.size(940, 620)

        onVisibleChanged: {
            if (!visible && !root.closingFromHost && root.shell && typeof root.shell.hide === "function")
                root.shell.hide(root.pluginId)
        }

        FocusScope {
            id: focusScope
            anchors.fill: parent
            focus: true

            Keys.priority: Keys.AfterItem
            Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Escape) {
                    if (root.restoreDiff) root.cancelRestore("Restore cancelled")
                    else root.requestClose()
                    event.accepted = true
                }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Style.space(20)
                spacing: Style.space(14)

                // Header -----------------------------------------------------
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(8)

                    MotionCurve {
                        Layout.preferredWidth: Style.space(26)
                        Layout.preferredHeight: Style.space(26)
                        lineWidth: 2.5
                        motions: [{ ms: 1, curve: { p1: [0.3, 1.6], p2: [0.5, 0.9] } }]
                    }
                    Label {
                        text: "OmaMotion"
                        font.pixelSize: Math.round(Style.font.heading * 1.25)
                        font.weight: Font.Bold
                    }
                    Item { Layout.fillWidth: true }
                    Button {
                        text: "Simple"
                        selected: !root.advancedMode
                        onClicked: root.advancedMode = false
                    }
                    Button {
                        text: "Advanced"
                        selected: root.advancedMode
                        onClicked: root.advancedMode = true
                    }
                }

                // Animations switched off --------------------------------------
                Rectangle {
                    visible: animationStatus.off
                    Layout.fillWidth: true
                    implicitHeight: offRow.implicitHeight + Style.space(16)
                    radius: root.corner
                    color: Qt.alpha(Commons.Color.urgent, 0.14)
                    border.width: 1
                    border.color: Qt.alpha(Commons.Color.urgent, 0.6)

                    RowLayout {
                        id: offRow
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Style.space(14)
                        anchors.rightMargin: Style.space(8)
                        spacing: Style.space(12)
                        Label {
                            Layout.fillWidth: true
                            text: animationStatus.message
                            wrapMode: Text.WordWrap
                        }
                        Button {
                            text: "Enable animations"
                            bordered: true
                            tooltipText: "Runs omarchy toggle animations on, which also allows blur and shadows"
                            enabled: !animationStatus.enabling
                            onClicked: animationStatus.enable()
                        }
                    }
                }

                // Presets --------------------------------------------------------
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(8)
                    Heading { text: "Presets"; Layout.fillWidth: true }
                    TextField {
                        id: customPresetField
                        Layout.preferredWidth: Style.space(220)
                        placeholderText: "Name this setup"
                        text: root.customPresetName
                        onTextChanged: root.customPresetName = text
                        onAccepted: root.saveCustomPreset()
                    }
                    Button {
                        text: root.confirmReplace !== "" && root.confirmReplace === root.customPresetName.trim()
                            ? "Replace preset" : "Save preset"
                        bordered: true
                        enabled: !presetFile.busy && presetFile.ready && !root.configLocked
                        onClicked: root.saveCustomPreset()
                    }
                }

                Flickable {
                    id: presetStrip
                    readonly property real gap: Style.space(10)
                    readonly property int count: MotionState.VIBES.length + presetFile.presets.length
                    readonly property real cardWidth:
                        Math.max(Style.space(176), (width - gap * (count - 1)) / count)

                    Layout.fillWidth: true
                    Layout.preferredHeight: Style.space(68) + (contentWidth > width + 1 ? Style.space(10) : 0)
                    contentWidth: presetRow.width
                    contentHeight: Style.space(68)
                    flickableDirection: Flickable.HorizontalFlick
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true
                    ScrollBar.horizontal: ScrollBar {}

                    WheelHandler {
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: function(event) {
                            var delta = event.angleDelta.x || event.angleDelta.y
                            presetStrip.contentX = Math.max(0, Math.min(presetStrip.contentWidth - presetStrip.width,
                                                                       presetStrip.contentX - delta))
                        }
                    }

                    Row {
                        id: presetRow
                        spacing: presetStrip.gap

                        Repeater {
                            model: MotionState.VIBES
                            PresetCard {
                                required property var modelData
                                width: presetStrip.cardWidth
                                name: modelData.name
                                description: modelData.desc
                                motionState: MotionState.applyPreset(root.state, modelData.id)
                                active: root.activeVibe === modelData.id
                                enabled: !root.configLocked && !configWriter.busy
                                onHoveredChanged: root.hoverPreset("stock " + name, motionState, hovered)
                                onChosen: root.applyPreset(modelData.id)
                            }
                        }
                        Repeater {
                            model: presetFile.presets
                            PresetCard {
                                required property var modelData
                                width: presetStrip.cardWidth
                                name: modelData.name
                                description: "Saved preset"
                                motionState: MotionState.completed(modelData.state)
                                editable: !presetFile.busy
                                active: root.activeVibe === "" && root.activeCustom === modelData.name
                                enabled: !root.configLocked && !configWriter.busy
                                onHoveredChanged: root.hoverPreset("saved " + name, motionState, hovered)
                                onChosen: root.applyCustomPreset(modelData)
                                onRenamed: function(name) { root.renamePreset(modelData.name, name) }
                                onRemoved: root.deletePreset(modelData.name)
                            }
                        }
                    }
                }

                // Body ---------------------------------------------------------
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 0
                    spacing: Style.space(16)

                    Flickable {
                        id: leafList
                        enabled: !root.configLocked
                        opacity: enabled ? 1 : 0.5
                        Layout.preferredWidth: Style.space(430)
                        Layout.fillHeight: true
                        Layout.minimumHeight: 0
                        contentWidth: width
                        contentHeight: leafColumn.height
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: ScrollBar {}

                        Column {
                            id: leafColumn
                            width: leafList.width - Style.space(10)
                            spacing: Style.space(14)

                            Repeater {
                                model: root.advancedMode
                                       ? MotionState.GROUP_ORDER
                                       : MotionState.simpleGroupNames()

                                delegate: Column {
                                    id: group
                                    required property string modelData
                                    visible: leafRepeater.count > 0
                                    width: leafColumn.width
                                    spacing: Style.space(6)

                                    Heading { text: group.modelData }
                                    Card {
                                        width: parent.width
                                        height: rows.height + Style.space(8)
                                        Column {
                                            id: rows
                                            x: Style.space(4)
                                            y: Style.space(4)
                                            width: parent.width - Style.space(8)
                                            Repeater {
                                                id: leafRepeater
                                                model: root.advancedMode
                                                    ? root.leavesInGroup(group.modelData)
                                                    : MotionState.simpleGroupLeaves(group.modelData)
                                                delegate: LeafRow {
                                                    required property string modelData
                                                    width: rows.width
                                                    leafName: modelData
                                                    simple: !root.advancedMode
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    ColumnLayout {
                        id: rightSide
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: 0
                        spacing: Style.space(10)

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: Style.space(80)

                            MotionStage {
                                id: stage
                                // Keep a screen's proportions whatever the space.
                                readonly property real ratio: 16 / 10
                                width: Math.min(parent.width, parent.height * ratio)
                                height: width / ratio
                                anchors.centerIn: parent
                                radius: root.corner
                                spec: ({ state: root.hoveredState || root.state })
                                leaf: root.selectedLeaf
                                playlist: root.hoveredState ? ["windowsIn", "workspaces", "layersIn"] : []
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Style.space(8)
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: Style.space(2)
                                Label {
                                    Layout.fillWidth: true
                                    text: MotionState.leafLabel(stage.currentLeaf)
                                    font.weight: Font.DemiBold
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: MotionState.describe(root.hoveredState || root.state, stage.currentLeaf)
                                    color: root.soft
                                    font.pixelSize: Style.font.caption
                                }
                            }
                            Button {
                                text: "Slow motion"
                                bordered: true
                                selected: stage.rate < 1
                                tooltipText: "Play the preview at a fifth of its speed"
                                onClicked: { stage.rate = stage.rate < 1 ? 1 : 0.2; stage.replay() }
                            }
                            Button {
                                text: "Replay"
                                bordered: true
                                onClicked: stage.replay()
                            }
                        }

                        // Curves ---------------------------------------------------
                        Card {
                            id: curveTools
                            visible: root.advancedMode
                            enabled: !root.configLocked
                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.min(Style.space(270), rightSide.height * 0.48)

                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: Style.space(10)
                                spacing: Style.space(12)

                                CurveEditor {
                                    id: curveEditor
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    sweepMs: root.previewDurationHint()
                                    onEdited: root.commitCurve()
                                }

                                ColumnLayout {
                                    Layout.fillWidth: false
                                    Layout.preferredWidth: Style.space(236)
                                    Layout.fillHeight: true
                                    spacing: Style.space(8)

                                    Flickable {
                                        id: curveShelf
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        contentHeight: curveGrid.height
                                        clip: true
                                        boundsBehavior: Flickable.StopAtBounds
                                        ScrollBar.vertical: ScrollBar {}

                                        Grid {
                                            id: curveGrid
                                            columns: 2
                                            spacing: Style.space(6)
                                            Repeater {
                                                model: root.curveNames
                                                Rectangle {
                                                    id: curveChip
                                                    required property string modelData
                                                    readonly property bool active: root.activeCurve === modelData
                                                    width: (curveShelf.width - Style.space(14)) / 2
                                                    height: Style.space(58)
                                                    radius: root.corner
                                                    color: active ? Qt.alpha(Commons.Color.accent, 0.14)
                                                        : Qt.alpha(Commons.Color.foreground, chipHover.hovered ? 0.1 : 0.05)
                                                    border.width: active ? 1 : 0
                                                    border.color: Commons.Color.accent
                                                    HoverHandler { id: chipHover; cursorShape: Qt.PointingHandCursor }
                                                    TapHandler { onTapped: root.selectCurve(curveChip.modelData) }
                                                    MotionCurve {
                                                        anchors.top: parent.top
                                                        anchors.topMargin: Style.space(6)
                                                        anchors.horizontalCenter: parent.horizontalCenter
                                                        width: Style.space(44)
                                                        height: Style.space(28)
                                                        lineColor: curveChip.active ? Commons.Color.accent : root.soft
                                                        // Wrapped fresh so dragging a handle redraws it.
                                                        motions: root.state.curves[curveChip.modelData]
                                                            ? [{ ms: 1, curve: root.state.curves[curveChip.modelData] }] : []
                                                    }
                                                    Label {
                                                        anchors.bottom: parent.bottom
                                                        anchors.bottomMargin: Style.space(5)
                                                        x: Style.space(4)
                                                        width: parent.width - Style.space(8)
                                                        horizontalAlignment: Text.AlignHCenter
                                                        text: curveChip.modelData
                                                        font.pixelSize: Style.font.caption
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    TextField {
                                        id: newCurveName
                                        Layout.fillWidth: true
                                        placeholderText: "New curve name"
                                        onAccepted: root.addCustomCurve()
                                    }
                                    RowLayout {
                                        spacing: Style.space(6)
                                        Button {
                                            text: "Duplicate"
                                            bordered: true
                                            onClicked: root.addCustomCurve()
                                        }
                                        Button {
                                            text: "Delete"
                                            // Stock curves stay, and so does one still in use.
                                            visible: !MotionState.isEditableCurve(root.activeCurve)
                                            enabled: !root.curveUsage(root.activeCurve)
                                            tooltipText: enabled ? "" : "In use by an animation"
                                            opacity: enabled ? 1 : 0.4
                                            onClicked: root.removeCustomCurve()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Footer ----------------------------------------------------------
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(8)

                    Rectangle {
                        width: Style.space(8); height: width; radius: width / 2
                        color: root.configLocked && !configWriter.reading ? Commons.Color.urgent : Commons.Color.accent
                    }
                    Label {
                        Layout.fillWidth: true
                        text: root.statusText
                        color: root.soft
                        font.pixelSize: Style.font.bodySmall
                    }
                    Button {
                        text: "Reload"
                        bordered: true
                        visible: root.configLocked && !configWriter.reading
                        enabled: !configWriter.busy && !currentReader.busy
                        onClicked: root.reloadFromDisk()
                    }
                    // Recovery hatch: every write leaves the previous file in
                    // looknfeel.lua.omamotion.bak, so a bad edit is undoable.
                    Button {
                        text: "Restore backup"
                        visible: root.backupAvailable
                        enabled: !configWriter.busy && !currentReader.busy
                        onClicked: root.reviewRestore()
                    }
                    Button {
                        enabled: !root.configLocked && !configWriter.busy
                        text: root.confirmReset ? "Confirm reset" : "Reset all"
                        onClicked: root.resetAll()
                    }
                }
            }

            // Restore review --------------------------------------------------
            Rectangle {
                anchors.fill: parent
                visible: root.restoreDiff !== null
                color: Commons.Color.background

                // Keep clicks and scrolling away from the studio underneath.
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    onWheel: function(wheel) { wheel.accepted = true }
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Style.space(20)
                    spacing: Style.space(14)

                    Label {
                        text: "Restore backup?"
                        font.pixelSize: Math.round(Style.font.heading * 1.25)
                        font.weight: Font.Bold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: "This replaces all of looknfeel.lua, including edits made outside OmaMotion. "
                            + "Lines marked - will be removed and lines marked + will come back. "
                            + "The current file becomes the new backup, so you can undo this."
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        color: root.soft
                    }
                    Card {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        ListView {
                            anchors.fill: parent
                            anchors.margins: Style.space(8)
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            ScrollBar.vertical: ScrollBar {}
                            model: root.restoreDiff || []

                            delegate: Rectangle {
                                required property var modelData
                                readonly property color tint: modelData.op === "-" ? Commons.Color.urgent : Commons.Color.accent
                                width: ListView.view.width
                                height: line.implicitHeight + Style.space(6)
                                color: Qt.alpha(tint, 0.1)
                                Label {
                                    id: line
                                    x: Style.space(8)
                                    width: parent.width - Style.space(16)
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: parent.modelData.op + "  " + parent.modelData.text
                                    wrapMode: Text.WrapAnywhere
                                    elide: Text.ElideNone
                                    font.pixelSize: Style.font.bodySmall
                                }
                            }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Style.space(8)
                        Item { Layout.fillWidth: true }
                        Button { text: "Cancel"; bordered: true; onClicked: root.cancelRestore("Restore cancelled") }
                        Button { text: "Restore"; bordered: true; selected: true; onClicked: root.restoreBackup() }
                    }
                }
            }
        }
    }
}
