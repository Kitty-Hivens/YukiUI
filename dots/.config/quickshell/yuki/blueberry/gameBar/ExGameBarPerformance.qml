pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

import qs.core
import qs.core.services
import qs.blueberry.looks

// How hard the machine is working: a tile for each reading, its own last
// while drawn faintly behind it, and the one picked drawn large under them on
// a card, as quick settings sets off what is playing. A reading running high
// turns from the accent to amber and then to red, on the tiles and the graph.
//
// The graphics card is shown by how busy it is: where the driver says so, and
// for Intel's, which do not, by the kernel's accounts of each program's time on
// its engines, with the clock beside it. A card that says neither is left out.
// How many frames a game
// draws is the game's to say, through an overlay inside it, and the shell
// cannot see it.
ColumnLayout {
    id: root

    /** The widget is on screen, and the card is read only then. */
    property bool watching: false

    // Counted in once and out once. The widget turns visible while it is
    // still being built, so a change and the completion both arrive for it.
    property bool counted: false
    function count() {
        if (root.watching === root.counted)
            return;
        root.counted = root.watching;
        ResourceUsage.gpuWatchers += root.counted ? 1 : -1;
    }
    onWatchingChanged: root.count()
    Component.onCompleted: {
        root.count();
        root.countMemory();
    }
    Component.onDestruction: {
        if (root.counted)
            ResourceUsage.gpuWatchers--;
        if (root.memoryCounted)
            ResourceUsage.memoryWatchers--;
    }

    // Where the memory went is read only while memory is the reading shown.
    readonly property bool readingMemory: root.watching && root.shown.key === "ram"
    property bool memoryCounted: false
    function countMemory() {
        if (root.readingMemory === root.memoryCounted)
            return;
        root.memoryCounted = root.readingMemory;
        ResourceUsage.memoryWatchers += root.memoryCounted ? 1 : -1;
    }
    onReadingMemoryChanged: root.countMemory()

    /**
     * An amount of memory given in KiB, in gigabytes from a thousand megabytes
     * up, so a list does not show 1015 MB beside 1.3 GB, and megabytes below.
     */
    function amount(kb: real): string {
        if (kb >= 1000 * 1024)
            return Translation.tr("%1 GB").arg((kb / (1024 * 1024)).toFixed(1));
        return Translation.tr("%1 MB").arg(Math.round(kb / 1024));
    }

    /**
     * What the memory in use is made of, in the order the bar draws it. Most
     * of what is in use on a machine with integrated graphics and zram is in
     * the two places no list of processes shows: the graphics driver takes its
     * buffers, and keeps the pages freed of them, straight from the system,
     * and zram keeps the swap it compresses in memory too.
     *
     * Coloured as a categorical set, the first four slots in the order they
     * were validated in for colour blindness, each stepped for its theme, with
     * the rest a neutral grey: the amber the tiles turn under load is a
     * warning, and none of these is one.
     */
    readonly property var memoryParts: {
        const reading = ResourceUsage.memoryBreakdown;
        if (!reading)
            return [];
        const dark = ExLooks.dark;
        const parts = [
            { name: Translation.tr("Programs"), kb: reading.programs, color: dark ? "#338ced" : "#257de0", note: "" },
            { name: Translation.tr("Graphics"), kb: reading.graphics, color: dark ? "#e76624" : "#f47230",
                note: Translation.tr("Including the driver's spare pages") },
            { name: Translation.tr("Compressed swap"), kb: reading.swap, color: dark ? "#00a888" : "#00b894",
                note: reading.swapHeld > 0 ? Translation.tr("Holds %1 swapped out").arg(root.amount(reading.swapHeld)) : "" },
            { name: Translation.tr("Kernel"), kb: reading.kernel, color: dark ? "#d28e05" : "#f2a600", note: "" },
            { name: Translation.tr("Cache and other"), kb: reading.other, color: ExLooks.colors.textDim, note: "" }
        ];
        // Under a megabyte is nothing to draw or to name.
        return parts.filter(part => part.kb >= 1024);
    }
    readonly property var memoryTop: ResourceUsage.memoryBreakdown?.top ?? []

    function percent(value: real): string {
        return `${Math.round(value * 100)}%`;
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

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: graphColumn.implicitHeight + 2 * ExLooks.spacing.m
        radius: ExLooks.radius.tile
        color: ExLooks.colors.glassSunken

        ColumnLayout {
            id: graphColumn

            x: ExLooks.spacing.m
            y: ExLooks.spacing.m
            width: parent.width - 2 * ExLooks.spacing.m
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

            // The graph between its scale: the top and the bottom on the
            // right, how far it reaches back under it. A history still
            // filling is spread over the whole width, and says how far back
            // it really goes.
            Item {
                Layout.fillWidth: true
                implicitHeight: 96 + ExLooks.spacing.xs + scaleLength.implicitHeight

                ExGameBarGraph {
                    id: graph

                    width: parent.width - scaleTop.implicitWidth - ExLooks.spacing.s
                    height: 96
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

    // Where the memory in use went, under its graph: a thin bar of the whole
    // memory, the parts in use from its start and what is free left as the
    // track, then the parts by name and amount, and the programs holding the
    // most, an application once however many processes it runs.
    Rectangle {
        visible: root.shown.key === "ram" && root.memoryParts.length > 0
        Layout.fillWidth: true
        implicitHeight: breakdownColumn.implicitHeight + 2 * ExLooks.spacing.m
        radius: ExLooks.radius.tile
        color: ExLooks.colors.glassSunken

        ColumnLayout {
            id: breakdownColumn

            x: ExLooks.spacing.m
            y: ExLooks.spacing.m
            width: parent.width - 2 * ExLooks.spacing.m
            spacing: ExLooks.spacing.s

            // Each part a pill of its share of all the memory, two pixels of
            // the card between them, and the track after the last for what is
            // free.
            Item {
                id: bar

                readonly property real gap: 2
                readonly property real total: ResourceUsage.memoryBreakdown?.total ?? 0
                /** Where each part starts and how long it is, and where the track starts. */
                readonly property var layout: {
                    const shown = root.memoryParts;
                    const room = bar.width - bar.gap * shown.length;
                    const spans = [];
                    let at = 0;
                    for (const part of shown) {
                        const length = bar.total > 0 ? Math.max(bar.height, room * part.kb / bar.total) : 0;
                        spans.push({ x: at, width: length, color: part.color });
                        at += length + bar.gap;
                    }
                    return { spans: spans, trackFrom: at };
                }

                Layout.fillWidth: true
                Layout.topMargin: ExLooks.spacing.xs
                implicitHeight: 8

                Rectangle {
                    visible: bar.layout.trackFrom < bar.width - bar.height
                    x: bar.layout.trackFrom
                    width: bar.width - bar.layout.trackFrom
                    height: bar.height
                    radius: height / 2
                    color: ExLooks.colors.sliderTrack
                }
                Repeater {
                    model: bar.layout.spans

                    Rectangle {
                        required property var modelData
                        x: modelData.x
                        width: modelData.width
                        height: bar.height
                        radius: height / 2
                        color: modelData.color
                    }
                }
            }

            // The parts by name, in the bar's order, each with its amount.
            ColumnLayout {
                Layout.fillWidth: true
                spacing: ExLooks.spacing.xs

                Repeater {
                    model: root.memoryParts

                    delegate: Item {
                        id: legendRow

                        required property var modelData

                        Layout.fillWidth: true
                        implicitHeight: legendLine.implicitHeight

                        RowLayout {
                            id: legendLine

                            width: parent.width
                            spacing: ExLooks.spacing.s

                            Rectangle {
                                Layout.alignment: Qt.AlignTop
                                Layout.topMargin: 5
                                implicitWidth: 8
                                implicitHeight: 8
                                radius: 4
                                color: legendRow.modelData.color
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                ExText {
                                    Layout.fillWidth: true
                                    text: legendRow.modelData.name
                                    role: "label"
                                    elide: Text.ElideRight
                                }
                                ExText {
                                    Layout.fillWidth: true
                                    visible: legendRow.modelData.note.length > 0
                                    text: legendRow.modelData.note
                                    role: "caption"
                                    dim: true
                                    wrapMode: Text.Wrap
                                }
                            }
                            ExText {
                                Layout.alignment: Qt.AlignTop
                                text: root.amount(legendRow.modelData.kb)
                                role: "label"
                                font.features: ({ "tnum": 1 })
                            }
                        }
                    }
                }
            }

            // The programs holding the most.
            ExText {
                visible: root.memoryTop.length > 0
                Layout.fillWidth: true
                Layout.topMargin: ExLooks.spacing.s
                text: Translation.tr("Holding the most")
                role: "caption"
                dim: true
            }
            Repeater {
                model: root.memoryTop

                RowLayout {
                    id: programRow

                    required property var modelData
                    // The shell itself runs as quickshell, and is YukiUI to whoever reads this.
                    readonly property var entry: programRow.modelData.name === "quickshell" ? null : AppSearch.entryFor(programRow.modelData.app || programRow.modelData.name)

                    Layout.fillWidth: true
                    spacing: ExLooks.spacing.s

                    Image {
                        Layout.preferredWidth: 20
                        Layout.preferredHeight: 20
                        sourceSize: Qt.size(40, 40)
                        asynchronous: true
                        source: programRow.modelData.name === "quickshell"
                            ? Quickshell.iconPath("preferences-desktop-theme", "application-x-executable")
                            : AppSearch.iconFor(programRow.modelData.app || programRow.modelData.name)
                    }
                    ExText {
                        Layout.fillWidth: true
                        text: programRow.modelData.name === "quickshell" ? "YukiUI"
                            : (programRow.entry?.name || programRow.modelData.name)
                        role: "body"
                        elide: Text.ElideRight
                    }
                    ExText {
                        text: root.amount(programRow.modelData.kb)
                        role: "label"
                        font.features: ({ "tnum": 1 })
                    }
                }
            }
        }
    }
}
