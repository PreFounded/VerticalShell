pragma Singleton
import QtQuick
import Quickshell

// One place for the bar's look. Everything in VerticalShell reads from here.
Singleton {
    // screen frame: black border all round with rounded inner corners (compact defaults for 768p/1080p)
    readonly property int frame: Config.theme.frame >= 0 ? Config.theme.frame : 8
    readonly property int frameRadius: Config.theme.frameRadius >= 0 ? Config.theme.frameRadius : 14
    readonly property int barHeight: Config.theme.barHeight >= 0 ? Config.theme.barHeight : 36   // notch bottom: popups hang below this line
    // notch: pitch black, attached to the top edge, centred, only as wide as what's in it
    readonly property int islandHeight: Math.max(24, barHeight - frame)
    readonly property int notchWidth: 380        // open notch width (fits 768p/1080p cleanly)
    readonly property int islandTop: 0
    readonly property int bottomRadius: Math.min(18, Math.round(islandHeight * 0.5))
    readonly property int earRadius: 10          // concave fillets where the notch meets the frame
    readonly property int padding: 8             // inside the island, left/right
    readonly property int groupGap: 12           // between workspaces | clock | widgets
    readonly property int chipHeight: Math.min(26, islandHeight - 2)
    readonly property int chipGap: 4

    readonly property color bg: "#000000"
    readonly property color chip: "transparent"
    readonly property color hover: Qt.rgba(1, 1, 1, 0.12)
    readonly property color separator: Qt.rgba(1, 1, 1, 0.12)
    readonly property color border: Qt.rgba(1, 1, 1, 0.08)   // popups
    readonly property color text: "#F5F5F7"
    readonly property color textDim: Qt.rgba(0.96, 0.96, 0.97, 0.55)
    readonly property color accent: Config.theme.accent ? Config.theme.accent : "#FF9EAA"
    readonly property color red: "#FF453A"
    readonly property color green: "#30D158"
    readonly property color orange: "#FF9F0A"
    readonly property color claude: "#D97757"
    readonly property color focus: "#8E8CFF"
    readonly property color sleep: "#7D7AFF"
    readonly property color cyan: "#64D2FF"
    readonly property color gemini: "#6AA8FF"
    readonly property color purple: "#B4A8FF"
    readonly property color inkOnLight: "#0B0B0C"
    readonly property color textDisabled: Qt.rgba(0.96, 0.96, 0.97, 0.42)

    // notebook (Super+Alt+B): warm dark paper, light ink; boards/ribbon/page edges take the wallpaper palette
    readonly property color bookPaper: Qt.rgba(0.134, 0.119, 0.103, 1)
    readonly property color bookPaperEdge: Qt.rgba(0.205, 0.186, 0.164, 1)
    readonly property color bookDot: Qt.rgba(0.93, 0.89, 0.82, 0.12)
    readonly property color bookInk: "#ECE4D6"
    readonly property color bookInkDim: Qt.rgba(0.925, 0.894, 0.839, 0.5)

    readonly property string font: Config.theme.font || "Inter"
    readonly property string fontMono: Config.theme.fontMono || "JetBrains Mono"
    FontLoader {
        id: iconFontLoader
        source: Qt.resolvedUrl("fonts/VerticalShellSymbols.ttf")
    }
    readonly property string iconFont: iconFontLoader.status === FontLoader.Ready ? iconFontLoader.name : "Material Symbols Rounded"
    // type scale (11px caption floor, 12px sub, 13px body, 14px title)
    readonly property int textCaption: 11
    readonly property int textSub: 12
    readonly property int textBody: 13
    readonly property int textTitle: 14
    readonly property int textHero: 24
    readonly property int fontSize: textBody
    readonly property int iconSize: 16
    readonly property bool reducedMotion: Boolean(Config.theme.reducedMotion)

    // motion (Material 3 curves, same set Caelestia uses). One language everywhere:
    // open = expressive spatial 500ms (tiny overshoot), close = emphasized 400ms,
    // in-place changes = standard 400ms.
    readonly property var curveStandard: [0.2, 0, 0, 1, 1, 1]
    readonly property var curveEmphasized: [0.05, 0, 2 / 15, 0.06, 1 / 6, 0.4, 5 / 24, 0.82, 0.25, 1, 1, 1]
    readonly property var curveEmphasizedDecel: [0.05, 0.7, 0.1, 1, 1, 1]
    readonly property var curveSpatial: [0.38, 1.21, 0.22, 1, 1, 1]
    readonly property int durSmall: reducedMotion ? 60 : 200
    readonly property int durNormal: reducedMotion ? 90 : 400
    readonly property int durSpatial: reducedMotion ? 100 : 500
    readonly property int rounding: Config.theme.rounding >= 0 ? Config.theme.rounding : 20            // pocket corners and ears

    // Surfaces that emerge from the frame (notch, pockets, notification cards resizing) run on
    // a damped Spring (Spring.qml), tuned to Caelestia's curves but interruptible:
    //   open  = omega 16.5, damping 0.78, kick 0.25: leaves fast, swells ~1.5% past, settles
    //           (matches expressive spatial [0.38, 1.21, 0.22, 1] 500ms)
    //   close = omega 16, damping 1, kick 0.5: retracts straight into the edge, no bounce
    readonly property real springOmega: 16.5
    readonly property real springOpenDamping: 0.78
    readonly property real springKick: 0.25
    readonly property real springCloseOmega: 16
    readonly property real springCloseKick: 0.5
    readonly property real springShape: springOmega   // (compat alias)
    readonly property real springSize: 17             // content-driven resizes while open
    // Touch and materialise (iOS / macOS language, used by everything that isn't a frame surface):
    //   press    = fast, bouncy scale under the pointer (Press.qml)
    //   glide    = knobs, pills and highlights travelling between places
    //   defocus  = content comes into focus while it appears and loses focus while it leaves,
    //              instead of a plain fade (Defocus.qml). 0 = sharp. Off with reducedMotion.
    readonly property real pressOmega: 30
    readonly property real pressDamping: 0.52
    readonly property real glideOmega: 22
    readonly property real glideDamping: 0.72
    readonly property int defocusMax: 16      // px of blur at full defocus (<=16 keeps MultiEffect at 2-pass blur)
    // The software renderer has no shaders, so no blur: everything that uses defocus() falls back to
    // the fade and the small scale it already has, and no layer is ever created for it.
    readonly property bool software: Quickshell.env("QT_QUICK_BACKEND") === "software"
    function defocus(reveal) { return reducedMotion || software ? 0 : Math.max(0, Math.min(1, 1 - reveal)) }
    // opacity runs ahead of focus: things are visible while still soft
    function emerge(reveal) { return Math.max(0, Math.min(1, reveal * 1.9)) }

    // springs only; <1 = slow motion for filming frames (env VERTICALSHELL_MOTION_TIMESCALE, harness only; unset = 1)
    readonly property real motionTimeScale: {
        const v = Number(Quickshell.env("VERTICALSHELL_MOTION_TIMESCALE") || 1);
        return v > 0 && v <= 4 ? v : 1;
    }
    readonly property var curveEmphasizedAccel: [0.3, 0, 0.8, 0.15, 1, 1]   // leaving into an edge

    // timing
    readonly property int revealDelay: 60   // pointer rests on the edge this long before it pops
    readonly property int hideDelay: 420    // grace after the pointer leaves
    readonly property int chipStagger: 28   // ms between each chip popping in
}
