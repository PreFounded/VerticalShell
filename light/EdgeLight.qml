import QtQuick
import qs

// Light on the edge of a popup: the notch's, for every other silhouette (shaders/edge.frag).
// Place it over the surface, covering at least the shape plus `pad`; geoA..geoD describe the shape in
// this item's coordinates. Colour is meaning, as on the notch: the wallpaper's when there is
// nothing to say. It draws nothing while dark.
Item {
    id: root
    enum Kind { Pocket, Panel, Disc, Card }

    readonly property int pad: 28
    property int kind: EdgeLight.Card
    property vector4d geoA
    property vector4d geoB
    property vector4d geoC
    property vector4d geoD
    property bool flipX: false
    property bool flipY: false
    property real low: 0.1

    property alias tint: glow.tint
    property alias energy: glow.energy
    property alias charge: glow.charge
    property alias speed: glow.speed
    property alias runsOut: glow.runsOut
    property real fade: 1                // follows the shape while there is hardly any of it

    // the second pool: give it a place and it glides there
    property bool lampOn: false
    property point lampAt
    property real lampReach: 110
    property real lampPower: 0.55

    readonly property bool lit: glow.lit && fade > 0.004
    function ping() { glow.ping() }

    Glow { id: glow }

    onLampAtChanged: _aim()
    onLampOnChanged: _aim()
    function _aim() {
        if (!lampOn) return;
        lx.target = lampAt.x; ly.target = lampAt.y;
        if (power.value < 0.02) { lx.snap(); ly.snap(); }   // comes on where it is needed
    }
    Spring { id: lx; omega: 20; damping: 1; kick: 0; epsilon: 0.3 }
    Spring { id: ly; omega: 20; damping: 1; kick: 0; epsilon: 0.3 }
    Spring { id: power; target: root.lampOn ? 1 : 0; omega: 12; damping: 1; kick: 0; epsilon: 0.004 }

    ShaderEffect {
        anchors.fill: parent
        visible: root.lit && !Theme.software      // no shaders there
        blending: true
        fragmentShader: Qt.resolvedUrl("shaders/edge-3.qsb")

        readonly property real kind: root.kind
        readonly property vector2d size: Qt.vector2d(width, height)
        readonly property vector4d geoA: root.geoA
        readonly property vector4d geoB: root.geoB
        readonly property vector4d geoC: root.geoC
        readonly property vector4d geoD: root.geoD
        readonly property vector2d flip: Qt.vector2d(root.flipX ? 1 : 0, root.flipY ? 1 : 0)
        readonly property color tintA: glow.tintA
        readonly property color tintB: glow.tintB
        readonly property vector4d lamp: Qt.vector4d(lx.value, ly.value, root.lampReach, power.value * root.lampPower)
        readonly property real energyA: glow.energyA * root.fade
        readonly property real energyB: glow.energyB * root.fade
        readonly property real sweep: glow.front
        readonly property real glint: glow.glint * root.fade
        readonly property real charge: glow.chargeNow
        readonly property real motion: glow.motion * root.fade
        readonly property real low: root.low
    }
}
