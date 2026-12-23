import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Bezier.js" as BezierLib
import "MotionState.js" as MotionState

// A miniature desktop that acts out the selected motion. Every part moves by
// its own leaf, as in Hyprland: when a window opens, its size follows
// windowsIn, its opacity fadeIn, and the neighbour making room windowsMove.
Rectangle {
    id: root

    // { state }: wrapped so that edits inside the state still count as a change.
    property var spec: null
    property string leaf: "windowsIn"
    // When set, these leaves play in turn instead of leaf.
    property var playlist: []
    property real rate: 1

    property int turn: 0
    readonly property string currentLeaf: playlist.length > 0 ? playlist[turn % playlist.length] : leaf
    readonly property string scene: MotionState.sceneFor(currentLeaf)

    // leaf -> { ms, style, solver } for everything in this scene
    readonly property var cast: {
        var out = {}
        if (!spec || !spec.state) return out
        MotionState.SCENES[scene].forEach(function (name) {
            var motion = MotionState.motionFor(spec.state, name)
            out[name] = { ms: motion.ms, style: motion.style,
                          solver: BezierLib.fromPoints(motion.curve.p1, motion.curve.p2) }
        })
        return out
    }
    readonly property real total: {
        var longest = 0
        for (var name in cast) longest = Math.max(longest, cast[name].ms)
        return longest
    }

    // Milliseconds into the motion. Negative while showing the starting point.
    readonly property real leadIn: 500
    readonly property real holdEnd: 1000
    property real clock: -leadIn

    // With animations turned off, show the result and play only when asked.
    property bool parked: false

    function replay() { parked = false; clock = -leadIn }
    function restart() {
        replay()
        if (Style.reduceMotion) park()
    }
    function park() { parked = true; clock = total }

    readonly property bool reduceMotion: Style.reduceMotion
    onReduceMotionChanged: restart()
    onSceneChanged: restart()
    onPlaylistChanged: { turn = 0; restart() }
    Component.onCompleted: restart()

    FrameAnimation {
        running: root.visible && root.width > 0 && !root.parked
        onTriggered: {
            // Slow motion applies to the motion, not to the pauses around it.
            var moving = root.clock >= 0 && root.clock < root.total
            // A stalled frame must not skip the motion it is meant to show.
            root.clock += Math.min(50, frameTime * 1000) * (moving ? root.rate : 1)
            if (root.clock <= root.total + root.holdEnd) return
            if (Style.reduceMotion) { root.park(); return }
            root.turn++
            root.replay()
        }
    }

    // Eased progress of one leaf. Off means it jumps straight to the end.
    function at(name) {
        var part = cast[name]
        if (!part || clock < 0) return 0
        if (parked || part.ms <= 0 || clock >= part.ms) return 1
        return part.solver.at(clock / part.ms)
    }
    function styleOf(name) { return cast[name] ? cast[name].style : "" }
    function mix(a, b, k) { return a + (b - a) * k }
    function mixRect(a, b, k) {
        return Qt.rect(mix(a.x, b.x, k), mix(a.y, b.y, k), mix(a.width, b.width, k), mix(a.height, b.height, k))
    }
    function blend(a, b, k) {
        var t = Math.max(0, Math.min(1, k))
        return Qt.rgba(mix(a.r, b.r, t), mix(a.g, b.g, t), mix(a.b, b.b, t), mix(a.a, b.a, t))
    }

    // Where a view is, given its resting place and how far in it is (0..1).
    function presence(goal, style, nearest, k, isLayer) {
        var from = MotionState.offstage(style, nearest, isLayer)
        var x = goal.x, y = goal.y
        if (from.edge === "left") x -= goal.width
        else if (from.edge === "right") x += goal.width
        else if (from.edge === "top") y = -goal.height
        else if (from.edge === "bottom") y = height
        var w = goal.width * from.scaleX, h = goal.height * from.scaleY
        var start = Qt.rect(x + (goal.width - w) / 2, y + (goal.height - h) / 2, w, h)
        var now = mixRect(start, goal, k)
        return Qt.rect(now.x, now.y, Math.max(0, now.width), Math.max(0, now.height))
    }

    // ---- desktop geometry ---------------------------------------------------
    readonly property real gap: Math.max(4, width * 0.013)
    readonly property real barHeight: Math.max(10, height * 0.055)
    readonly property rect full: Qt.rect(gap, barHeight + gap, width - gap * 2, height - barHeight - gap * 2)
    readonly property rect leftHalf: Qt.rect(full.x, full.y, (full.width - gap) / 2, full.height)
    readonly property rect rightHalf: Qt.rect(full.x + (full.width + gap) / 2, full.y, (full.width - gap) / 2, full.height)
    readonly property rect center: Qt.rect(width * 0.29, height * 0.24, width * 0.42, height * 0.52)
    readonly property real corner: Math.min(Style.cornerRadius, 10)
    readonly property color quietBorder: Qt.alpha(Commons.Color.foreground, 0.25)

    clip: true
    color: Commons.Color.background
    gradient: Gradient {
        orientation: Gradient.Horizontal
        GradientStop { position: 0; color: root.blend(Commons.Color.background, Commons.Color.accent, 0.34) }
        GradientStop { position: 1; color: root.blend(Commons.Color.background, Commons.Color.accent, 0.08) }
    }

    // Wallpaper
    Repeater {
        model: 3
        Rectangle {
            required property int index
            width: root.width * (0.95 - index * 0.25)
            height: width
            radius: width / 2
            x: root.width * 0.62 - width / 2
            y: root.height * 1.05 - height / 2
            color: Qt.alpha(Commons.Color.accent, 0.07)
        }
    }

    component Surface: Rectangle {
        property rect place
        x: place.x; y: place.y; width: place.width; height: place.height
        radius: root.corner
        color: root.blend(Commons.Color.background, Commons.Color.foreground, 0.05)
        border.width: 2
        border.color: root.quietBorder
        clip: true
    }

    // A window with stand-in content: lines of text, or a page with a sidebar.
    component Client: Surface {
        id: client
        property bool page: false
        property real unit: Math.max(3, root.height * 0.022)

        Rectangle {
            visible: client.page
            x: 2; y: 2
            width: client.width * 0.27
            height: client.height - 4
            color: Qt.alpha(Commons.Color.foreground, 0.05)
        }
        Column {
            x: client.page ? client.width * 0.27 + client.unit * 2 : client.unit * 2
            y: client.unit * 2
            spacing: client.unit
            Rectangle {
                visible: client.page
                width: client.width * 0.6
                height: client.unit * 6
                radius: root.corner / 2
                color: Qt.alpha(Commons.Color.accent, 0.3)
            }
            Repeater {
                model: client.page ? [0.5, 0.58, 0.36] : [0.34, 0.62, 0.48, 0.7, 0.26, 0.55]
                Row {
                    required property real modelData
                    required property int index
                    spacing: client.unit
                    Rectangle {
                        visible: !client.page
                        width: client.unit; height: client.unit
                        radius: height / 2
                        color: Commons.Color.accent
                        opacity: parent.index % 3 === 0 ? 0.9 : 0
                    }
                    Rectangle {
                        width: client.width * parent.modelData; height: client.unit
                        radius: height / 2
                        color: Qt.alpha(Commons.Color.foreground, 0.22)
                    }
                }
            }
        }
    }

    // ---- first workspace: the scene's windows -------------------------------
    Item {
        id: first
        width: root.width; height: root.height
        readonly property var motion: MotionState.workspaceMotion(root.styleOf("workspacesIn"))
        readonly property real k: root.scene === "workspace" ? root.at("workspacesIn") : 0
        x: motion.vertical ? 0 : -width * motion.distance * k
        y: motion.vertical ? -height * motion.distance * k : 0
        opacity: motion.fade ? 1 - k : 1
        visible: opacity > 0

        Client {
            id: resident
            readonly property bool alone: root.scene === "open" || root.scene === "close"
            place: root.scene === "open" ? root.mixRect(root.full, root.leftHalf, root.at("windowsMove"))
                 : root.scene === "close" ? root.mixRect(root.leftHalf, root.full, root.at("windowsMove"))
                 : root.scene === "move" ? root.mixRect(root.leftHalf, root.rightHalf, root.at("windowsMove"))
                 : root.leftHalf
            border.color: root.scene === "focus" ? root.blend(Commons.Color.accent, root.quietBorder, root.at("border"))
                : root.quietBorder
            opacity: root.scene === "focus" ? root.mix(1, 0.8, root.at("fadeSwitch")) : 1
        }
        Client {
            id: guest
            page: true
            place: root.scene === "open" ? root.presence(root.rightHalf, root.styleOf("windowsIn"), "right", root.at("windowsIn"), false)
                 : root.scene === "close" ? root.presence(root.rightHalf, root.styleOf("windowsOut"), "right", 1 - root.at("windowsOut"), false)
                 : root.scene === "move" ? root.mixRect(root.rightHalf, root.leftHalf, root.at("windowsMove"))
                 : root.rightHalf
            opacity: root.scene === "open" ? root.at("fadeIn")
                   : root.scene === "close" ? 1 - root.at("fadeOut")
                   : root.scene === "focus" ? root.mix(0.8, 1, root.at("fadeSwitch")) : 1
            border.color: root.scene === "focus" ? root.blend(root.quietBorder, Commons.Color.accent, root.at("border"))
                : Commons.Color.accent
        }
    }

    // ---- second workspace ---------------------------------------------------
    Item {
        visible: root.scene === "workspace" && opacity > 0
        width: root.width; height: root.height
        x: first.motion.vertical ? 0 : width * first.motion.distance * (1 - first.k)
        y: first.motion.vertical ? height * first.motion.distance * (1 - first.k) : 0
        opacity: first.motion.fade ? first.k : 1

        Client {
            place: Qt.rect(root.full.x, root.full.y, root.full.width * 0.62, root.full.height)
            page: true
            border.color: Commons.Color.accent
        }
        Client {
            place: Qt.rect(root.full.x + root.full.width * 0.62 + root.gap, root.full.y,
                           root.full.width * 0.38 - root.gap, root.full.height)
        }
    }

    // ---- special workspace, over the first ------------------------------------
    Item {
        visible: root.scene === "special" && root.clock >= 0 && opacity > 0
        readonly property var motion: MotionState.workspaceMotion(root.styleOf("specialWorkspaceIn"))
        readonly property real k: root.at("specialWorkspaceIn")
        width: root.width; height: root.height
        x: motion.vertical ? 0 : width * motion.distance * (1 - k)
        y: motion.vertical ? height * motion.distance * (1 - k) : 0
        opacity: motion.fade ? k : 1
        Client {
            place: Qt.rect(root.width * 0.14, root.height * 0.18, root.width * 0.72, root.height * 0.68)
            border.color: Commons.Color.accent
        }
    }

    // ---- launcher -----------------------------------------------------------
    Surface {
        id: launcher
        readonly property bool entering: root.scene === "layerIn"
        visible: entering || root.scene === "layerOut"
        place: root.presence(root.center, root.styleOf(entering ? "layersIn" : "layersOut"), "top",
                             entering ? root.at("layersIn") : 1 - root.at("layersOut"), true)
        opacity: entering ? root.at("fadeLayersIn") : 1 - root.at("fadeLayersOut")
        border.color: Commons.Color.accent

        Column {
            anchors.fill: parent
            anchors.margins: root.height * 0.035
            spacing: root.height * 0.018
            Repeater {
                model: 5
                Rectangle {
                    required property int index
                    width: parent.width
                    height: root.height * 0.07
                    radius: root.corner / 2
                    color: index === 1 ? Qt.alpha(Commons.Color.accent, 0.35)
                         : Qt.alpha(Commons.Color.foreground, index === 0 ? 0.12 : 0.05)
                    Rectangle {
                        x: parent.height * 0.4
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width * [0.3, 0.46, 0.38, 0.52, 0.34][parent.index]
                        height: Math.max(2, parent.height * 0.22)
                        radius: height / 2
                        color: Qt.alpha(Commons.Color.foreground, parent.index === 0 ? 0.55 : 0.35)
                    }
                }
            }
        }
    }

    // ---- bar ------------------------------------------------------------------
    Rectangle {
        width: root.width
        height: root.barHeight
        color: Commons.Color.background
        Row {
            x: root.gap
            anchors.verticalCenter: parent.verticalCenter
            spacing: root.barHeight * 0.35
            Repeater {
                model: 4
                Rectangle {
                    required property int index
                    readonly property bool here: index === (root.scene === "workspace" && root.clock >= 0 ? 1 : 0)
                    width: root.barHeight * (here ? 0.9 : 0.36)
                    height: root.barHeight * 0.36
                    radius: height / 2
                    color: here ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.35)
                }
            }
        }
        Rectangle {
            anchors.centerIn: parent
            width: root.barHeight * 3
            height: root.barHeight * 0.3
            radius: height / 2
            color: Qt.alpha(Commons.Color.foreground, 0.4)
        }
    }

    // Screen edge. The bar is the page's own color, so it needs one.
    Rectangle {
        anchors.fill: parent
        color: "transparent"
        radius: root.radius
        border.width: 1
        border.color: Qt.alpha(Commons.Color.foreground, 0.2)
    }

    // How far through the motion we are.
    Rectangle {
        anchors.bottom: parent.bottom
        height: Math.max(2, Style.space(3))
        width: root.total <= 0 ? (root.clock >= 0 ? parent.width : 0)
             : parent.width * Math.max(0, Math.min(1, root.clock / root.total))
        color: Commons.Color.accent
    }
}
