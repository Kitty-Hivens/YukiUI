pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

import qs.core.services
import qs.core.functions
import qs.blueberry.looks

// What a program sharing the screen is given, as xdph.conf says it.
//
// The portal reads its configuration only when it starts, so a change waits
// for a restart, which also stops a share running now and drops the global
// shortcuts programs set through the portal. Hence a restart asked for rather
// than done behind the switch.
ColumnLayout {
    id: root

    property var settings
    property var catalogue
    property var shell

    /** What xdph-cursor.py reports, null until read. */
    property var cursor: null
    /** Read once already: the first answer comes with the page, later ones are seen to change. */
    property bool cursorSeen: false
    /** From the click until the page has read what the restart left, so the button does not flick back first. */
    property bool restarting: false
    readonly property string helper: FileUtils.trimFileProtocol(Quickshell.shellPath("scripts/screenShare/xdph-cursor.py"))

    function read() {
        cursorRead.running = false;
        cursorRead.running = true;
    }

    Component.onCompleted: root.read()

    Process {
        id: cursorRead
        command: ["python3", root.helper, "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.cursor = JSON.parse(text);
                } catch (error) {
                    root.cursor = null;
                }
                if (!root.cursorSeen)
                    Qt.callLater(() => root.cursorSeen = true);
                if (!portalRestart.running)
                    root.restarting = false;
            }
        }
    }
    Process {
        id: cursorWrite
        onExited: root.read()
    }
    Process {
        id: portalRestart
        command: ["systemctl", "--user", "restart", "xdg-desktop-portal-hyprland.service"]
        onExited: root.read()
    }

    spacing: ExLooks.settings.groupGap

    SettingsSection {
        Layout.fillWidth: true
        visible: root.cursor !== null

        // For programs that leave it to the system: one that asks for the
        // pointer either way is given what it asks for.
        SettingsCard {
            Layout.fillWidth: true
            glyph: "arrow_selector_tool"
            text: Translation.tr("Show the pointer")
            description: Translation.tr("In programs that do not choose for themselves, Discord among them")

            ExSwitch {
                enabled: !cursorWrite.running
                checked: root.cursor?.mode === "shown"
                onToggled: {
                    cursorWrite.command = ["python3", root.helper, "set", checked ? "shown" : "hidden"];
                    cursorWrite.running = true;
                }
            }
        }
        SettingsCard {
            Layout.fillWidth: true
            shown: (root.cursor?.pending ?? false) && (root.cursor?.running ?? false)
            animated: root.cursorSeen
            glyph: "restart_alt"
            text: Translation.tr("Written, not in force yet")
            description: root.cursor?.sharing
                ? Translation.tr("Restarting the portal stops the screen being shared now, and programs lose the global shortcuts they set through it until they set them again")
                : Translation.tr("Restarting the portal makes programs lose the global shortcuts they set through it until they set them again")

            ExButton {
                kind: "accent"
                enabled: !root.restarting
                text: root.restarting ? Translation.tr("Restarting...") : Translation.tr("Restart")
                onClicked: {
                    root.restarting = true;
                    portalRestart.running = true;
                }
            }
        }
    }
}
