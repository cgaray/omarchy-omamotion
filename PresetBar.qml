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
        for (var custom of presetFile.presets) {
            var applied = MotionState.applySaved(state || MotionState.defaultState(), custom.state)
            rows.push({ name: custom.name, desc: "Saved preset", tooMany: !applied,
                        state: applied || MotionState.completed(custom.state) })
        }
        return rows
    }
    // The hovered row is replaced along with the rest.
    onItemsChanged: hoveredPreset = null

    // Keyboard position: a preset, the studio button after them, or -1.
    property int cursor: -1
    readonly property var preview: hoveredPreset || items[cursor] || null

    function moveCursor(dx, dy) {
        if (cursor < 0) { cursor = Math.max(0, activeIndex); return }
        var next = cursor + dx + dy * 2
        // Down from the last row reaches the button even from a short column.
        if (dy > 0) next = Math.min(next, items.length)
        if (next >= 0 && next <= items.length) cursor = next
    }

    function activateCursor() {
        if (cursor === items.length) openStudio()
        else if (cursor >= 0) applyItem(items[cursor])
    }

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
        if (item.tooMany) {
            saveStatus = "Too many curves to add this preset's. Delete some in the studio first."
            return
        }
        var text = LuaConfig.applyToText(fileText, LuaConfig.generateBody(item.state))
        // Writing the same text again would only replace the backup with it.
        if (text === fileText) { root.close(); return }
        saveStatus = "Saving…"
        configWriter.write(text)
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

    StockMotion {
        id: stockMotion
        onReady: { configWriter.read(); presetFile.load() }
    }

    Component.onCompleted: stockMotion.read()
    onOpenedChanged: {
        hoveredPreset = null
        cursor = -1
        if (!root.opened) return
        state = null
        saveStatus = "Loading settings…"
        stockMotion.read()
    }

    PresetFile { id: presetFile }

    AnimationStatus { id: animationStatus; active: root.opened }

    Component {
        id: motionIcon

        Item {
            implicitWidth: Style.bar.iconCanvas
            implicitHeight: Style.bar.iconCanvas

            Canvas {
                id: iconCanvas
                anchors.fill: parent
                readonly property color stroke: button.foreground
                readonly property color accent: Commons.Color.accent
                onStrokeChanged: requestPaint()
                onAccentChanged: requestPaint()

                onPaint: {
                    var ctx = getContext("2d")
                    var w = width
                    var h = height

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
        focusTarget: popup.loadedContent
        contentWidth: popup.fittedContentWidth(Style.space(440))
        contentHeight: popup.fittedContentHeight(popup.loadedContentHeight)

        // Built on first open, so an unused picker costs nothing at startup.
        content: PanelKeyCatcher {
            id: keys
            anchors.fill: parent
            implicitHeight: contentColumn.implicitHeight
            onMoveRequested: function(dx, dy) { root.moveCursor(dx, dy) }
            onActivateRequested: root.activateCursor()
            onCloseRequested: root.close()
            onTabRequested: function(direction) { root.switchPanel(direction) }

            component Label: Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                color: Commons.Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                wrapMode: Text.WordWrap
            }

            ColumnLayout {
                id: contentColumn
                anchors.fill: parent
                spacing: Style.space(12)

                RowLayout {
                    Label {
                        text: "Motion"
                        font.pixelSize: Style.font.heading
                        font.weight: Font.Bold
                    }
                    Label {
                        Layout.fillWidth: false
                        text: root.preview ? root.preview.name
                            : root.activeVibe || (root.state ? "Custom" : "")
                        color: Commons.Color.accent
                    }
                }

                MotionStage {
                    Layout.fillWidth: true
                    Layout.preferredHeight: width * 9 / 16
                    radius: Math.min(Style.cornerRadius, 12)
                    visible: root.opened
                    spec: ({ state: root.preview ? root.preview.state
                                    : root.state || MotionState.defaultState() })
                    playlist: ["windowsIn", "workspaces", "layersIn", "windowsOut"]
                }

                Label {
                    text: root.saveStatus
                    visible: text !== ""
                    color: Qt.alpha(Commons.Color.foreground, 0.65)
                    font.pixelSize: Style.font.caption
                }
                Label {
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

                // Gives up its height first when the screen is short.
                Flickable {
                    id: presetList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: Style.space(68)
                    Layout.preferredHeight: Math.min(presetGrid.implicitHeight, Style.space(300))
                    contentWidth: width
                    contentHeight: presetGrid.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar {}

                    Connections {
                        target: root
                        function onCursorChanged() {
                            var card = cards.itemAt(root.cursor)
                            if (!card) return
                            presetList.contentY = Math.max(card.y + card.height - presetList.height,
                                                           Math.min(presetList.contentY, card.y))
                        }
                    }

                    Grid {
                        id: presetGrid
                        columns: 2
                        spacing: Style.space(8)

                        Repeater {
                            id: cards
                            model: root.items
                            PresetCard {
                                required property var modelData
                                required property int index
                                width: (presetList.width - presetGrid.spacing) / 2
                                name: modelData.name
                                description: modelData.desc
                                motionState: modelData.state
                                active: root.activeIndex === index
                                hasCursor: root.cursor === index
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
                    Layout.fillWidth: true
                    bordered: true
                    hasCursor: root.cursor === root.items.length
                    text: "Open motion studio"
                    onClicked: root.openStudio()
                }
            }
        }
    }
}
