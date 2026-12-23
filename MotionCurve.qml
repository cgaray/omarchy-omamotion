import QtQuick
import qs.Commons as Commons
import "Bezier.js" as BezierLib

// Small line drawing of one or more motions. The horizontal axis is time, so
// a longer motion is a wider curve and an instant one is a vertical step.
Canvas {
    id: root

    // [{ ms, curve }], most important last.
    property var motions: []
    // Milliseconds across the full width. 0 stretches the curve to fit.
    property real span: 0
    property color lineColor: Commons.Color.accent
    property real lineWidth: 2

    onMotionsChanged: requestPaint()
    onLineColorChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    Connections {
        target: Commons.Color
        function onForegroundChanged() { root.requestPaint() }
    }

    onPaint: {
        var ctx = getContext("2d")
        ctx.clearRect(0, 0, width, height)
        var pad = lineWidth + 1
        var w = width - pad * 2
        // Headroom for curves that overshoot.
        var top = pad + height * 0.14, bottom = height - pad
        ctx.lineJoin = "round"
        ctx.lineCap = "round"
        for (var i = 0; i < motions.length; i++) {
            var motion = motions[i]
            var main = i === motions.length - 1
            var reach = motion.ms <= 0 ? 0 : span > 0 ? Math.min(1, motion.ms / span) : 1
            ctx.strokeStyle = Qt.alpha(main ? lineColor : Commons.Color.foreground, main ? 1 : 0.35)
            ctx.lineWidth = main ? lineWidth : Math.max(1, lineWidth * 0.75)
            ctx.beginPath()
            ctx.moveTo(pad, bottom)
            if (reach > 0) {
                var solver = BezierLib.fromPoints(motion.curve.p1, motion.curve.p2)
                for (var s = 1; s <= 32; s++) {
                    var point = solver.sample(s / 32)
                    ctx.lineTo(pad + point.x * w * reach,
                               Math.max(pad, Math.min(bottom, bottom - point.y * (bottom - top))))
                }
            }
            ctx.lineTo(pad + w * reach, top)
            ctx.lineTo(pad + w, top)
            ctx.stroke()
        }
    }
}
