import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Bezier.js" as BezierLib
import "MotionState.js" as MotionState

// Interactive cubic-bezier editor. Normalized space: x in [0,1],
// y in [-1, 2]. P0=(0,0) and P3=(1,1) are fixed; P1/P2 drag.
// A tracer dot sweeps the curve while it is being edited.
Canvas {
    id: root

    property real p1x: 0.23
    property real p1y: 1.0
    property real p2x: 0.32
    property real p2y: 1.0

    // Approximate duration for the tracer sweep, milliseconds.
    property real sweepMs: 380

    signal edited()

    readonly property var solver: BezierLib.fromPoints([p1x, p1y], [p2x, p2y])

    onP1xChanged: requestPaint()
    onP1yChanged: requestPaint()
    onP2xChanged: requestPaint()
    onP2yChanged: requestPaint()
    Connections {
        target: Commons.Color
        function onForegroundChanged() { root.requestPaint() }
        function onAccentChanged() { root.requestPaint() }
    }

    // Plot geometry -------------------------------------------------------
    readonly property real padL: 34
    readonly property real padR: 18
    readonly property real padT: 18
    readonly property real padB: 26
    readonly property real plotW: width - padL - padR
    readonly property real plotH: height - padT - padB

    // y range shown: -0.25 .. 1.25, grown to fit handles beyond it.
    readonly property var view: MotionState.curveView(p1y, p2y)
    // Pointer positions map through the range shown when the drag began.
    // Using the live one would feed each rescale back into the next position
    // and send the handle running to the limit.
    property var dragView: null
    function px(nx) { return padL + nx * plotW }
    function py(ny) { return padT + (view.hi - ny) / (view.hi - view.lo) * plotH }
    function nx(pxVal) { return Math.min(1, Math.max(0, (pxVal - padL) / plotW)) }
    function ny(pyVal) {
        var range = dragView || view
        var v = range.hi - (pyVal - padT) / plotH * (range.hi - range.lo)
        return Math.min(MotionState.CURVE_Y_MAX, Math.max(MotionState.CURVE_Y_MIN, v))
    }

    onPaint: {
        var ctx = getContext("2d")
        ctx.clearRect(0, 0, width, height)

        // Frame + grid
        ctx.strokeStyle = Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.10)
        ctx.lineWidth = 1
        for (var g = 0; g <= 4; g++) {
            var gx = px(g / 4)
            var gy = py(g / 4)
            ctx.beginPath(); ctx.moveTo(gx, py(view.lo)); ctx.lineTo(gx, py(view.hi)); ctx.stroke()
            ctx.beginPath(); ctx.moveTo(px(0), gy); ctx.lineTo(px(1), gy); ctx.stroke()
        }

        // Start and end levels, which an overshooting curve crosses
        ctx.strokeStyle = Qt.alpha(Commons.Color.foreground, 0.28)
        ctx.beginPath(); ctx.moveTo(px(0), py(0)); ctx.lineTo(px(1), py(0)); ctx.stroke()
        ctx.beginPath(); ctx.moveTo(px(0), py(1)); ctx.lineTo(px(1), py(1)); ctx.stroke()

        // Area under the curve
        ctx.fillStyle = Qt.alpha(Commons.Color.accent, 0.12)
        ctx.beginPath()
        ctx.moveTo(px(0), py(0))
        for (var f = 0; f <= 64; f++) {
            var fp = solver.sample(f / 64)
            ctx.lineTo(px(fp.x), py(fp.y))
        }
        ctx.lineTo(px(1), py(0))
        ctx.closePath()
        ctx.fill()

        // Control arms
        ctx.strokeStyle = Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.45)
        ctx.lineWidth = 1.5
        ctx.beginPath(); ctx.moveTo(px(0), py(0)); ctx.lineTo(px(p1x), py(p1y)); ctx.stroke()
        ctx.beginPath(); ctx.moveTo(px(1), py(1)); ctx.lineTo(px(p2x), py(p2y)); ctx.stroke()

        // The curve
        ctx.strokeStyle = Commons.Color.accent
        ctx.lineWidth = 3
        ctx.beginPath()
        for (var s = 0; s <= 64; s++) {
            var pt = solver.sample(s / 64)
            var X = px(pt.x), Y = py(pt.y)
            if (s === 0) ctx.moveTo(X, Y); else ctx.lineTo(X, Y)
        }
        ctx.stroke()

        // Tracer dot at current sweep progress
        var ty = solver.at(tracer.t)
        ctx.fillStyle = Commons.Color.accent
        ctx.beginPath()
        ctx.arc(px(tracer.t), py(ty), 5, 0, Math.PI * 2)
        ctx.fill()

        // Handles
        drawHandle(ctx, p1x, p1y)
        drawHandle(ctx, p2x, p2y)

        // Axis labels
        ctx.fillStyle = Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.55)
        ctx.font = '600 11px "' + Style.font.family + '"'
        ctx.fillText("0", px(0) - 3, py(0) + 14)
        ctx.fillText("t", px(1) - 4, py(0) + 14)
        ctx.fillText("1", px(0) - 12, py(1) + 4)
    }

    function drawHandle(ctx, hx, hy) {
        ctx.fillStyle = Commons.Color.foreground
        ctx.strokeStyle = Commons.Color.accent
        ctx.lineWidth = 3
        ctx.beginPath()
        ctx.arc(px(hx), py(hy), 7, 0, Math.PI * 2)
        ctx.fill()
        ctx.stroke()
    }

    Timer {
        id: tracer
        property real t: 0
        interval: 16
        repeat: true
        running: root.visible && root.enabled && !Style.reduceMotion
        onTriggered: {
            t += interval / Math.max(120, root.sweepMs)
            if (t >= 1) { t = 0; pauseRestart.restart() }
            else root.requestPaint()
        }
    }

    Timer { id: pauseRestart; interval: sweepMs * 0.45; onTriggered: root.requestPaint() }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: false
        cursorShape: activeDrag !== 0 ? Qt.ClosedHandCursor : Qt.OpenHandCursor

        property int activeDrag: 0   // 1 = P1, 2 = P2

        function hit(mx, my) {
            var d1 = Math.hypot(mx - root.px(root.p1x), my - root.py(root.p1y))
            var d2 = Math.hypot(mx - root.px(root.p2x), my - root.py(root.p2y))
            var r = 16
            if (d1 < r && d1 <= d2) return 1
            if (d2 < r) return 2
            return 0
        }

        onPressed: function(m) {
            root.dragView = root.view
            activeDrag = hit(m.x, m.y)
            if (activeDrag === 0) {
                // Click empty space: snap nearest handle to the click.
                var nxx = root.nx(m.x), nyy = root.ny(m.y)
                if (Math.abs(m.x - root.px(root.p1x)) < Math.abs(m.x - root.px(root.p2x)))
                    { root.p1x = nxx; root.p1y = nyy; activeDrag = 1 }
                else
                    { root.p2x = nxx; root.p2y = nyy; activeDrag = 2 }
                root.edited()
            }
        }

        onPositionChanged: function(m) {
            if (activeDrag === 0) return
            var nxx = root.nx(m.x), nyy = root.ny(m.y)
            if (activeDrag === 1) { root.p1x = nxx; root.p1y = nyy }
            else { root.p2x = nxx; root.p2y = nyy }
            root.edited()
        }

        onReleased: { activeDrag = 0; root.dragView = null }
        onCanceled: { activeDrag = 0; root.dragView = null }
    }
}
