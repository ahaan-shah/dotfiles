import QtQuick

// A Canvas that is always sharp and always repainted when it must be.
// A bare one painted before its window had been told the monitor's scale
// kept a 1x texture (measured 2026-11-25: the battery chart's labels were
// soft at scale 2 while a gauge painted later was crisp), so this one is
// drawn at twice its size and scaled down whatever the window says.
Item {
    id: host
    signal draw(var c, real w, real h)
    function repaint() { cv.requestPaint() }
    onWidthChanged: cv.requestPaint()
    onHeightChanged: cv.requestPaint()
    onVisibleChanged: if (visible) cv.requestPaint()
    Connections {
        target: Pk
        function onAccentChanged() { cv.requestPaint() }
        function onTextChanged() { cv.requestPaint() }
        function onBgChanged() { cv.requestPaint() }
    }
    Canvas {
        id: cv
        width: host.width * 2; height: host.height * 2
        scale: 0.5; transformOrigin: Item.TopLeft
        smooth: true
        onPaint: {
            if (width < 2 || height < 2) return
            const c = getContext("2d")
            c.reset(); c.scale(2, 2)
            host.draw(c, host.width, host.height)
        }
    }
}
