pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects

// Focus blur for a layer: content sharpens as it arrives and softens as it leaves.
//   layer.enabled: soft > 0.01          (no offscreen pass at rest)
//   layer.effect: Defocus { amount: soft }
MultiEffect {
    property real amount: 0
    blurEnabled: true
    blurMax: Theme.defocusMax
    blur: amount
    autoPaddingEnabled: true
}
