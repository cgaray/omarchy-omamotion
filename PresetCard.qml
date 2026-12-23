import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "MotionState.js" as MotionState

// A preset with its motion drawn beside it: windows in the accent color,
// workspace switches behind. Used by the studio and the bar picker.
Rectangle {
    id: card

    property string name: ""
    property string description: ""
    property var motionState: null
    property bool active: false
    // Offer rename and delete, for presets the user saved.
    property bool editable: false
    readonly property bool hovered: hover.hovered
    // The keyboard cursor is on this card.
    property bool hasCursor: false
    readonly property bool lit: hovered || hasCursor

    signal chosen()
    signal renamed(string name)
    signal removed()

    property bool renaming: false
    property bool confirming: false

    radius: Math.min(Style.cornerRadius, 12)
    color: active ? Qt.alpha(Commons.Color.accent, 0.14)
         : lit ? Qt.alpha(Commons.Color.foreground, 0.09)
         : Qt.alpha(Commons.Color.foreground, 0.04)
    border.width: active ? 2 : 1
    border.color: active ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, lit ? 0.35 : 0.12)
    implicitHeight: Style.space(68)
    opacity: enabled ? 1 : 0.5

    Behavior on color { ColorAnimation { duration: Style.duration(140) } }
    Behavior on border.color { ColorAnimation { duration: Style.duration(140) } }

    HoverHandler {
        id: hover
        cursorShape: Qt.PointingHandCursor
        onHoveredChanged: if (!hovered) card.confirming = false
    }
    TapHandler {
        enabled: !card.renaming
        // Keep taps on the buttons from also applying the preset.
        gesturePolicy: TapHandler.ReleaseWithinBounds
        onTapped: function(point) {
            var p = actions.mapFromItem(card, point.position.x, point.position.y)
            if (!actions.visible || !actions.contains(p)) card.chosen()
        }
    }

    Column {
        anchors.left: parent.left
        anchors.leftMargin: Style.space(14)
        anchors.right: curve.left
        anchors.rightMargin: Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(4)
        visible: !card.renaming

        Text {
            width: parent.width
            // Saved names come from a file; never sniff them as rich text.
            textFormat: Text.PlainText
            text: card.name
            elide: Text.ElideRight
            color: card.active ? Commons.Color.accent : Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            font.weight: Font.DemiBold
        }
        Text {
            width: parent.width
            visible: !actions.visible
            textFormat: Text.PlainText
            text: card.description
            elide: Text.ElideRight
            color: Qt.alpha(Commons.Color.foreground, 0.65)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
        }
        Row {
            id: actions
            visible: card.editable && card.hovered
            spacing: Style.space(12)

            component Action: Text {
                signal clicked()
                textFormat: Text.PlainText
                color: actionHover.hovered ? Commons.Color.foreground : Qt.alpha(Commons.Color.foreground, 0.7)
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.underline: actionHover.hovered
                HoverHandler { id: actionHover }
                TapHandler { onTapped: parent.clicked() }
            }
            Action {
                text: "Rename"
                visible: !card.confirming
                onClicked: {
                    card.renaming = true
                    nameField.text = card.name
                    nameField.forceActiveFocus()
                    nameField.selectAll()
                }
            }
            Action {
                text: card.confirming ? "Confirm delete" : "Delete"
                onClicked: {
                    if (card.confirming) card.removed()
                    else card.confirming = true
                }
            }
        }
    }

    TextField {
        id: nameField
        visible: card.renaming
        anchors.left: parent.left
        anchors.right: curve.left
        anchors.margins: Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
        onAccepted: { card.renaming = false; card.renamed(text) }
        onActiveFocusChanged: if (!activeFocus) card.renaming = false
        Keys.onEscapePressed: function(event) { card.renaming = false; event.accepted = true }
    }

    MotionCurve {
        id: curve
        anchors.right: parent.right
        anchors.rightMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(52)
        height: Style.space(36)
        span: 900
        lineColor: card.active || card.lit ? Commons.Color.accent : Qt.alpha(Commons.Color.accent, 0.75)
        motions: card.motionState
            ? [MotionState.motionFor(card.motionState, "workspaces")]
                .filter(function (motion) { return motion.ms > 0 })
                .concat([MotionState.motionFor(card.motionState, "windowsIn")])
            : []
    }
}
