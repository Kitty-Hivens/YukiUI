pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland

import qs.core
import qs.blueberry.looks

// Snapping by dragging, with a plate shown where the window would go while it
// is held at an edge.
WindowSnap {
    id: root

    enabled: Config.options.blueberry.snap.enabled

    // Where the window would go, on the screen it would go on.
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: preview

            required property var modelData
            readonly property bool showing: root.zone.length > 0 && root.zoneScreen === preview.modelData.name

            screen: modelData
            visible: preview.showing || plate.opacity > 0
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.namespace: "quickshell:snapPreview"
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            // Takes no pointer: the drag goes on under it.
            mask: Region {}

            Rectangle {
                id: plate

                readonly property real inset: ExLooks.spacing.s
                x: (root.zoneRect?.x ?? 0) + plate.inset
                y: (root.zoneRect?.y ?? 0) + plate.inset
                width: Math.max(0, (root.zoneRect?.w ?? 0) - 2 * plate.inset)
                height: Math.max(0, (root.zoneRect?.h ?? 0) - 2 * plate.inset)
                radius: ExLooks.radius.panel
                color: Qt.rgba(ExLooks.colors.accent.r, ExLooks.colors.accent.g, ExLooks.colors.accent.b, 0.22)
                border.width: 2
                border.color: Qt.rgba(ExLooks.colors.accent.r, ExLooks.colors.accent.g, ExLooks.colors.accent.b, 0.7)
                opacity: preview.showing ? 1 : 0
                scale: preview.showing ? 1 : 0.97

                Behavior on x {
                    enabled: plate.opacity > 0
                    NumberAnimation { duration: ExLooks.motion.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: ExLooks.motion.standard }
                }
                Behavior on y {
                    enabled: plate.opacity > 0
                    NumberAnimation { duration: ExLooks.motion.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: ExLooks.motion.standard }
                }
                Behavior on width {
                    enabled: plate.opacity > 0
                    NumberAnimation { duration: ExLooks.motion.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: ExLooks.motion.standard }
                }
                Behavior on height {
                    enabled: plate.opacity > 0
                    NumberAnimation { duration: ExLooks.motion.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: ExLooks.motion.standard }
                }
                Behavior on opacity {
                    NumberAnimation { duration: ExLooks.motion.fast }
                }
                Behavior on scale {
                    NumberAnimation { duration: ExLooks.motion.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: ExLooks.motion.standard }
                }
            }
        }
    }
}
