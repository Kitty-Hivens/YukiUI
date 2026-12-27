import QtQuick

import qs.core
import qs.blueberry
import qs.blueberry.looks

// Maximising and snapping, fitted to the dock.
WindowPlacement {
    id: root

    gap: Config.options.blueberry.dock.style !== "attached" ? ExLooks.dock.floatingGap : 0

    // The work area changes with the dock: its edge, its style, hiding itself.
    Connections {
        target: Config.options.blueberry.dock
        function onEdgeChanged() {
            root.refitSoon();
        }
        function onStyleChanged() {
            root.refitSoon();
        }
        function onAutoHideChanged() {
            root.refitSoon();
        }
    }
    // Put away by its key, the dock gives its room to the windows, and takes it back.
    Connections {
        target: ExStates
        function onDockPutAwayChanged() {
            root.refitSoon();
        }
    }
}
