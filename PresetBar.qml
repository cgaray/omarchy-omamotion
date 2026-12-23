import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "MotionState.js" as MotionState
import "LuaConfig.js" as LuaConfig
import "PresetStore.js" as PresetStore

// Preset picker for the bar. The final row opens the full studio.
Panel {
    id: root

    moduleName: "io.github.cgaray.omamotion"
    ipcTarget: "io.github.cgaray.omamotion.bar"
    manageIpc: true

    property string fileText: ""
    property var state: null
    property var hoveredPreset: null
    property string saveStatus: "Loading settings…"

    implicitWidth: button.implicitWidth
    implicitHeight: button.implicitHeight

    // Each row holds the exact state that both hover and click will use.
    readonly property var items: {
        var rows = []
        for (var vibe of MotionState.VIBES)
            rows.push({ name: vibe.name, desc: vibe.desc,
                        state: MotionState.applyPreset(state || MotionState.defaultState(), vibe.id) })
        for (var custom of presetFile.presets)
            rows.push({ name: custom.name, desc: "Saved preset", state: custom.state })
        return rows
    }
    // The hovered row is replaced along with the rest.
    onItemsChanged: hoveredPreset = null
    readonly property int activeIndex: {
        if (!state) return -1
        var current = LuaConfig.generateBody(state)
        for (var i = 0; i < items.length; i++)
            if (current === LuaConfig.generateBody(items[i].state)) return i
        return -1
    }
    readonly property string activeVibe: activeIndex < 0 ? "" : items[activeIndex].name
    function reloadState(ok, text, message) {
        var result = ok ? LuaConfig.readState(text) : { error: message }
        saveStatus = result.error
        fileText = saveStatus ? "" : text
        state = saveStatus ? null : result.state || MotionState.defaultState()
    }

    function applyItem(item) {
        if (!state || configWriter.busy) return
        saveStatus = "Saving…"
        configWriter.write(LuaConfig.applyToText(fileText, LuaConfig.generateBody(item.state)))
    }

    function openStudio() {
        if (bar) bar.run("omarchy-shell shell toggle io.github.cgaray.omamotion")
        root.close()
    }

    // No FileView on looknfeel.lua: it would open and load the file before
    // any check could run. The config is read only through the guarded
    // helper, on startup, when the picker opens, and after a failed write.
    SafeFile {
        id: configWriter
        checkChanges: true
        path: Quickshell.env("HOME") + "/.config/hypr/looknfeel.lua"
        onLoaded: function (ok, text, message) { root.reloadState(ok, text, message) }
        onWritten: function (ok, message) {
            if (ok) {
                root.reloadState(true, configWriter.readText, "")
                root.close()
            } else {
                root.state = null
                root.saveStatus = message
            }
        }
    }

    Component.onCompleted: { configWriter.read(); presetFile.load() }
    onOpenedChanged: {
        hoveredPreset = null
        if (!root.opened) return
        state = null
        saveStatus = "Loading settings…"
        configWriter.read()
        presetFile.load()
        animationStatus.check()
    }

    PresetFile { id: presetFile }

    AnimationStatus { id: animationStatus }

    Component {
        id: motionIcon

        Item {
            implicitWidth: Style.bar.iconCanvas
            implicitHeight: Style.bar.iconCanvas

            Canvas {
                anchors.fill: parent

                onPaint: {
                    var ctx = getContext("2d")
                    var w = width
                    var h = height
                    var stroke = button.foreground
                    var accent = Commons.Color.accent

                    ctx.clearRect(0, 0, w, h)
                    ctx.lineCap = "round"
                    ctx.lineJoin = "round"

                    // Draw the easing curve and its control handles.
                    ctx.strokeStyle = Qt.rgba(stroke.r, stroke.g, stroke.b, 0.38)
                    ctx.lineWidth = Math.max(1, w * 0.07)
                    ctx.beginPath()
                    ctx.moveTo(w * 0.14, h * 0.82)
                    ctx.lineTo(w * 0.34, h * 0.22)
                    ctx.moveTo(w * 0.86, h * 0.82)
                    ctx.lineTo(w * 0.66, h * 0.66)
                    ctx.stroke()

                    ctx.strokeStyle = stroke
                    ctx.lineWidth = Math.max(1.5, w * 0.11)
                    ctx.beginPath()
                    ctx.moveTo(w * 0.14, h * 0.82)
                    ctx.bezierCurveTo(w * 0.34, h * 0.22, w * 0.66, h * 0.66, w * 0.86, h * 0.82)
                    ctx.stroke()

                    ctx.fillStyle = accent
                    ctx.beginPath()
                    ctx.arc(w * 0.62, h * 0.61, Math.max(1.5, w * 0.12), 0, Math.PI * 2)
                    ctx.fill()
                }
            }
        }
    }

    BarIconButton {
        id: button
        anchors.fill: parent
        bar: root.bar
        iconComponent: motionIcon
        active: root.activeVibe !== ""
        // BarIconButton renders this; we cannot set its textFormat, so the
        // user-authored preset name is stripped of markup instead.
        tooltipText: root.activeVibe === ""
            ? "Motion presets"
            : "Motion: " + PresetStore.plainName(root.activeVibe)
        onPressed: function(buttonCode) {
            if (buttonCode === Qt.RightButton) root.openStudio()
            else root.toggle()
        }
    }

    KeyboardPanel {
        id: popup
        anchorItem: button
        owner: root
        bar: root.bar
        open: root.opened
        contentWidth: Style.space(440)
        // Reserve space for KeyboardPanel's surface insets.
        contentHeight: contentColumn.implicitHeight + Style.space(28)

        Column {
            id: contentColumn
            width: parent.width
            spacing: Style.space(12)

            component Label: Text {
                textFormat: Text.PlainText
                color: Commons.Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                wrapMode: Text.WordWrap
            }

            Item {
                width: parent.width
                height: title.implicitHeight
                Label {
                    id: title
                    text: "Motion"
                    font.pixelSize: Style.font.heading
                    font.weight: Font.Bold
                }
                Label {
                    anchors.right: parent.right
                    anchors.baseline: title.baseline
                    text: root.hoveredPreset ? root.hoveredPreset.name
                        : root.activeVibe || (root.state ? "Custom" : "")
                    color: Commons.Color.accent
                }
            }

            MotionStage {
                width: parent.width
                height: width * 9 / 16
                radius: Math.min(Style.cornerRadius, 12)
                visible: root.opened
                spec: ({ state: root.hoveredPreset ? root.hoveredPreset.state
                                : root.state || MotionState.defaultState() })
                playlist: ["windowsIn", "workspaces", "layersIn", "windowsOut"]
            }

            Label {
                width: parent.width
                text: root.saveStatus
                visible: text !== ""
                color: Qt.alpha(Commons.Color.foreground, 0.65)
                font.pixelSize: Style.font.caption
            }
            Label {
                width: parent.width
                visible: animationStatus.off
                text: animationStatus.message
                color: Commons.Color.urgent
                font.pixelSize: Style.font.bodySmall
            }
            Button {
                visible: animationStatus.off
                enabled: !animationStatus.enabling
                bordered: true
                text: "Enable animations"
                onClicked: animationStatus.enable()
            }

            Flickable {
                id: presetList
                width: parent.width
                height: Math.min(presetGrid.implicitHeight, Style.space(300))
                contentWidth: width
                contentHeight: presetGrid.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar {}

                Grid {
                    id: presetGrid
                    columns: 2
                    spacing: Style.space(8)

                    Repeater {
                        model: root.items
                        PresetCard {
                            required property var modelData
                            required property int index
                            width: (presetList.width - presetGrid.spacing) / 2
                            name: modelData.name
                            description: modelData.desc
                            motionState: modelData.state
                            active: root.activeIndex === index
                            enabled: !!root.state && !configWriter.busy
                            onHoveredChanged: {
                                if (hovered) root.hoveredPreset = modelData
                                else if (root.hoveredPreset === modelData) root.hoveredPreset = null
                            }
                            onChosen: root.applyItem(modelData)
                        }
                    }
                }
            }

            Button {
                width: parent.width
                bordered: true
                text: "Open motion studio"
                onClicked: root.openStudio()
            }
        }
    }
}
