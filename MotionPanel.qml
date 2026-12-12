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
        lockReason = "Loading settings…"
        window.visible = true
        configWriter.read()
        configWriter.probe()
        presetsReady = false
        presetFile.read()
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
    property var customPresets: []
    property bool presetsReady: false
    property bool pendingRemoval: false
    readonly property bool configLocked: lockReason !== ""
    property string lockReason: ""
    property bool backupAvailable: false
    property string hoveredVibe: ""
    property bool editingCurves: false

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

    // presets.json is user data on a predictable path, so it gets the same
    // guarded treatment as the config: no FileView, no follow, bounded read.
    SafeFile {
        id: presetFile
        path: Quickshell.env("HOME") + "/.config/omarchy/plugins/io.github.cgaray.omamotion/presets.json"
        onLoaded: function (ok, text, message) { root.loadCustomPresets(ok, text) }
        onWritten: function (ok, message) { root.onPresetWritten(ok, message) }
    }

    SafeFile {
        id: legacyPresetFile
        path: Quickshell.env("HOME") + "/.config/omamotion/presets.json"
        onLoaded: function (ok, text, message) { root.migrateLegacyPresets(ok, text) }
    }

    function loadCustomPresets(ok, text) {
        var result = PresetStore.parse(text)
        presetsReady = (ok || presetFile.readCode === 24) && result.ok
        customPresets = result.presets
        if (!presetsReady) statusText = result.error || "Could not read presets"
        else if (!customPresets.length) legacyPresetFile.read()
    }

    function migrateLegacyPresets(ok, text) {
        if (!ok || customPresets.length > 0) return
        var result = PresetStore.parse(text)
        if (!result.ok || result.presets.length === 0) return
        presetFile.write(JSON.stringify(result.presets))
    }

    function onPresetWritten(ok, message) {
        if (ok) {
            customPresets = PresetStore.parse(presetFile.readText).presets
            customPresetName = ""
        }
        statusText = ok ? "Preset saved" : "Preset could not be written — " + message
    }

    function saveCustomPreset() {
        if (!presetsReady || presetFile.busy || configLocked) return
        var name = customPresetName.trim()
        if (name === "") {
            statusText = "Enter a name for this preset"
            return
        }
        var result = PresetStore.upsert(customPresets, name, root.state)
        if (!result.ok) {
            statusText = result.error
            return
        }
        statusText = "Saving preset…"
        presetFile.write(result.text)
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
            : "Saved — Hyprland applies live"
        root.backupAvailable = true      // the write just snapshotted one
    }

    function onConfigRestored(ok, message) {
        root.statusText = ok
            ? "Restored looknfeel.lua from OmaMotion's backup"
            : "Could not restore — " + message
        if (ok) { lockReason = "Reloading settings…"; configWriter.read() }
    }

    function restoreBackup() {
        saveTimer.stop()
        root.statusText = "Restoring backup..."
        configWriter.restore()
    }

    function ingestDisk(ok, text, message) {
        var result = ok ? LuaConfig.readState(text) : { error: message }
        root.lockReason = result.error
        root.fileText = configLocked ? "" : text
        root.state = result.state || MotionState.defaultState()
        root.statusText = lockReason || (result.found ? "Saved" : "Using desktop defaults")
        if (!root.state.curves[activeCurve]) activeCurve = "easeOutQuint"
        refreshEditor()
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
        var wanted = newCurveName.text.trim().replace(/[^A-Za-z0-9_-]/g, "")
        if (Object.keys(state.curves).length >= 64) { statusText = "Curve limit reached"; return }
        if (!PresetStore.validToken(wanted) || wanted === "default") wanted = "custom"
        var name = wanted, n = 2
        while (root.state.curves[name]) { name = wanted + n; n++ }
        root.state.curves[name] = { p1: base.p1.slice(), p2: base.p2.slice() }
        root.selectCurve(name)
        markChanged("Curve added")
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
    function setEnabled(leaf, v) { state.animations[leaf].enabled = v; markChanged(leaf) }
    function setSpeed(leaf, v)   { state.animations[leaf].speed = MotionState.clampSpeed(v); markChanged(leaf) }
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
    }

    // ---- presets / reset --------------------------------------------------------
    function applyPreset(name) {
        if (configLocked || configWriter.busy) return
        saveTimer.stop()
        root.state = MotionState.applyPreset(root.state, name)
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
                    onToggled: root.setEnabled(leafRow.leafName, checked)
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
                        // Commit only while dragging. The value binding also
                        // changes this property during initialization.
                        onValueChanged: {
                            var cur = root.entryVal(leafRow.leafName, "speed", -1)
                            if (dragging && Math.abs(value - cur) > 0.001)
                                root.setSpeed(leafRow.leafName, value)
                        }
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
                        ? MotionState.simpleStyleLabels(leafRow.meta.family || "")
                        : MotionState.stylesFor(leafRow.meta.family || "")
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
                    root.requestClose()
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
                        onClicked: root.restoreBackup()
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
                        enabled: !presetFile.busy && root.presetsReady && !root.configLocked
                        onClicked: root.saveCustomPreset()
                    }
                    Text {
                        textFormat: Text.PlainText
                        text: root.customPresets.length > 0
                            ? root.customPresets.length + " saved"
                            : "Saved presets appear in the bar"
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
                                    width: leafColumn.width
                                    spacing: Style.space(1)

                                    PanelSectionHeader {
                                        width: parent.width
                                        text: modelData.toUpperCase()
                                        topPadding: Style.space(3)
                                        bottomPadding: Style.space(1)
                                    }

                                    Repeater {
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
                }
            }
        }
    }
}
