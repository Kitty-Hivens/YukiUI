pragma Singleton
pragma ComponentBehavior: Bound

// From https://github.com/caelestia-dots/shell with modifications.
// License: GPLv3

import qs.core
import qs.core.functions
import qs.common
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick

/**
 * For managing brightness of monitors. Supports both brightnessctl and ddcutil.
 */
Singleton {
    id: root
    signal brightnessChanged()

    property var ddcMonitors: []
    readonly property list<BrightnessMonitor> monitors: Quickshell.screens.map(screen => monitorComp.createObject(root, {
        screen
    }))

    function getMonitorForScreen(screen: ShellScreen): var {
        return monitors.find(m => m.screen === screen);
    }

    function increaseBrightness(): void {
        // if gamma is not yet 100, first increase gamma
        if (Hyprsunset.gamma !== 100) {
            Hyprsunset.setGamma(Hyprsunset.gamma + 5);
            return;
        }

        const focusedName = Hyprland.focusedMonitor.name;
        const monitor = monitors.find(m => focusedName === m.screen.name);
        if (monitor)
            monitor.fresh(() => monitor.setBrightness(monitor.brightness + 0.05));
    }

    function decreaseBrightness(): void {
        const focusedName = Hyprland.focusedMonitor.name;
        const monitor = monitors.find(m => focusedName === m.screen.name);
        if (!monitor) {
            Hyprsunset.setGamma(Hyprsunset.gamma - 5);
            return;
        }
        monitor.fresh(() => {
            if (monitor.brightness > 0)
                monitor.setBrightness(monitor.brightness - 0.05);
            // if brightness is 0, then decrease gamma
            else
                Hyprsunset.setGamma(Hyprsunset.gamma - 5);
        });
    }

    reloadableId: "brightness"

    onMonitorsChanged: {
        ddcMonitors = [];
        ddcProc.running = true;
    }

    function initializeMonitor(i: int): void {
        if (i >= monitors.length)
            return;
        monitors[i].initialize();
    }

    function ddcDetectFinished(): void {
        initializeMonitor(0);
    }

    // Re-read the current value from the hardware. The settings window is a
    // separate process, so a change made there is invisible to this one until
    // the value is read again. Refreshing on demand keeps the two agreeing.
    function refresh(): void {
        initializeMonitor(0);
    }

    Process {
        id: ddcProc

        command: ["ddcutil", "detect", "--brief"]
        stdout: SplitParser {
            splitMarker: "\n\n"
            onRead: data => {
                if (data.startsWith("Display ")) {
                    const lines = data.split("\n").map(l => l.trim());
                    root.ddcMonitors.push({
                        name: lines.find(l => l.startsWith("DRM connector:")).split("-").slice(1).join('-'),
                        busNum: lines.find(l => l.startsWith("I2C bus:")).split("/dev/i2c-")[1]
                    });
                }
            }
        }
        onExited: root.ddcDetectFinished()
    }

    Process {
        id: setProc
    }

    component BrightnessMonitor: QtObject {
        id: monitor

        required property ShellScreen screen
        property bool isDdc
        property string busNum
        property int rawMaxBrightness: 100
        property real brightness
        property real brightnessMultiplier: 1.0
        property real multipliedBrightness: Math.max(0, Math.min(1, brightness * (Config.options.light.antiFlashbang.enable ? brightnessMultiplier : 1)))
        property bool ready: false
        property bool animateChanges: !monitor.isDdc

        onBrightnessChanged: {
            if (!monitor.ready || monitor.reading) return;
            root.brightnessChanged();
        }

        /**
         * When the value was last read off the monitor or written to it, in
         * milliseconds. A monitor over DDC is changed from outside the shell
         * too, its own buttons, ddcutil, another session, and the shell kept
         * the value it read at startup: a key press then stepped from that,
         * and the monitor jumped from where it really was to near the other
         * end. Read again before acting on it, once it has gone stale.
         */
        property real readAt: 0
        /** A read is under way: what it brings is the monitor's own value,
         *  which is neither written back nor announced as a change. */
        property bool reading: false
        property var afterRead: null

        /** Runs `then` with the value as the monitor has it now. */
        function fresh(then) {
            if (!monitor.isDdc || !monitor.ready || Date.now() - monitor.readAt < 3000) {
                then();
                return;
            }
            monitor.afterRead = then;
            if (!monitor.reread.running) {
                monitor.reading = true;
                monitor.reread.running = true;
            }
        }

        readonly property Process reread: Process {
            command: ["ddcutil", "-b", monitor.busNum, "getvcp", "10", "--brief"]
            stdout: SplitParser {
                onRead: data => {
                    const [, , , current, max] = data.split(" ");
                    if (isNaN(parseInt(current)) || isNaN(parseInt(max)))
                        return;
                    monitor.rawMaxBrightness = parseInt(max);
                    monitor.brightness = parseInt(current) / monitor.rawMaxBrightness;
                    monitor.readAt = Date.now();
                }
            }
            onExited: {
                monitor.reading = false;
                const then = monitor.afterRead;
                monitor.afterRead = null;
                if (then)
                    then();
            }
        }

        // Only once the value has been read: from the nought it starts at to
        // the value read, it animated the backlight down and up again, and
        // every frame of it was written back.
        Behavior on multipliedBrightness {
            enabled: monitor.animateChanges && monitor.ready
            NumberAnimation {
                duration: 200
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveEffects
            }
        }
        // The backlight is written only for a change made here, never for the
        // value read from it. Each shell starting, the settings window
        // opening, and a shell on the test bench wrote it as they came up, and
        // the machine's screen dimmed for a moment each time.
        onMultipliedBrightnessChanged: {
            if (!monitor.ready || monitor.reading)
                return;
            setTimer.restart();
        }

        function initialize() {
            monitor.ready = false;
            const match = root.ddcMonitors.find(m => m.name === screen.name && !root.monitors.slice(0, root.monitors.indexOf(this)).some(mon => mon.busNum === m.busNum));
            isDdc = !!match;
            busNum = match?.busNum ?? "";
            initProc.command = isDdc ? ["ddcutil", "-b", busNum, "getvcp", "10", "--brief"] : ["sh", "-c", `echo "a b c $(brightnessctl g) $(brightnessctl m)"`];
            initProc.running = true;
        }

        readonly property Process initProc: Process {
            stdout: SplitParser {
                onRead: data => {
                    const [, , , current, max] = data.split(" ");
                    monitor.rawMaxBrightness = parseInt(max);
                    monitor.brightness = parseInt(current) / monitor.rawMaxBrightness;
                    monitor.readAt = Date.now();
                    monitor.ready = true;
                }
            }
            onExited: (exitCode, exitStatus) => {
                initializeMonitor(root.monitors.indexOf(monitor) + 1);
            }
        }

        // We need a delay for DDC monitors because they can be quite slow and might act weird with rapid changes
        property var setTimer: Timer {
            id: setTimer
            interval: monitor.isDdc ? 300 : 0
            onTriggered: {
                syncBrightness();
            }
        }

        function syncBrightness() {
            const brightnessValue = Math.max(monitor.multipliedBrightness, 0);
            if (isDdc) {
                // Nought as nought: a monitor's backlight at its lowest is
                // still lit, unlike a laptop panel's, which the floor of one
                // below is for. Held at one here, the shell said 0 and the
                // monitor stood at 1.
                const rawValueRounded = Math.max(Math.floor(brightnessValue * monitor.rawMaxBrightness), 0);
                setProc.exec(["ddcutil", "-b", busNum, "setvcp", "10", rawValueRounded]);
                monitor.readAt = Date.now();
            } else {
                const valuePercentNumber = Math.floor(brightnessValue * 100);
                let valuePercent = `${valuePercentNumber}%`;
                if (valuePercentNumber == 0) valuePercent = "1"; // Prevent fully black
                setProc.exec(["brightnessctl", "--class", "backlight", "s", valuePercent, "--quiet"])
            }
        }

        function setBrightness(value: real): void {
            value = Math.max(0, Math.min(1, value));
            monitor.brightness = value;
        }

        function setBrightnessMultiplier(value: real): void {
            monitor.brightnessMultiplier = value;
        }
    }

    Component {
        id: monitorComp

        BrightnessMonitor {}
    }

    // Anti-flashbang
    property int workspaceAnimationDelay: 500
    property int contentSwitchDelay: 30
    // Frames off the user's screen, so kept out of a directory the rest of the
    // machine can read.
    property string screenshotDir: `${Directories.temp}/brightness/antiflashbang`
    function brightnessMultiplierForLightness(x: real): real {
        // I hand picked some values and fitted an exponential curve for this
        // 6.600135 + 216.360356 * e^(-0.0811129189x)
        // Division by 100 is to normalize to [0, 1]
        return (6.600135 + 216.360356 * Math.pow(Math.E, -0.0811129189 * x)) / 100.0;
    }
    Variants {
        model: Quickshell.screens
        Scope {
            id: screenScope
            required property var modelData
            property string screenName: modelData.name
            property string screenshotPath: `${root.screenshotDir}/screenshot-${screenName}.png`
            Connections {
                enabled: Config.options.light.antiFlashbang.enable && Appearance.m3colors.darkmode
                target: Hyprland
                function onRawEvent(event) {
                    if (["activewindowv2", "windowtitlev2"].includes(event.name)) {
                        screenshotTimer.interval = root.contentSwitchDelay;
                        screenshotTimer.restart();
                    } else if (["workspacev2"].includes(event.name)) {
                        screenshotTimer.interval = root.workspaceAnimationDelay;
                        screenshotTimer.restart();
                    }
                }
            }

            Timer {
                id: screenshotTimer
                interval: 700 // This is what I have for a Hyprland ws anim
                onTriggered: {
                    screenshotProc.running = false;
                    screenshotProc.running = true;
                }
            }

            Process {
                id: screenshotProc
                command: ["bash", "-c",
                    `mkdir -p '${StringUtils.shellSingleQuoteEscape(root.screenshotDir)}'`
                    + ` && grim -o '${StringUtils.shellSingleQuoteEscape(screenScope.screenName)}' -`
                    + ` | magick png:- -colorspace Gray -format "%[fx:mean*100]" info:`
                ]
                stdout: StdioCollector {
                    id: lightnessCollector
                    onStreamFinished: {
                        Quickshell.execDetached(["rm", screenScope.screenshotPath]); // Cleanup
                        const lightness = lightnessCollector.text
                        const newMultiplier = root.brightnessMultiplierForLightness(parseFloat(lightness))
                        Brightness.getMonitorForScreen(screenScope.modelData).setBrightnessMultiplier(newMultiplier)
                    }
                }
            }
        }
    }

    // External trigger points

    IpcHandler {
        target: "brightness"

        function increment() {
            onPressed: root.increaseBrightness()
        }

        function decrement() {
            onPressed: root.decreaseBrightness()
        }

        /** The level of one output in percent, or "none" when it has no control. */
        function level(output: string): string {
            const monitor = root.monitors.find(m => m.screen.name === output);
            return monitor?.ready ? String(Math.round(monitor.brightness * 100)) : "none";
        }

        // Set through here rather than by the settings window driving the panel
        // itself, so the shell's own sliders and OSD keep showing the truth.
        function setLevel(output: string, percent: int): string {
            const monitor = root.monitors.find(m => m.screen.name === output);
            if (!monitor?.ready)
                return "none";
            monitor.setBrightness(percent / 100);
            return String(Math.round(monitor.brightness * 100));
        }
    }

    GlobalShortcut {
        name: "brightnessIncrease"
        description: "Increase brightness"
        onPressed: root.increaseBrightness()
    }

    GlobalShortcut {
        name: "brightnessDecrease"
        description: "Decrease brightness"
        onPressed: root.decreaseBrightness()
    }
}
