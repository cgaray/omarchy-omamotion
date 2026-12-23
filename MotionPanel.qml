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

    function open(payloadJson) {
        closingFromHost = false
        restoreDiff = null
        lockReason = "Loading settings…"
        window.visible = true
        configWriter.read()
        configWriter.probe()
        presetFile.load()
        animationStatus.check()
        focusScope.forceActiveFocus()
    }

    function close() {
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
    property string hoveredVibe: ""
    property bool editingCurves: false
    property string selectedPreset: ""
    // Leaves outside Omarchy's defaults, listed in Advanced mode. Kept apart
    // from state so that editing a value does not rebuild every row.
    property var extraLeaves: []
    // Lines a restore would change, or null when none is being reviewed.
    property var restoreDiff: null
    // Shown instead of the usual status once the next load finishes.
    property string loadedNote: ""

    readonly property var previewState: hoveredVibe === ""
        ? state
        : MotionState.applyPreset(state, hoveredVibe)

    readonly property string activeVibe: {
        return configLocked ? "" : MotionState.currentVibe(state)
    }

    // ---- persistence --------------------------------------------------------
    // No FileView is pointed at looknfeel.lua or at its backup: FileView
    // opens and loads before QML can check anything, so a planted symlink,
    // fifo or oversized file would already have been followed or slurped.
    // Every read and write of both paths goes through SafeFile's helper.
    readonly property string configPath:
        Quickshell.env("HOME") + "/.config/hypr/looknfeel.lua"

    SafeFile {
        id: configWriter
        checkChanges: true
        path: root.configPath
        onLoaded: function (ok, text, message) { root.ingestDisk(ok, text, message) }
        onWritten: function (ok, message) { root.onConfigWritten(ok, message) }
        onRestored: function (ok, message) { root.onConfigRestored(ok, message) }
        onProbed: function (available) { root.backupAvailable = available }
    }

    PresetFile {
        id: presetFile
        onErrorChanged: if (error) root.statusText = error
        onWritten: function(ok, message) {
            if (ok) {
                accept(true, readText, "")
                root.customPresetName = ""
                root.selectedPreset = root.pendingSelection
            }
            root.statusText = ok ? root.presetDone : "Could not update presets — " + message
        }
        onPresetsChanged: {
            if (!presets.some(function (p) { return p.name === root.selectedPreset }))
                root.selectedPreset = ""
        }
    }

    AnimationStatus { id: animationStatus }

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
    property string pendingSelection: ""

    function writePresets(result, done, selection) {
        if (!result.ok) {
            statusText = result.error
            return
        }
        presetDone = done
        pendingSelection = selection
        statusText = "Saving presets…"
        presetFile.write(result.text)
    }

    function renamePreset() {
        if (!presetFile.ready || presetFile.busy || selectedPreset === "") return
        var name = customPresetName.trim()
        if (name === "") {
            statusText = "Type the new name in the preset name field first"
            return
        }
        writePresets(PresetStore.rename(presetFile.presets, selectedPreset, name), "Preset renamed", name)
    }

    property bool confirmDelete: false
    onSelectedPresetChanged: confirmDelete = false
    Timer { id: deleteArm; interval: 3000; onTriggered: root.confirmDelete = false }

    function deletePreset() {
        if (!presetFile.ready || presetFile.busy || selectedPreset === "") return
        if (!confirmDelete) {
            confirmDelete = true
            deleteArm.restart()
            return
        }
        confirmDelete = false
        writePresets(PresetStore.remove(presetFile.presets, selectedPreset), "Preset deleted", "")
    }

    function saveCustomPreset() {
        if (!presetFile.ready || presetFile.busy || configLocked) return
        var name = customPresetName.trim()
        if (name === "") {
            statusText = "Enter a name for this preset"
            return
        }
        writePresets(PresetStore.upsert(presetFile.presets, name, root.state), "Preset saved", name)
    }

    function markChanged(label) {
        if (configLocked) { statusText = lockReason; return }
        statusText = label ? label + " — unsaved" : "Unsaved"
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
        if (configWriter.busy) { saveTimer.restart(); return }
        if (root.configLocked) {
            root.statusText = root.lockReason
            return
        }
        var body = LuaConfig.generateBody(root.state)
        var nextText = LuaConfig.applyToText(root.fileText, body)
        root.pendingRemoval = false
        root.statusText = "Saving..."
        configWriter.write(nextText)
    }

    function onConfigWritten(ok, message) {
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
        if (ok) {
            loadedNote = "Restored looknfeel.lua — the replaced version is now the backup"
            reloadFromDisk()
        } else root.statusText = "Could not restore — " + message
    }

    // Recover from a refused save without closing the studio. The edits that
    // could not be saved are dropped in favour of what is on disk.
    function reloadFromDisk() {
        if (configWriter.busy) return
        saveTimer.stop()
        lockReason = "Reloading settings…"
        configWriter.read()
    }

    // A save during the review would replace the backup being reviewed, so
    // hold a pending one until the restore is called off.
    property bool heldSave: false

    function reviewRestore() {
        heldSave = saveTimer.running
        saveTimer.stop()
        statusText = "Comparing with the backup…"
        backupReader.read()
    }

    function cancelRestore(reason) {
        restoreDiff = null
        statusText = lockReason || reason
        if (heldSave) saveTimer.restart()
        heldSave = false
    }

    function restoreBackup() {
        restoreDiff = null
        heldSave = false
        saveTimer.stop()
        root.statusText = "Restoring backup..."
        configWriter.restore()
    }

    function ingestDisk(ok, text, message) {
        var result = ok ? LuaConfig.readState(text) : { error: message }
        root.lockReason = result.error
        root.fileText = configLocked ? "" : text
        root.state = result.state || MotionState.defaultState()
        root.statusText = lockReason || loadedNote || (result.found ? "Saved" : "Using desktop defaults")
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
        if (Object.keys(state.curves).length >= 64) { statusText = "Curve limit reached"; return }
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
    function setBezier(leaf, nm) { state.animations[leaf].bezier = nm; markChanged(leaf) }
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
        state = MotionState.defaultState()
        refreshExtraLeaves()
        selectCurve("easeOutQuint")
        selectedLeaf = "windowsIn"
        statusText = "Removing managed block..."
        configWriter.write(nextText)
    }

    // ---- inline row component ----------------------------------------------------
    component LeafRow: Rectangle {
        id: leafRow

        property string leafName: ""
        property bool simple: false
        readonly property var meta: MotionState.leafMeta(leafName) || {}
        readonly property bool hasSpeed: meta.speed !== undefined
            || (root.entryVal(leafName, "speed", null) !== null)
        readonly property bool hasBezier: meta.bezier !== undefined
        readonly property bool hasStyles: simple
            ? MotionState.simpleStylesFor(meta.family || "") !== null
            : MotionState.stylesFor(meta.family || "").length > 1
                || root.entryVal(leafName, "style", "") !== ""
        readonly property bool previewing: root.selectedLeaf === leafName

        width: leafList.width
        height: rowInner.height + Style.space(3)
        radius: 6
        color: mouse.containsMouse || previewing
               ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.10)
               : "transparent"
        Behavior on color { ColorAnimation { duration: Style.duration(90) } }

        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            onClicked: root.selectedLeaf = leafRow.leafName
        }

        Column {
            id: rowInner
            x: Style.space(2)
            spacing: Style.space(2)

            Item {
                width: leafRow.width - Style.space(4)
                height: Math.max(sw.implicitHeight, Style.space(6))

                ToggleSwitch {
                    id: sw
                    width: implicitWidth
                    height: implicitHeight
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    checked: !!root.entryVal(leafRow.leafName, "enabled", false)
                    onToggled: root.setEnabled(leafRow.leafName, !checked)
                }

                Text {
                    anchors.left: sw.right
                    anchors.leftMargin: Style.space(3)
                    anchors.right: speedRow.visible ? speedRow.left : parent.right
                    anchors.rightMargin: Style.space(2)
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: {
                        var label = leafRow.simple
                            ? MotionState.leafLabel(leafRow.leafName)
                            : leafRow.leafName
                        return leafRow.previewing ? label + "  ◀" : label
                    }
                    elide: Text.ElideRight
                    color: leafRow.previewing ? Commons.Color.accent : Commons.Color.foreground
                    font.family: Style.font.family
                    font.pixelSize: Style.font.bodySmall
                }

                Row {
                    id: speedRow
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    visible: leafRow.hasSpeed
                    spacing: Style.space(2)

                    Text {
                        text: leafRow.simple
                              ? MotionState.speedWord(root.entryVal(leafRow.leafName, "speed", 0))
                              : Number(root.entryVal(leafRow.leafName, "speed", 0)).toFixed(2)
                        color: Commons.Color.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        width: leafRow.simple ? 70 : 32
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    PanelSlider {
                        id: speedSlider
                        width: 130
                        anchors.verticalCenter: parent.verticalCenter
                        minimum: MotionState.SPEED_MIN
                        maximum: MotionState.SPEED_MAX
                        step: 0.01
                        value: root.entryVal(leafRow.leafName, "speed", 1)
                        onMoved: function(v) { root.setSpeed(leafRow.leafName, v) }
                    }
                }
            }

            Row {
                visible: (leafRow.hasBezier && !leafRow.simple) || leafRow.hasStyles
                spacing: Style.space(2)

                Dropdown {
                    visible: leafRow.hasBezier && !leafRow.simple
                    width: 150
                    value: String(root.entryVal(leafRow.leafName, "bezier", ""))
                    options: root.curveOptions()
                    onChanged: function(v) { root.setBezier(leafRow.leafName, v) }
                }
                Dropdown {
                    visible: leafRow.hasStyles
                    width: 170
                    showLabel: false
                    value: leafRow.simple
                        ? MotionState.simpleStyleLabel(leafRow.meta.family || "",
                                                       String(root.entryVal(leafRow.leafName, "style", "")))
                        : String(root.entryVal(leafRow.leafName, "style", ""))
                    options: leafRow.simple
                        ? MotionState.simpleStyleOptions(leafRow.meta.family || "",
                                                         String(root.entryVal(leafRow.leafName, "style", "")))
                        : MotionState.styleOptions(leafRow.meta.family || "",
                                                   String(root.entryVal(leafRow.leafName, "style", "")))
                    onChanged: function(v) {
                        if (leafRow.simple)
                            root.setStyle(leafRow.leafName,
                                          MotionState.simpleStyleToken(leafRow.meta.family || "", v))
                        else
                            root.setStyle(leafRow.leafName, v)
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
        implicitWidth: 960
        implicitHeight: 620
        minimumSize: Qt.size(840, 500)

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
                anchors.margins: Style.space(4)
                spacing: Style.space(3)

                // Header -----------------------------------------------------
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(3)

                    Text {
                        text: "OmaMotion"
                        color: Commons.Color.foreground
                        font.family: Style.font.family
                        font.pixelSize: Style.font.heading
                        font.weight: Font.DemiBold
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
                    Button {
                        enabled: !root.configLocked && !configWriter.busy
                        text: root.confirmReset ? "Confirm reset" : "Reset all"
                        onClicked: root.resetAll()
                    }
                    // Recovery hatch: every write leaves the previous file in
                    // looknfeel.lua.omamotion.bak, so a bad edit is undoable.
                    Button {
                        text: "Restore backup"
                        visible: root.backupAvailable
                        enabled: !configWriter.busy
                        onClicked: root.reviewRestore()
                    }
                }

                RowLayout {
                    visible: animationStatus.off
                    Layout.fillWidth: true
                    spacing: Style.space(3)

                    Text {
                        Layout.fillWidth: true
                        text: animationStatus.message
                        textFormat: Text.PlainText
                        wrapMode: Text.WordWrap
                        color: Commons.Color.urgent
                        font.family: Style.font.family
                        font.pixelSize: Style.font.bodySmall
                    }
                    Button {
                        text: "Enable animations"
                        tooltipText: "Runs omarchy toggle animations on, which also allows blur and shadows"
                        enabled: !animationStatus.enabling
                        onClicked: animationStatus.enable()
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(2)

                    Repeater {
                        model: MotionState.VIBES

                        delegate: Rectangle {
                            id: vibeCard

                            required property var modelData
                            readonly property bool active: root.activeVibe === modelData.id

                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Layout.preferredHeight: Style.font.body + Style.font.caption + Style.space(10)
                            radius: 8
                            color: mouse.containsMouse
                                   ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.08)
                                   : "transparent"
                            border.width: active ? 2 : 1
                            border.color: active ? Commons.Color.accent
                                                 : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.25)
                            Behavior on border.color { ColorAnimation { duration: Style.duration(120) } }

                            MouseArea {
                                id: mouse
                                enabled: !root.configLocked && !configWriter.busy
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: {
                                    root.hoveredVibe = vibeCard.modelData.id
                                    Qt.callLater(function() { previewStage.trigger("open") })
                                }
                                onExited: {
                                    if (root.hoveredVibe !== vibeCard.modelData.id) return
                                    root.hoveredVibe = ""
                                    Qt.callLater(function() { previewStage.trigger("open") })
                                }
                                onClicked: {
                                    root.selectedLeaf = "windowsIn"
                                    root.applyPreset(vibeCard.modelData.id)
                                }
                            }

                            Column {
                                id: vibeColumn
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.margins: Style.space(3)
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: Style.space(1)

                                Text {
                                    text: vibeCard.modelData.name
                                    textFormat: Text.PlainText
                                    color: vibeCard.active ? Commons.Color.accent : Commons.Color.foreground
                                    font.family: Style.font.family
                                    font.pixelSize: Style.font.body
                                    font.weight: Font.DemiBold
                                }
                                Text {
                                    width: parent.width
                                    text: vibeCard.modelData.desc
                                    textFormat: Text.PlainText
                                    color: Commons.Color.muted
                                    font.family: Style.font.family
                                    font.pixelSize: Style.font.caption
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(2)

                    TextField {
                        id: customPresetField
                        Layout.preferredWidth: 220
                        placeholderText: "name this setup"
                        text: root.customPresetName
                        onTextChanged: root.customPresetName = text
                        onAccepted: root.saveCustomPreset()
                    }
                    Button {
                        text: "Save preset"
                        enabled: !presetFile.busy && presetFile.ready && !root.configLocked
                        onClicked: root.saveCustomPreset()
                    }
                    Item { Layout.fillWidth: true }
                    Dropdown {
                        id: presetPicker
                        visible: presetFile.presets.length > 0
                        Layout.preferredWidth: 200
                        options: [{ value: "", label: "Manage saved presets" }].concat(
                            presetFile.presets.map(function (p) { return p.name }))
                        value: root.selectedPreset
                        // Picking an option assigns value, which drops the binding.
                        onChanged: function(name) {
                            root.selectedPreset = name
                            presetPicker.value = Qt.binding(function () { return root.selectedPreset })
                        }
                    }
                    Button {
                        visible: root.selectedPreset !== ""
                        text: "Rename"
                        tooltipText: "Rename to the name typed on the left"
                        enabled: !presetFile.busy && presetFile.ready
                        onClicked: root.renamePreset()
                    }
                    Button {
                        visible: root.selectedPreset !== ""
                        text: root.confirmDelete ? "Confirm delete" : "Delete"
                        enabled: !presetFile.busy && presetFile.ready
                        onClicked: root.deletePreset()
                    }
                    Text {
                        visible: presetFile.presets.length === 0
                        textFormat: Text.PlainText
                        text: "Saved presets appear in the bar"
                        color: Commons.Color.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        Layout.alignment: Qt.AlignVCenter
                    }
                }

                PanelSeparator { Layout.fillWidth: true }

                // Body ---------------------------------------------------------
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 0
                    spacing: Style.space(4)

                    Flickable {
                        id: leafList
                        enabled: !root.configLocked
                        Layout.preferredWidth: 400
                        Layout.fillHeight: true
                        Layout.minimumHeight: 0
                        contentWidth: width
                        contentHeight: leafColumn.height
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: ScrollBar {}

                        Column {
                            id: leafColumn
                            width: leafList.width
                            spacing: Style.space(1)

                            Repeater {
                                model: root.advancedMode
                                       ? MotionState.GROUP_ORDER
                                       : MotionState.simpleGroupNames()

                                delegate: Column {
                                    required property string modelData
                                    visible: modelData !== "Other" || leafRepeater.count > 0
                                    width: leafColumn.width
                                    spacing: Style.space(1)

                                    PanelSectionHeader {
                                        width: parent.width
                                        text: modelData.toUpperCase()
                                        topPadding: Style.space(3)
                                        bottomPadding: Style.space(1)
                                    }

                                    Repeater {
                                        id: leafRepeater
                                        model: root.advancedMode
                                            ? root.leavesInGroup(modelData)
                                            : MotionState.simpleGroupLeaves(modelData)

                                        delegate: LeafRow {
                                            leafName: modelData
                                            simple: !root.advancedMode
                                        }
                                    }
                                }
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: 0
                        spacing: Style.space(2)

                        RowLayout {
                            visible: root.advancedMode
                            Layout.fillWidth: true
                            Button {
                                text: "Preview"
                                selected: !root.editingCurves
                                onClicked: root.editingCurves = false
                            }
                            Button {
                                text: "Curves"
                                selected: root.editingCurves
                                onClicked: root.editingCurves = true
                            }
                        }

                        ColumnLayout {
                            id: curveTools
                            enabled: !root.configLocked
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumWidth: 0
                            visible: root.advancedMode && root.editingCurves
                            spacing: Style.space(2)

                            Dropdown {
                                Layout.fillWidth: true
                                options: Object.keys(root.state.curves)
                                value: root.activeCurve
                                onChanged: function(name) { root.selectCurve(name) }
                            }

                            CurveEditor {
                                id: curveEditor
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                sweepMs: root.previewDurationHint()
                                onEdited: root.commitCurve()
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Style.space(2)

                                TextField {
                                    id: newCurveName
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 60
                                    placeholderText: "new curve name"
                                    onAccepted: root.addCustomCurve()
                                }
                                Button { text: "Duplicate"; onClicked: root.addCustomCurve() }
                                Button {
                                    text: "Delete"
                                    enabled: !MotionState.isEditableCurve(root.activeCurve) && !root.curveUsage(root.activeCurve)
                                    onClicked: root.removeCustomCurve()
                                }
                            }
                        }

                        PreviewStage {
                            id: previewStage
                            visible: !curveTools.visible
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spec: ({
                                entry: root.previewState.animations[root.hoveredVibe === ""
                                    ? root.selectedLeaf : "windowsIn"],
                                curves: root.previewState.curves
                            })
                        }
                    }
                }

                // Footer ----------------------------------------------------------
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(3)

                    Text {
                        Layout.fillWidth: true
                        text: root.statusText
                        // Parser and preset errors quote text from the files
                        // they failed on, so never let Qt sniff this as HTML.
                        textFormat: Text.PlainText
                        color: Commons.Color.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                    }
                    Button {
                        text: "Reload"
                        visible: root.configLocked && !configWriter.reading
                        enabled: !configWriter.busy
                        onClicked: root.reloadFromDisk()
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
                    anchors.margins: Style.space(4)
                    spacing: Style.space(3)

                    Text {
                        text: "Restore backup?"
                        color: Commons.Color.foreground
                        font.family: Style.font.family
                        font.pixelSize: Style.font.heading
                        font.weight: Font.DemiBold
                    }
                    Text {
                        Layout.fillWidth: true
                        text: "This replaces all of looknfeel.lua, including edits made outside OmaMotion. "
                            + "Lines marked - will be removed and lines marked + will come back. "
                            + "The current file becomes the new backup, so you can undo this."
                        wrapMode: Text.WordWrap
                        color: Commons.Color.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.bodySmall
                    }
                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: ScrollBar {}
                        model: root.restoreDiff || []

                        delegate: Text {
                            required property var modelData
                            width: ListView.view.width
                            text: modelData.op + " " + modelData.text
                            textFormat: Text.PlainText
                            wrapMode: Text.WrapAnywhere
                            color: modelData.op === "-" ? Commons.Color.urgent : Commons.Color.accent
                            font.family: Style.font.family
                            font.pixelSize: Style.font.bodySmall
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Style.space(3)
                        Item { Layout.fillWidth: true }
                        Button { text: "Cancel"; onClicked: root.cancelRestore("Restore cancelled") }
                        Button { text: "Restore"; onClicked: root.restoreBackup() }
                    }
                }
            }
        }
    }
}
