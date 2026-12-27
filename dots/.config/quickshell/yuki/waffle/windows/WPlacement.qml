import QtQuick
import Quickshell.Hyprland
import Quickshell.Io

import qs.core

// Maximising and snapping, fitted to the taskbar.
//
// Only with the minimize plugin, by the same test the compositor rules make:
// without it windows tile here, and this leaves them to the layout.
WindowPlacement {
    id: root

    active: false
    barLeavesFullscreen: Config.options.waffles.bar.hideWhenFullscreen
    // Started anew as well: the windows were tiled here until the plugin came.
    takesOverTiled: true

    Process {
        id: pluginProbe
        running: true
        command: ["hyprctl", "plugin", "list", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.active = JSON.parse(text).some(plugin => plugin.name === "minimize");
                } catch (error) {
                    root.active = false;
                }
            }
        }
    }
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            // Plugins are loaded from the config, so a reload can bring one in
            // or take it away.
            if (event.name === "configreloaded")
                pluginProbe.running = true;
        }
    }

    // The taskbar takes its room from the other edge.
    Connections {
        target: Config.options.waffles.bar
        function onBottomChanged() {
            root.refitSoon();
        }
    }
}
