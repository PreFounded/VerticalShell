import QtQuick

// Claude-style starburst drawn on a canvas
Canvas {
    id: root
    property color color: "#D97757"
    implicitWidth: 16
    implicitHeight: 16
    onColorChanged: requestPaint()
    onWidthChanged: requestPaint()

    onPaint: {
        const ctx = getContext("2d");
        ctx.reset();
        const cx = width / 2, cy = height / 2;
        const R = Math.min(width, height) / 2;
        const lens = [1.0, 0.78, 0.92, 0.7, 0.98, 0.82, 0.9, 0.72, 1.0, 0.8, 0.88, 0.74];
        ctx.strokeStyle = root.color;
        ctx.lineCap = "round";
        for (let i = 0; i < lens.length; i++) {
            const a = (i / lens.length) * Math.PI * 2 + 0.2;
            ctx.lineWidth = Math.max(1.4, R * 0.24);
            ctx.beginPath();
            ctx.moveTo(cx + Math.cos(a) * R * 0.12, cy + Math.sin(a) * R * 0.12);
            ctx.lineTo(cx + Math.cos(a) * R * 0.86 * lens[i], cy + Math.sin(a) * R * 0.86 * lens[i]);
            ctx.stroke();
        }
    }
}
