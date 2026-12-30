pragma ComponentBehavior: Bound
import QtQuick
import qs

// Press, plus tap(): the same dip for activations that have no held state (keyboard, scroll).
Press {
    function tap() {
        if (Theme.reducedMotion || down) return;
        velocity = -depth * omega * 1.1;
        settled = false;
    }
}
