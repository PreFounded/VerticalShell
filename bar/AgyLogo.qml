import QtQuick

// Antigravity A-arch silhouette (from official favicon.svg) drawn on a canvas
Canvas {
    id: root
    property color color: "#6AA8FF"
    implicitWidth: 16
    implicitHeight: 16
    onColorChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    onPaint: {
        const ctx = getContext("2d");
        ctx.reset();
        const cx = width / 2, cy = height / 2;
        const s = Math.min(width, height) * 0.94 / 84.8;
        const ox = 55.8659, oy = 57.2;
        const tx = x => cx + (x - ox) * s;
        const ty = y => cy + (y - oy) * s;

        ctx.fillStyle = root.color;
        ctx.beginPath();
        ctx.moveTo(tx(89.6992), ty(93.695));
        ctx.bezierCurveTo(tx(94.3659), ty(97.195), tx(101.366), ty(94.8617), tx(94.9492), ty(88.445));
        ctx.bezierCurveTo(tx(75.6992), ty(69.7783), tx(79.7825), ty(18.445), tx(55.8659), ty(18.445));
        ctx.bezierCurveTo(tx(31.9492), ty(18.445), tx(36.0325), ty(69.7783), tx(16.7825), ty(88.445));
        ctx.bezierCurveTo(tx(9.78251), ty(95.445), tx(17.3658), ty(97.195), tx(22.0325), ty(93.695));
        ctx.bezierCurveTo(tx(40.1159), ty(81.445), tx(38.9492), ty(59.8617), tx(55.8659), ty(59.8617));
        ctx.bezierCurveTo(tx(72.7825), ty(59.8617), tx(71.6159), ty(81.445), tx(89.6992), ty(93.695));
        ctx.closePath();
        ctx.fill();
    }
}
