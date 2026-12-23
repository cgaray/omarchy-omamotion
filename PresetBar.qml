import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "MotionState.js" as MotionState
import "LuaConfig.js" as LuaConfig
import "Bezier.js" as BezierLib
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
    property real previewProgress: 0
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
    readonly property int activeIndex: {
        if (!state) return -1
        var current = LuaConfig.generateBody(state)
        for (var i = 0; i < items.length; i++)
            if (current === LuaConfig.generateBody(items[i].state)) return i
        return -1
    }
    readonly property string activeVibe: activeIndex < 0 ? "" : items[activeIndex].name
    readonly property var previewEntry: {
        if (!hoveredPreset) return null
        var a = hoveredPreset.state.animations
        return a.workspaces && a.workspaces.enabled ? a.workspaces : a.windowsIn
    }
    readonly property var easing: {
        var curve = previewEntry && hoveredPreset.state.curves[previewEntry.bezier]
            || MotionState.STOCK_CURVES.easeOutQuint
        return BezierLib.fromPoints(curve.p1, curve.p2)
    }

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

    Timer {
        id: previewTimer
        interval: 16
        repeat: true
        running: root.opened && root.hoveredPreset !== null
        onTriggered: {
            root.previewProgress += interval / (root.previewEntry && root.previewEntry.speed ? Math.max(140, root.previewEntry.speed * 100) : 480)
            if (root.previewProgress >= 1) root.previewProgress = 0
            previewCanvas.requestPaint()
        }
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
        contentWidth: Style.space(380)
        // Reserve space for KeyboardPanel's surface insets.
        contentHeight: contentColumn.implicitHeight + Style.space(28)

        Column {
            id: contentColumn
            width: parent.width
            spacing: Style.space(2)

            Text {
                text: "Motion"
                color: Commons.Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.heading
                font.weight: Font.DemiBold
            }
            Text {
                width: parent.width
                textFormat: Text.PlainText
                text: root.saveStatus
                visible: text !== ""
                wrapMode: Text.WordWrap
                color: Commons.Color.muted
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
            }

            Text {
                width: parent.width
                visible: animationStatus.off
                textFormat: Text.PlainText
                text: animationStatus.message
                wrapMode: Text.WordWrap
                color: Commons.Color.urgent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
            }
            Button {
                visible: animationStatus.off
                enabled: !animationStatus.enabling
                text: "Enable animations"
                onClicked: animationStatus.enable()
            }

            Row {
                id: pickerRow
                width: parent.width
                spacing: Style.space(3)

                Flickable {
                    id: presetList
                    width: (parent.width - pickerRow.spacing) * 0.60
                    height: Math.min(presetColumn.implicitHeight, Style.space(300))
                    contentWidth: width
                    contentHeight: presetColumn.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar {}

                    Column {
                        id: presetColumn
                        width: presetList.width
                        spacing: Style.space(2)

                        Repeater {
                            model: root.items

                            delegate: Rectangle {
                                required property var modelData
                                required property int index
                                width: presetColumn.width
                                height: presetText.implicitHeight + Style.space(4)
                                radius: 6
                                color: hover.containsMouse
                                    ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.08)
                                    : "transparent"
                                border.width: root.activeIndex === index ? 2 : 1
                                border.color: root.activeIndex === index
                                    ? Commons.Color.accent
                                    : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.22)

                                MouseArea {
                                    id: hover
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onEntered: {
                                        root.hoveredPreset = modelData
                                        root.previewProgress = 0
                                        previewTimer.restart()
                                        previewCanvas.requestPaint()
                                    }
                                    onExited: {
                                        if (root.hoveredPreset !== modelData) return
                                        previewTimer.stop()
                                        root.hoveredPreset = null
                                        previewCanvas.requestPaint()
                                    }
                                    enabled: !!root.state && !configWriter.busy
                                    onClicked: root.applyItem(modelData)
                                }

                                Column {
                                    id: presetText
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.margins: Style.space(3)
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: Style.space(1)

                                    Text {
                                        text: modelData.name
                                        // Saved preset names come from presets.json;
                                        // AutoText would sniff them as rich text.
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        width: parent.width
                                        color: root.activeIndex === index ? Commons.Color.accent : Commons.Color.foreground
                                        font.family: Style.font.family
                                        font.pixelSize: Style.font.body
                                        font.weight: Font.DemiBold
                                    }
                                    Text {
                                        width: parent.width
                                        text: modelData.desc
                                        textFormat: Text.PlainText
                                        color: Commons.Color.muted
                                        font.family: Style.font.family
                                        font.pixelSize: Style.font.caption
                                        wrapMode: Text.WordWrap
                                    }
                                }
                            }
                        }
                    }
                }

                Item {
                    width: parent.width - presetList.width - pickerRow.spacing
                    height: presetList.height

                    Canvas {
                        id: previewCanvas
                        visible: !!root.hoveredPreset
                        anchors.fill: parent

                        onPaint: {
                            var ctx = getContext("2d")
                            var w = width
                            var h = height
                            var gap = Style.space(3)
                            var previewStyle = root.previewEntry && root.previewEntry.style
                                ? root.previewEntry.style : ""
                            var vertical = previewStyle.indexOf("vert") !== -1
                            var workspaceWidth = vertical ? w : (w - gap) / 2
                            var workspaceHeight = vertical ? (h - gap) / 2 : h - Style.space(4)
                            var eased = !root.hoveredPreset
                                ? 0.5
                                : (!root.previewEntry || !root.previewEntry.enabled ? 1 : root.easing.at(root.previewProgress))

                            ctx.clearRect(0, 0, w, h)
                            ctx.lineWidth = 1
                            ctx.strokeStyle = Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)
                            ctx.fillStyle = Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.04)
                            ctx.fillRect(0, 0, workspaceWidth, workspaceHeight)
                            ctx.strokeRect(0.5, 0.5, workspaceWidth - 1, workspaceHeight - 1)
                            if (vertical) {
                                ctx.fillRect(0, workspaceHeight + gap, workspaceWidth, workspaceHeight)
                                ctx.strokeRect(0.5, workspaceHeight + gap + 0.5, workspaceWidth - 1, workspaceHeight - 1)
                            } else {
                                ctx.fillRect(workspaceWidth + gap, 0, workspaceWidth, workspaceHeight)
                                ctx.strokeRect(workspaceWidth + gap + 0.5, 0.5, workspaceWidth - 1, workspaceHeight - 1)
                            }

                            ctx.fillStyle = Commons.Color.muted
                            ctx.font = Math.max(9, Style.font.caption) + "px sans-serif"
                            ctx.fillText("1", 5, 13)
                            if (vertical) ctx.fillText("2", 5, workspaceHeight + gap + 13)
                            else ctx.fillText("2", workspaceWidth + gap + 5, 13)

                            var windowWidth = vertical ? workspaceWidth * 0.52 : workspaceWidth * 0.58
                            var windowHeight = workspaceHeight * 0.5
                            var x = vertical ? (workspaceWidth - windowWidth) / 2 : workspaceWidth * 0.18
                            var y = (workspaceHeight - windowHeight) / 2 + 2
                            if (vertical) {
                                y += (workspaceHeight + gap) * eased
                            } else {
                                x += (workspaceWidth + gap) * eased
                            }
                            ctx.fillStyle = Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.24)
                            ctx.strokeStyle = Commons.Color.accent
                            ctx.fillRect(x, y, windowWidth, windowHeight)
                            ctx.strokeRect(x + 0.5, y + 0.5, windowWidth - 1, windowHeight - 1)
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        text: "Hover a preset"
                        color: Commons.Color.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        visible: !root.hoveredPreset
                    }
                }
            }

            PanelSeparator { width: parent.width }

            Button {
                width: parent.width
                text: "Open full motion studio"
                onClicked: root.openStudio()
            }
        }
    }
}
