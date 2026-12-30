pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Widgets
import qs

// Workspaces chip: each slot shows its apps' icons (empty = dot). A pill slides under the
// active one. Click = go there, scroll = next/prev.
Chip {
    id: root
    padding: 3
    spacing: 0

    readonly property HyprlandMonitor monitor: Hyprland.monitorFor(QsWindow.window?.screen)
    readonly property int activeId: monitor?.activeWorkspace?.id ?? 1
    readonly property var toplevels: Hyprland.toplevels.values
    readonly property var entries: DesktopEntries.applications.values
    // only workspaces 1-7 ever show (8+ are reserved for special-purpose workspaces)
    readonly property int maxShown: 7
    readonly property var _wsData: {
        const byWs = {};
        let maxOcc = 0;
        const list = toplevels;
        for (let i = 0; i < list.length; i++) {
            const t = list[i];
            const wid = t.workspace?.id ?? 0;
            if (wid > maxOcc) maxOcc = wid;
            if (wid < 1 || wid > maxShown) continue;
            const appId = t.wayland?.appId ?? "";
            if (appId.length === 0) continue;
            let arr = byWs[wid];
            if (!arr) { arr = []; byWs[wid] = arr; }
            if (arr.length < 3) arr.push(appId);
        }
        return { maxOccupied: maxOcc, byWs: byWs };
    }
    readonly property int maxOccupied: _wsData.maxOccupied
    readonly property int count: Math.min(maxShown, Math.max(5, maxOccupied, activeId))

    property var _iconCache: ({})
    property int _entriesVersion: 0
    onEntriesChanged: {
        _iconCache = {};
        _entriesVersion++;
    }

    // exact desktop id first (fuzzy lookup maps "zen" to Zenity), then fuzzy, then the raw id
    function iconFor(appId) {
        if (!appId) return "";
        if (Object.prototype.hasOwnProperty.call(_iconCache, appId))
            return _iconCache[appId];
        const names = [DesktopEntries.byId(appId)?.icon, DesktopEntries.byId(appId.toLowerCase())?.icon,
                       DesktopEntries.heuristicLookup(appId)?.icon, appId, appId.toLowerCase()];
        let resolved = "";
        for (const n of names) {
            if (!n) continue;
            const p = Quickshell.iconPath(n, true);
            if (p.length > 0) { resolved = p; break; }
        }
        if (resolved.length === 0)
            resolved = Quickshell.iconPath("application-x-executable", true);
        _iconCache[appId] = resolved;
        return resolved;
    }

    onClicked: {}
    // Hyprland 0.56+ Lua dispatcher syntax (consistent with onClicked, WsDial, Launcher, Agents, Notifs).
    onScrolled: delta => Hyprland.dispatch(delta > 0 ? 'hl.dsp.focus({ workspace = "e-1" })' : 'hl.dsp.focus({ workspace = "e+1" })')

    Item {
        id: track
        anchors.verticalCenter: parent?.verticalCenter
        implicitWidth: slots.implicitWidth
        implicitHeight: Theme.chipHeight - 6

        // sliding active pill
        Rectangle {
            id: activePill
            readonly property Item target: slots.children[Math.max(0, root.activeId - 1)] ?? null
            // Its two ends are separate springs: the one facing the destination leaves first, the
            // other catches up, so the pill stretches on the way and settles back into shape.
            readonly property real wantL: target?.x ?? 0
            readonly property real wantR: wantL + (target?.width ?? 16)
            property bool rightward: true
            onWantLChanged: if (Math.abs(wantL - left.value) > 1) rightward = wantL > left.value
            Spring {
                id: left
                target: activePill.wantL
                omega: activePill.rightward ? 14 : 23; damping: 0.82; epsilon: 0.05
                onTargetChanged: if (!root.barShown) snap()
            }
            Spring {
                id: right
                target: activePill.wantR
                omega: activePill.rightward ? 23 : 14; damping: 0.82; epsilon: 0.05
                onTargetChanged: if (!root.barShown) snap()
            }
            Connections {
                target: root
                function onBarShownChanged() {
                    if (!root.barShown) { left.snap(); right.snap(); }
                }
            }
            x: left.value
            width: Math.max(height, right.value - left.value)
            height: parent.height
            radius: height / 2
            color: Qt.rgba(1, 1, 1, 0.20)
        }

        Row {
            id: slots
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1

            Repeater {
                model: root.count
                Item {
                    id: slot
                    required property int index
                    readonly property int wsId: index + 1
                    readonly property var _nextApps: root._wsData.byWs[wsId] ?? []
                    readonly property string _nextKey: _nextApps.join("\n")
                    property var apps: []
                    property string _appsKey: ""
                    on_NextKeyChanged: {
                        if (_nextKey !== _appsKey) {
                            _appsKey = _nextKey;
                            apps = _nextApps;
                        }
                    }
                    Component.onCompleted: {
                        _appsKey = _nextKey;
                        apps = _nextApps;
                    }
                    readonly property bool active: wsId === root.activeId
                    width: Math.max(24, apps.length * 19 + 8)
                    height: track.implicitHeight
                    Behavior on width { enabled: root.barShown; Anim { duration: 350 } }

                    // empty: a dot (number while active)
                    Text {
                        anchors.centerIn: parent
                        visible: slot.apps.length === 0 && slot.active
                        text: slot.wsId
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 12
                        font.weight: Font.Bold
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        visible: slot.apps.length === 0 && !slot.active
                        width: 5; height: 5; radius: 2.5
                        color: Theme.textDim
                    }

                    Row {
                        anchors.centerIn: parent
                        spacing: 1
                        Repeater {
                            model: slot.apps
                            Item {
                                id: appIcon
                                required property string modelData
                                // touch version so this re-runs once desktop entries finish loading
                                readonly property string iconSrc: { void root._entriesVersion; return root.iconFor(modelData); }
                                width: 17; height: 17
                                opacity: slot.active ? 0.96 : 0.42
                                Behavior on opacity { enabled: root.barShown; NumberAnimation { duration: 200 } }

                                IconImage {
                                    anchors.fill: parent
                                    visible: appIcon.iconSrc.length > 0
                                    implicitSize: 17
                                    source: appIcon.iconSrc
                                }
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    visible: appIcon.iconSrc.length === 0
                                    text: "deployed_code"
                                    iconSize: 15
                                    color: Theme.textDim
                                }
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Hyprland.dispatch(`hl.dsp.focus({ workspace = ${slot.wsId} })`)
                    }
                }
            }
        }
    }
}
