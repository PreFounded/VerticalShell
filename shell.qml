//@ pragma UseQApplication
//@ pragma Env QSG_RENDER_LOOP=basic
//@ pragma Env QS_NO_RELOAD_POPUP=1
//@ pragma Env QT_QUICK_CONTROLS_STYLE=Basic

// VerticalShell: standalone Quickshell top bar & desktop shell.
//   qs -c verticalshell
// Configure modules, theme, monitors, homelab, and commands via ~/.config/verticalshell/config.json
// (see config.example.json). Started at login by ~/.local/bin/verticalshell-start.
import QtQuick
import Quickshell
import "bar"
import "notif"
import "dash"
import "desktop"
import "capture"
import "day"
import "water"
import "eyes"
import "keys"
import "wsdial"

ShellRoot {
    LazyLoader { active: Config.modules.desktop; Desktop {} }
    LazyLoader { active: Config.modules.board; Board {} }
    LazyLoader { active: Config.modules.desktop; DesktopMenu {} }
    LazyLoader { active: Config.modules.wsdial; WsDial {} } // Alt+Tab: workspace dial out of the notch
    LazyLoader { active: Config.modules.frame; Frame {} }
    Bar {}
    KeySheet {}          // after Frame so the notch sits on top of it; also hosts Notebook & Notch Drop
    LazyLoader { active: Config.modules.notifs; NotifPocket {} }
    LazyLoader { active: Config.leftPocketActive; LeftPocket {} }
    LazyLoader { id: rightPocketLoader; active: Config.modules.rightPocket; RightPocket {} }
    LazyLoader {
        active: Config.modules.capture
        CaptureCard { pocketOpen: rightPocketLoader.item?.open ?? false }
    }
    LazyLoader { active: Config.modules.capture; CaptureOverlay {} }
    LazyLoader { active: Config.modules.gate; Gate {} }
    LazyLoader {
        id: waterLoader
        active: Config.modules.water
        WaterFlood { eyesShown: eyesLoader.item?.shown ?? false }
    }
    LazyLoader {
        id: eyesLoader
        active: Config.modules.eyes
        EyeBreak { waterShown: waterLoader.item?.shown ?? false }
    }
}
