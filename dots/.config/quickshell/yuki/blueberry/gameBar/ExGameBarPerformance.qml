pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

import qs.core
import qs.core.services
import qs.blueberry.looks

// How hard the machine is working: a tile for each reading, its own last
// while drawn faintly behind it, and under them the one picked, its figure and
// graph on the left and what is behind it on the right. A reading running high
// turns from the accent to amber and then to red, on the tiles and the graph.
//
// Behind the processor and the card are the programs keeping them busiest.
// Behind memory is where it went: what programs hold, and the two things no
// list of processes shows, the graphics driver's buffers and spare pages and
// the swap zram keeps compressed in memory, both taken straight from the
// system. Both sides keep one height whatever is picked, so switching readings
// does not move the widget.
//
// The graphics card is shown by how busy it is: where the driver says so, and
// for Intel's, which do not, by the kernel's accounts of each program's time on
// its engines, with the clock beside it. A card that says neither is left out.
// How many frames a game draws is the game's to say, through an overlay inside
// it, and the shell cannot see it.
ColumnLayout {
    id: root

    /** The widget is on screen, and the card and the breakdown are read only then. */
    property bool watching: false

    /** How wide the side with what is behind a reading is. */
    readonly property real sideWidth: 256
    /** How tall the figure and the side under the tiles are, for every reading. */
    readonly property real panelHeight: 272

    // Counted in once and out once. The widget turns visible while it is
    // still being built, so a change and the completion both arrive for it.
    property bool counted: false
    function count() {
        if (root.watching === root.counted)
            return;
        root.counted = root.watching;
        ResourceUsage.gpuWatchers += root.counted ? 1 : -1;
        ResourceUsage.breakdownWatchers += root.counted ? 1 : -1;
    }
    onWatchingChanged: root.count()
    Component.onCompleted: root.count()
    Component.onDestruction: {
        if (root.counted) {
            ResourceUsage.gpuWatchers--;
            ResourceUsage.breakdownWatchers--;
        }
    }

    function percent(value: real): string {
        return `${Math.round(value * 100)}%`;
    }

    /** A program's share, which below one per cent is not worth a figure. */
    function share(value: real): string {
        return value < 0.005 ? "<1%" : root.percent(value);
    }

    /**
     * An amount of memory given in KiB, in gigabytes from a thousand megabytes
     * up, so a list does not show 1015 MB beside 1.3 GB, and megabytes below.
     */
    function amount(kb: real): string {
        if (kb >= 1000 * 1024)
            return Translation.tr("%1 GB").arg((kb / (1024 * 1024)).toFixed(1));
        return Translation.tr("%1 MB").arg(Math.round(kb / 1024));
    }

    /** The colour a load is drawn in: the accent, amber past 60%, red past 85%. */
    function loadColor(load: real): color {
        if (load > 0.85)
            return ExLooks.colors.destructive;
        if (load > 0.6)
            return ExLooks.colors.warning;
        return ExLooks.colors.accent;
    }

    // Every reading comes at the interval the settings give.
    readonly property real slowInterval: ResourceUsage.updateInterval

    readonly property var breakdown: ResourceUsage.breakdown

    readonly property var readings: {
        const list = [{
            key: "cpu",
            name: Translation.tr("CPU"),
            value: ResourceUsage.cpuReady ? root.percent(ResourceUsage.cpuUsage) : "--",
            load: ResourceUsage.cpuUsage,
            detail: ResourceUsage.maxAvailableCpuString.length > 0 && ResourceUsage.maxAvailableCpuString !== "--"
                ? Translation.tr("Up to %1").arg(ResourceUsage.maxAvailableCpuString) : "",
            history: ResourceUsage.cpuUsageHistory,
            interval: root.slowInterval
        }];
        if (ResourceUsage.gpuKind.length > 0)
            list.push({
                key: "gpu",
                name: Translation.tr("GPU"),
                value: ResourceUsage.gpuUsageHistory.length > 0 ? root.percent(ResourceUsage.gpuUsage) : "--",
                load: ResourceUsage.gpuUsage,
                // Its clock beside it where that is all the driver says of
                // the card itself.
                detail: ResourceUsage.gpuKind === "engines" && ResourceUsage.gpuClock > 0
                    ? Translation.tr("At %1 of %2 MHz").arg(Math.round(ResourceUsage.gpuClock)).arg(Math.round(ResourceUsage.gpuMaxClock)) : "",
                history: ResourceUsage.gpuUsageHistory,
                interval: root.slowInterval
            });
        list.push({
            key: "ram",
            name: Translation.tr("RAM"),
            value: ResourceUsage.ready ? root.percent(ResourceUsage.memoryUsedPercentage) : "--",
            load: ResourceUsage.memoryUsedPercentage,
            detail: ResourceUsage.ready
                ? Translation.tr("%1 of %2").arg(root.amount(ResourceUsage.memoryUsed)).arg(root.amount(ResourceUsage.memoryTotal)) : "",
            history: ResourceUsage.memoryUsageHistory,
            interval: root.slowInterval
        });
        return list;
    }
    readonly property var shown: root.readings.find(reading => reading.key === Persistent.states.gameBar.performanceShown) ?? root.readings[0]
    readonly property color shownInk: root.loadColor(root.shown.load)

    /**
     * What the memory in use is made of, largest first among what programs
     * and the system take, then the rest. Each says what it is when the
     * pointer rests on it.
     */
    readonly property var memoryParts: {
        const reading = root.breakdown;
        if (!reading)
            return [];
        const parts = [
            { name: Translation.tr("Programs"), kb: reading.programs,
                note: Translation.tr("What the programs hold themselves") },
            { name: Translation.tr("Graphics"), kb: reading.graphics,
                note: Translation.tr("Buffers of windows and programs, and pages the driver keeps for reuse and gives back when memory runs short") },
            { name: Translation.tr("Compressed swap"), kb: reading.swap,
                note: Translation.tr("Holds %1 swapped out, compressed").arg(root.amount(reading.swapHeld)) },
            { name: Translation.tr("Kernel"), kb: reading.kernel,
                note: Translation.tr("The kernel's own: page tables, stacks, caches it cannot drop") }
        ].sort((a, b) => b.kb - a.kb);
        parts.push({ name: Translation.tr("Cache and other"), kb: reading.other,
            note: Translation.tr("Cache that cannot be dropped now, and the rest") });
        // Under a megabyte is nothing to show.
        return parts.filter(part => part.kb >= 1024);
    }

    /**
     * The programs behind the reading picked, { name, app, value }, or null
     * while there is no telling yet: who keeps the processor and the card busy
     * takes two readings to say, and the first is not that nothing is.
     */
    readonly property var programs: {
        const reading = root.breakdown;
        if (!reading)
            return null;
        if (root.shown.key === "cpu")
            return reading.cpuTop;
        if (root.shown.key === "gpu")
            return reading.gpuTop;
        // Under the parts there is room for three.
        return (reading.memoryTop ?? []).slice(0, 3);
    }
    function programValue(value: real): string {
        return root.shown.key === "ram" ? root.amount(value) : root.share(value);
    }

    Layout.fillWidth: true
    spacing: ExLooks.spacing.s

    RowLayout {
        Layout.fillWidth: true
        spacing: ExLooks.spacing.s

        Repeater {
            model: root.readings

            // A reading: its name, its value, and its last while faintly
            // behind them. Picked, it is filled as a switched on tile is.
            AbstractButton {
                id: tile

                required property var modelData
                readonly property bool picked: tile.modelData.key === root.shown.key
                readonly property color ink: tile.picked ? ExLooks.colors.accentInk : ExLooks.colors.controlInk

                ExPrimaryOnly {
                    z: 1
                }

                Layout.fillWidth: true
                Layout.preferredWidth: 1
                implicitWidth: 0
                implicitHeight: 72
                hoverEnabled: true
                focusPolicy: Qt.NoFocus
                onClicked: Persistent.states.gameBar.performanceShown = tile.modelData.key

                background: Rectangle {
                    radius: ExLooks.radius.tile
                    color: tile.picked ? ExLooks.colors.accent : ExLooks.colors.glassControl

                    Behavior on color {
                        ColorAnimation { duration: ExLooks.motion.normal; easing.type: Easing.BezierSpline; easing.bezierCurve: ExLooks.motion.standard }
                    }

                    // Kept off the rounded corners, which it would poke out of.
                    ExGameBarGraph {
                        anchors.fill: parent
                        anchors.topMargin: 30
                        anchors.leftMargin: ExLooks.spacing.s
                        anchors.rightMargin: ExLooks.spacing.s
                        anchors.bottomMargin: ExLooks.spacing.s
                        opacity: tile.picked ? 0.45 : 0.7
                        values: tile.modelData.history
                        points: Math.max(2, tile.modelData.history.length)
                        ink: tile.picked ? ExLooks.colors.accentInk : root.loadColor(tile.modelData.load)
                        strokeWidth: 1.5
                    }

                    ExStateLayer {
                        ink: tile.ink
                        hovered: tile.hovered
                        pressed: tile.down
                    }
                }
                contentItem: Item {
                    ColumnLayout {
                        x: ExLooks.spacing.m
                        y: ExLooks.spacing.s + 2
                        width: parent.width - 2 * ExLooks.spacing.m
                        spacing: 0

                        ExText {
                            Layout.fillWidth: true
                            text: tile.modelData.name
                            role: "caption"
                            color: tile.ink
                            opacity: 0.8
                        }
                        ExText {
                            Layout.fillWidth: true
                            text: tile.modelData.value
                            role: "label"
                            font.weight: ExLooks.font.weightTitle
                            font.features: ({ "tnum": 1 })
                            color: tile.ink
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.preferredHeight: root.panelHeight
        spacing: ExLooks.spacing.s

        // The reading picked: its figure, and its graph between its scale.
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: ExLooks.radius.tile
            color: ExLooks.colors.glassSunken

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: ExLooks.spacing.m
                spacing: ExLooks.spacing.xs

                RowLayout {
                    Layout.fillWidth: true
                    spacing: ExLooks.spacing.s

                    // Large and light, as the lock screen sets its clock.
                    ExText {
                        text: root.shown.value
                        font.pixelSize: 40
                        font.weight: 300
                        font.features: ({ "tnum": 1 })
                        color: root.shownInk

                        Behavior on color {
                            ColorAnimation { duration: ExLooks.motion.normal }
                        }
                    }
                    ExText {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignBottom
                        Layout.bottomMargin: 8
                        text: root.shown.detail
                        role: "caption"
                        dim: true
                        elide: Text.ElideRight
                    }
                }

                // The top and the bottom on the right, how far it reaches back
                // under it. A history still filling is spread over the whole
                // width, and says how far back it really goes.
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    ExGameBarGraph {
                        id: graph

                        width: parent.width - scaleTop.implicitWidth - ExLooks.spacing.s
                        height: parent.height - scaleLength.implicitHeight - ExLooks.spacing.xs
                        values: root.shown.history
                        points: Math.max(2, root.shown.history.length)
                        ink: root.shownInk
                    }
                    // The floor of the graph.
                    Rectangle {
                        y: graph.height - 1
                        width: graph.width
                        height: 1
                        color: ExLooks.colors.border
                    }
                    ExText {
                        id: scaleTop

                        anchors.right: parent.right
                        y: -2
                        text: "100"
                        role: "caption"
                        dim: true
                        font.features: ({ "tnum": 1 })
                    }
                    ExText {
                        anchors.right: parent.right
                        y: graph.height - implicitHeight + 2
                        text: "0"
                        role: "caption"
                        dim: true
                    }
                    ExText {
                        id: scaleLength

                        anchors.bottom: parent.bottom
                        visible: root.shown.history.length > 1
                        text: Translation.tr("%1 seconds").arg(Math.round((root.shown.history.length - 1) * root.shown.interval / 1000))
                        role: "caption"
                        dim: true
                    }
                }
            }
        }

        // What is behind the reading picked.
        Rectangle {
            Layout.preferredWidth: root.sideWidth
            Layout.fillHeight: true
            radius: ExLooks.radius.tile
            color: ExLooks.colors.glassSunken

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: ExLooks.spacing.m
                spacing: ExLooks.spacing.s

                // Memory by where it went: each part with its amount, and under
                // it its share of all the memory, as one colour against a track.
                Repeater {
                    model: root.shown.key === "ram" ? root.memoryParts : []

                    Item {
                        id: part

                        required property var modelData
                        readonly property real total: root.breakdown?.total ?? 0

                        Layout.fillWidth: true
                        implicitHeight: partName.implicitHeight + 4 + 4

                        HoverHandler {
                            id: partHover
                        }
                        ExTooltip {
                            visible: partHover.hovered
                            title: part.modelData.name
                            detail: part.modelData.note
                        }

                        ExText {
                            id: partName

                            width: parent.width - partAmount.implicitWidth - ExLooks.spacing.s
                            text: part.modelData.name
                            role: "label"
                            elide: Text.ElideRight
                        }
                        ExText {
                            id: partAmount

                            anchors.right: parent.right
                            text: root.amount(part.modelData.kb)
                            role: "label"
                            font.features: ({ "tnum": 1 })
                        }
                        Rectangle {
                            y: parent.height - height
                            width: parent.width
                            height: 4
                            radius: 2
                            color: ExLooks.colors.sliderTrack

                            Rectangle {
                                width: part.total > 0 ? Math.max(height, parent.width * part.modelData.kb / part.total) : 0
                                height: parent.height
                                radius: 2
                                color: ExLooks.colors.accent
                            }
                        }
                    }
                }

                Rectangle {
                    visible: root.shown.key === "ram" && (root.programs?.length ?? 0) > 0
                    Layout.fillWidth: true
                    Layout.topMargin: ExLooks.spacing.xs
                    Layout.bottomMargin: ExLooks.spacing.xs
                    implicitHeight: 1
                    color: ExLooks.colors.border
                }

                ExText {
                    visible: root.shown.key !== "ram"
                    Layout.fillWidth: true
                    text: root.shown.key === "gpu" ? Translation.tr("Keeping the card busiest") : Translation.tr("Keeping the processor busiest")
                    role: "caption"
                    dim: true
                }

                Repeater {
                    model: root.programs ?? []

                    RowLayout {
                        id: programRow

                        required property var modelData
                        // The shell itself runs as quickshell, and is YukiUI to whoever reads this.
                        readonly property bool shell: programRow.modelData.name === "quickshell"
                        readonly property var entry: programRow.shell ? null : AppSearch.entryFor(programRow.modelData.app || programRow.modelData.name)

                        Layout.fillWidth: true
                        Layout.preferredHeight: 22
                        spacing: ExLooks.spacing.s

                        Image {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 18
                            sourceSize: Qt.size(36, 36)
                            asynchronous: true
                            source: programRow.shell
                                ? Quickshell.iconPath("preferences-desktop-theme", "application-x-executable")
                                : AppSearch.iconFor(programRow.modelData.app || programRow.modelData.name)
                        }
                        ExText {
                            Layout.fillWidth: true
                            text: programRow.shell ? "YukiUI" : (programRow.entry?.name || programRow.modelData.name)
                            role: "body"
                            elide: Text.ElideRight
                        }
                        ExText {
                            text: root.programValue(programRow.modelData.value)
                            role: "label"
                            font.features: ({ "tnum": 1 })
                        }
                    }
                }

                // Before the first reading, and when nothing is busy enough to name.
                ExText {
                    visible: root.shown.key !== "ram" && (root.programs?.length ?? 0) === 0
                    Layout.fillWidth: true
                    text: root.programs ? Translation.tr("Nothing is busy") : Translation.tr("Measuring…")
                    role: "body"
                    dim: true
                }

                Item {
                    Layout.fillHeight: true
                }
            }
        }
    }
}
