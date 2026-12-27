pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland

import qs.core
import qs.core.functions
import qs.waffle.looks

// Snapping by dragging. Where the window would go is shown by a pane of
// acrylic, as on Windows 11, blurred by the compositor under this layer.
WindowSnap {
    id: root

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: preview

            required property var modelData
            readonly property bool showing: root.zone.length > 0 && root.zoneScreen === preview.modelData.name

            screen: modelData
            visible: preview.showing || pane.opacity > 0
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.namespace: "quickshell:wSnapPreview"
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            // Takes no pointer: the drag goes on under it.
            mask: Region {}

            Rectangle {
                id: pane

                readonly property real inset: 8
                x: (root.zoneRect?.x ?? 0) + pane.inset
                y: (root.zoneRect?.y ?? 0) + pane.inset
                width: Math.max(0, (root.zoneRect?.w ?? 0) - 2 * pane.inset)
                height: Math.max(0, (root.zoneRect?.h ?? 0) - 2 * pane.inset)
                radius: Looks.radius.large
                color: ColorUtils.transparentize(Looks.colors.bg1Base, 0.45)
                border.width: 1
                border.color: ColorUtils.transparentize(Looks.colors.bg2Border, 0.3)
                opacity: preview.showing ? 1 : 0

                Behavior on x {
                    enabled: pane.opacity > 0
                    animation: Looks.transition.move.createObject(this)
                }
                Behavior on y {
                    enabled: pane.opacity > 0
                    animation: Looks.transition.move.createObject(this)
                }
                Behavior on width {
                    enabled: pane.opacity > 0
                    animation: Looks.transition.move.createObject(this)
                }
                Behavior on height {
                    enabled: pane.opacity > 0
                    animation: Looks.transition.move.createObject(this)
                }
                Behavior on opacity {
                    animation: Looks.transition.opacity.createObject(this)
                }
            }
        }
    }
}
