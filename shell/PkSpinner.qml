import QtQuick

PkText {
    id: s
    text: Pk.g(0xf0772)
    font.pixelSize: 14
    RotationAnimation on rotation {
        running: s.visible
        from: 0; to: 360; duration: 900; loops: Animation.Infinite
    }
}
