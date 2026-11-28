pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import qs.core.functions
import qs.common

Singleton {
    id: root
    property string filePath: Directories.shellConfigPath
    property alias options: configOptionsJsonAdapter
    property bool ready: false
    property int readWriteDelay: 50 // milliseconds
    property bool blockWrites: false
    property bool contentsUnreadable: false

    /**
     * The file as an older shell wrote it, brought up to date, or "" when it
     * needs nothing. Blueberry was called experimental before, its id and its
     * options with it, and a file read as it stood came up on the fallback
     * desktop with every Blueberry option at its default, which the next
     * write then put over the old ones for good.
     */
    function migrated(text: string): string {
        let parsed;
        try {
            parsed = JSON.parse(text);
        } catch (error) {
            return "";
        }
        if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed))
            return "";
        let changed = false;
        if (parsed.experimental !== undefined) {
            if (parsed.blueberry === undefined)
                parsed.blueberry = parsed.experimental;
            delete parsed.experimental;
            changed = true;
        }
        if (parsed.panelFamily === "experimental") {
            parsed.panelFamily = "blueberry";
            changed = true;
        }
        if (Array.isArray(parsed.disabledEnvironments) && parsed.disabledEnvironments.includes("experimental")) {
            parsed.disabledEnvironments = [...new Set(parsed.disabledEnvironments.map(id => id === "experimental" ? "blueberry" : id))];
            changed = true;
        }
        // The update command every config was written with before the shell had
        // an updater of its own. Left as it was, it went on upgrading pacman's
        // packages alone and never YukiUI. One somebody wrote themselves stays.
        if (parsed.apps?.update === "kitty -1 --hold=yes fish -i -c 'pkexec pacman -Syu'") {
            parsed.apps.update = "";
            changed = true;
        }
        return changed ? JSON.stringify(parsed, null, 4) : "";
    }

    /** A migrated file is being written, and the options are read from it once it is. */
    property bool migrating: false

    /** Empty counts as usable: that is a first run, and there is nothing to lose. */
    function contentsAreUsable(text) {
        if (!text || text.trim().length === 0)
            return true;
        try {
            const parsed = JSON.parse(text);
            // The adapter refuses anything that is not an object too, and
            // refusing it here for a different reason would come to the same
            // thing: defaults kept, then written back over the file.
            return parsed !== null && typeof parsed === "object" && !Array.isArray(parsed);
        } catch (error) {
            return false;
        }
    }

    function setNestedValue(nestedKey, value) {
        let keys = nestedKey.split(".");
        let obj = root.options;
        let parents = [obj];

        // Traverse and collect parent objects
        for (let i = 0; i < keys.length - 1; ++i) {
            if (!obj[keys[i]] || typeof obj[keys[i]] !== "object") {
                obj[keys[i]] = {};
            }
            obj = obj[keys[i]];
            parents.push(obj);
        }

        // Convert value to correct type using JSON.parse when safe
        let convertedValue = value;
        if (typeof value === "string") {
            let trimmed = value.trim();
            if (trimmed === "true" || trimmed === "false" || !isNaN(Number(trimmed))) {
                try {
                    convertedValue = JSON.parse(trimmed);
                } catch (e) {
                    convertedValue = value;
                }
            }
        }

        obj[keys[keys.length - 1]] = convertedValue;
    }

    Timer {
        id: fileReloadTimer
        interval: root.readWriteDelay
        repeat: false
        onTriggered: {
            configFileView.reload()
        }
    }

    /** A write asked for before the file had been read, held until it has been. */
    property bool writePending: false
    onReadyChanged: {
        if (root.ready && root.writePending)
            fileWriteTimer.restart();
    }

    Timer {
        id: fileWriteTimer
        interval: root.readWriteDelay
        repeat: false
        onTriggered: {
            // Not over contents that could not be read. The options hold
            // defaults in that case, and writing those is what turns a config
            // damaged while the machine was off into a config that is gone.
            if (root.contentsUnreadable)
                return;
            // Nor before they have been read at all. The adapter writes every
            // option at once, so a single setting changed while the file was
            // still being loaded put the defaults for all the others over it --
            // which is how a shell comes back on a different panel family than
            // it was left on.
            if (!root.ready) {
                root.writePending = true;
                return;
            }
            root.writePending = false;
            configFileView.writeAdapter()
        }
    }

    // The settings still in the folder of the shell YukiUI grew out of: moved,
    // then the shell starts again, so everything that reads them finds them.
    Process {
        id: legacyCheck
        command: ["test", "-d", Directories.legacyShellConfig]
        onExited: exitCode => {
            if (exitCode !== 0) {
                configFileView.writeAdapter();
                return;
            }
            console.log("[Config] moving the settings from", Directories.legacyShellConfig, "to", Directories.shellConfig);
            moveLegacy.running = true;
        }
    }
    Process {
        id: moveLegacy
        command: ["bash", Directories.configMoveScriptPath]
        stderr: StdioCollector {
            onStreamFinished: {
                if (text.trim().length > 0)
                    console.warn("[Config]", text.trim());
            }
        }
        onExited: exitCode => {
            // Moved or not, whatever is in the new place now is what is read.
            // Nothing is written as defaults over a move that went half way.
            if (exitCode !== 0)
                console.warn("[Config] not everything could be moved, see above");
            Quickshell.reload(false);
        }
    }

    FileView {
        id: configFileView
        path: root.filePath
        watchChanges: true
        blockWrites: root.blockWrites
        onFileChanged: fileReloadTimer.restart()
        onAdapterUpdated: fileWriteTimer.restart()
        onLoaded: {
            // A file that was read is not the same as a file that parsed. The
            // read succeeding is what gets reported here. Contents that are not
            // JSON only produce a warning, and the options keep whatever they
            // already held -- which at startup is the defaults for every one of
            // them. The shell then comes up as though nothing had ever been
            // configured, and the first setting changed after that writes those
            // defaults over the file, so a config damaged while the machine was
            // off is finished off by the next thing the user clicks.
            //
            // Coming up on defaults is survivable. Writing them back is not, so
            // that is what stops. Rechecked on every load, so repairing the file
            // by hand lifts it again.
            root.contentsUnreadable = !root.contentsAreUsable(configFileView.text());
            if (root.contentsUnreadable)
                console.error("[Config] the config file is not readable as JSON: running on defaults and refusing to write over it");
            // Brought up to date before anything reads it: ready only once the
            // new text is written, which is also when the options take it in.
            const update = root.contentsUnreadable ? "" : root.migrated(configFileView.text());
            if (update.length > 0) {
                console.log("[Config] the config file was written by an older shell, bringing it up to date");
                root.migrating = true;
                configFileView.setText(update);
                return;
            }
            root.ready = true;
        }
        onSaved: {
            if (!root.migrating)
                return;
            root.migrating = false;
            root.ready = true;
        }
        onSaveFailed: {
            if (!root.migrating)
                return;
            // Left as it was and not written over, as for a file that does
            // not parse: the old options are lost to this run, not to the file.
            console.error("[Config] could not bring the config file up to date, leaving it alone");
            root.migrating = false;
            root.contentsUnreadable = true;
            root.ready = true;
        }
        onLoadFailed: error => {
            if (error == FileViewError.FileNotFound) {
                // Not there, perhaps because it is still where the shell kept
                // it before. Written as defaults only once that is ruled out:
                // written first, they would stand in the way of the move.
                legacyCheck.running = true;
            }
        }

        JsonAdapter {
            id: configOptionsJsonAdapter

            // The environment's id: "ii", "waffle" or "blueberry". Blueberry is
            // the one installed by default, and the others only when asked for.
            property string panelFamily: "blueberry"

            /**
             * Environments that are installed but not offered.
             *
             * Named rather than deleted, so turning one back on costs a line
             * instead of an install, and so an environment that ships with the
             * shell does not have to be present to be switched away from.
             * Naming the one already in use does not take it down: an explicit
             * choice outranks a default, and a desktop should not vanish on an
             * update. It only stops being offered.
             *
             * Empty by default, as for plugins below: a desktop is installed only
             * when asked for now, so the install is the consent, and one asked
             * for at install time should not come up switched off.
             */
            property list<string> disabledEnvironments: []

            /**
             * Plugins that are installed but not built.
             *
             * Empty by default: a plugin is installed on purpose, so the
             * install is the consent. Named here, its entry never runs at all,
             * which is the difference that matters -- a plugin switched off
             * cannot start a process or claim a shortcut.
             */
            property list<string> disabledPlugins: []

            property JsonObject policies: JsonObject {
                property int ai: 1 // 0: No | 1: Yes | 2: Local
                property int weeb: 1 // 0: No | 1: Open | 2: Closet
            }

            property JsonObject ai: JsonObject {
                property string systemPrompt: "## Style\n- Use casual tone, don't be formal!\n- Always be brief and to the point, unless asked otherwise\n- Don't repeat the user's question\n- Be approachable: Avoid using overly complicated, domain-specific terms and provide analogies when asked to explain a concept\n\n## Context (ignore when irrelevant)\n- You are a helpful and inspiring sidebar assistant on a {DISTRO} Linux system\n- Desktop environment: {DE}\n- Current date & time: {DATETIME}\n- Focused app: {WINDOWCLASS}\n\n## Presentation\n- Use Markdown features in your response: \n  - **Bold** text to **highlight keywords** in your response\n  - **Split long information into small sections** with h2 headers and a relevant emoji at the start of it (for example `## 🐧 Linux`). Bullet points are preferred over long paragraphs, unless you're offering writing support or instructed otherwise by the user.\n- Asked to compare different options? You should firstly use a table to compare the main aspects, then elaborate or include relevant comments from online forums *after* the table. Make sure to provide a final recommendation for the user's use case!\n- Use LaTeX formatting for mathematical and scientific notations whenever appropriate. Enclose all LaTeX '$$' delimiters. NEVER generate LaTeX code in a latex block unless the user explicitly asks for it. DO NOT use LaTeX for regular documents (resumes, letters, essays, CVs, etc.).\n\nThanks!\n"
                property string tool: "functions" // search, functions, or none
                property list<var> extraModels: [
                    {
                        "api_format": "openai", // Most of the time you want "openai". Use "gemini" for Google's models
                        "description": "This is a custom model. Edit the config to add more! | Anyway, this is DeepSeek R1 Distill LLaMA 70B",
                        "endpoint": "https://openrouter.ai/api/v1/chat/completions",
                        "homepage": "https://openrouter.ai/deepseek/deepseek-r1-distill-llama-70b:free", // Not mandatory
                        "icon": "spark-symbolic", // Not mandatory
                        "key_get_link": "https://openrouter.ai/settings/keys", // Not mandatory
                        "key_id": "openrouter",
                        "model": "deepseek/deepseek-r1-distill-llama-70b:free",
                        "name": "Custom: DS R1 Dstl. LLaMA 70B",
                        "requires_key": true
                    }
                ]
            }

            property JsonObject appearance: JsonObject {
                property bool extraBackgroundTint: true
                property int fakeScreenRounding: 2 // 0: None | 1: Always | 2: When not fullscreen
                property JsonObject fonts: JsonObject {
                    property string main: "Google Sans Flex"
                    property string numbers: "Google Sans Flex"
                    property string title: "Google Sans Flex"
                    property string iconNerd: "JetBrains Mono NF"
                    property string monospace: "JetBrains Mono NF"
                    property string reading: "Readex Pro"
                    property string expressive: "Space Grotesk"
                }
                property JsonObject transparency: JsonObject {
                    property bool enable: false
                    property bool automatic: true
                    property real backgroundTransparency: 0.11
                    property real contentTransparency: 0.57
                }
                property JsonObject wallpaperTheming: JsonObject {
                    property bool enableAppsAndShell: true
                    property bool enableQtApps: true
                    property bool enableTerminal: true
                    property JsonObject terminalGenerationProps: JsonObject {
                        property real harmony: 0.6
                        property real harmonizeThreshold: 100
                        property real termFgBoost: 0.35
                        property bool forceDarkMode: false
                    }
                }
                property JsonObject palette: JsonObject {
                    property string type: "auto" // Allowed: auto, scheme-content, scheme-expressive, scheme-fidelity, scheme-fruit-salad, scheme-monochrome, scheme-neutral, scheme-rainbow, scheme-tonal-spot
                    property string accentColor: ""
                }
            }

            property JsonObject audio: JsonObject {
                // Values in %
                property JsonObject protection: JsonObject {
                    // Prevent sudden bangs
                    property bool enable: false
                    property real maxAllowedIncrease: 10
                    property real maxAllowed: 99
                }
            }

            property JsonObject apps: JsonObject {
                // Desktop entry ids started on the second graphics card whatever
                // the entry asks, and ones kept off it whatever the entry asks.
                property list<string> secondGpu: []
                property list<string> firstGpu: []
                // Empty means the shell's own bluetooth settings. A command named
                // here still wins, which is how overskride or blueman comes back.
                property string bluetooth: ""
                property string changePassword: "kitty -1 --hold=yes fish -i -c 'passwd'"
                // Empty means the shell's own network settings, which cover wifi,
                // tethering, VPN profiles and the daemon underneath. A command named
                // here still wins, which is how nmtui or anything else comes back.
                property string network: ""
                property string manageUser: "kcmshell6 kcm_users"
                property string networkEthernet: ""
                property string taskManager: "resources"
                property string terminal: "kitty -1" // This is only for shell actions
                // Empty means the shell's own updater, which brings YukiUI up to
                // date with the system when it knows where its repository is, and
                // the system alone otherwise. A command named here still wins.
                property string update: ""
                // Empty means the shell's own sound settings. It is not spelled
                // out as a command because a default is written into the user's
                // config file the first time anything is saved, and this one
                // carried an absolute path to the shell -- so moving the shell
                // left every existing config pointing at a file that was no
                // longer there, and the button did nothing. Naming a command here
                // still overrides it, which is how pavucontrol comes back.
                property string volumeMixer: ""
            }

            property JsonObject background: JsonObject {
                property JsonObject widgets: JsonObject {
                    property JsonObject clock: JsonObject {
                        property bool enable: true
                        property bool showOnlyWhenLocked: false
                        property string placementStrategy: "leastBusy" // "free", "leastBusy", "mostBusy"
                        property real x: 100
                        property real y: 100
                        property string style: "cookie"        // Options: "cookie", "digital"
                        property string styleLocked: "cookie"  // Options: "cookie", "digital"
                        property JsonObject cookie: JsonObject {
                            property bool aiStyling: false
                            property int sides: 14
                            property string dialNumberStyle: "full"   // Options: "dots" , "numbers", "full" , "none"
                            property string hourHandStyle: "fill"     // Options: "classic", "fill", "hollow", "hide"
                            property string minuteHandStyle: "medium" // Options "classic", "thin", "medium", "bold", "hide"
                            property string secondHandStyle: "dot"    // Options: "dot", "line", "classic", "hide"
                            property string dateStyle: "bubble"       // Options: "border", "rect", "bubble" , "hide"
                            property bool timeIndicators: true
                            property bool hourMarks: false
                            property bool dateInClock: true
                            property bool constantlyRotate: false
                            property bool useSineCookie: false
                        }
                        property JsonObject digital: JsonObject {
                            property bool adaptiveAlignment: true
                            property bool showDate: true
                            property bool animateChange: true
                            property bool vertical: false
                            property JsonObject font: JsonObject {
                                property string family: "Google Sans Flex"
                                property real weight: 350
                                property real width: 100
                                property real size: 90
                                property real roundness: 0
                            }
                        }
                        property JsonObject quote: JsonObject {
                            property bool enable: false
                            property string text: ""
                        }
                    }
                    property JsonObject weather: JsonObject {
                        property bool enable: false
                        property string placementStrategy: "free" // "free", "leastBusy", "mostBusy"
                        property real x: 400
                        property real y: 100
                    }
                }
                property string wallpaperPath: ""
                // The folder wallpapers are picked from, a path. Empty for Pictures/Wallpapers.
                property string wallpaperFolder: ""
                property string thumbnailPath: ""
                property bool hideWhenFullscreen: true
                property JsonObject parallax: JsonObject {
                    property bool vertical: false
                    property bool autoVertical: false
                    property bool enableWorkspace: false
                    property real workspaceZoom: 1.07 // Relative to wallpaper size
                    property bool enableSidebar: false
                    property real widgetsFactor: 1.2
                }
            }

            property JsonObject bar: JsonObject {
                property JsonObject autoHide: JsonObject {
                    property bool enable: false
                    property int hoverRegionWidth: 2
                    property bool pushWindows: false
                    property JsonObject showWhenPressingSuper: JsonObject {
                        property bool enable: true
                        property int delay: 140
                    }
                }
                property bool hideWhenFullscreen: true // Unmap bar under a fullscreen window so Hyprland can direct-scanout it (fixes VRR pacing)
                property bool bottom: false // Instead of top
                property int cornerStyle: 0 // 0: Hug | 1: Float | 2: Plain rectangle
                property bool floatStyleShadow: true // Show shadow behind bar when cornerStyle == 1 (Float)
                property bool borderless: false // true for no grouping of items
                property string topLeftIcon: "spark" // Options: "distro" or any icon name in ~/.config/quickshell/yuki/assets/icons
                property bool showBackground: true
                property bool verbose: true
                property bool vertical: false
                property JsonObject resources: JsonObject {
                    property bool alwaysShowSwap: true
                    property bool alwaysShowCpu: true
                    property int memoryWarningThreshold: 95
                    property int swapWarningThreshold: 85
                    property int cpuWarningThreshold: 90
                }
                property list<string> screenList: [] // List of names, like "eDP-1", find out with 'hyprctl monitors' command
                property JsonObject utilButtons: JsonObject {
                    property bool showScreenSnip: true
                    property bool showColorPicker: false
                    property bool showMicToggle: false
                    property bool showKeyboardToggle: true
                    property bool showDarkModeToggle: true
                    property bool showPerformanceProfileToggle: false
                    property bool showScreenRecord: false
                }
                property JsonObject workspaces: JsonObject {
                    property bool monochromeIcons: true
                    property int shown: 10
                    property bool showAppIcons: true
                    property bool alwaysShowNumbers: false
                    property int showNumberDelay: 300 // milliseconds
                    property list<string> numberMap: ["1", "2"] // Characters to show instead of numbers on workspace indicator
                    property bool useNerdFont: false
                }
                property JsonObject weather: JsonObject {
                    property bool enable: false
                    property bool enableGPS: true // gps based location
                    property string city: "" // When 'enableGPS' is false
                    property bool useUSCS: false // Instead of metric (SI) units
                    property int fetchInterval: 10 // minutes
                }
                property JsonObject indicators: JsonObject {
                    property JsonObject notifications: JsonObject {
                        property bool showUnreadCount: false
                    }
                }
                property JsonObject tooltips: JsonObject {
                    property bool clickToShow: false
                }
            }

            property JsonObject battery: JsonObject {
                property int low: 20
                property int critical: 5
                property int full: 101
                property bool automaticSuspend: true
                property int suspend: 3
            }

            property JsonObject calendar: JsonObject {
                property string locale: "en-GB"
            }

            property JsonObject cheatsheet: JsonObject {
                // Use a nerdfont to see the icons
                // 0: 󰖳  | 1: 󰌽 | 2: 󰘳 | 3:  | 4: 󰨡
                // 5:  | 6:  | 7: 󰣇 | 8:  | 9: 
                // 10:  | 11:  | 12:  | 13:  | 14: 󱄛
                property string superKey: ""
                property bool useMacSymbol: false
                property bool splitButtons: false
                property bool useMouseSymbol: false
                property bool useFnSymbol: false
                property JsonObject fontSize: JsonObject {
                    property int key: Appearance.font.pixelSize.smaller
                    property int comment: Appearance.font.pixelSize.smaller
                }
            }

            property JsonObject conflictKiller: JsonObject {
                property bool autoKillNotificationDaemons: false
                property bool autoKillTrays: false
            }

            property JsonObject crosshair: JsonObject {
                // Valorant crosshair format. Use https://www.vcrdb.net/builder
                property string code: "0;P;d;1;0l;10;0o;2;1b;0"
            }

            property JsonObject dock: JsonObject {
                property bool enable: false
                property bool monochromeIcons: true
                property real height: 60
                property real hoverRegionHeight: 2
                property bool pinnedOnStartup: false
                property bool hoverToReveal: true // When false, only reveals on empty workspace
                property list<string> pinnedApps: [ // IDs of pinned entries
                    "org.gnome.Nautilus", "kitty",]
                property list<string> ignoredAppRegexes: []
            }

            property JsonObject interactions: JsonObject {
                property JsonObject scrolling: JsonObject {
                    property bool fasterTouchpadScroll: false // Enable faster scrolling with touchpad
                    property int mouseScrollDeltaThreshold: 120 // delta >= this then it gets detected as mouse scroll rather than touchpad
                    property int mouseScrollFactor: 120
                    property int touchpadScrollFactor: 450
                }
                property JsonObject deadPixelWorkaround: JsonObject { // Hyprland leaves out 1 pixel on the right for interactions
                    property bool enable: false
                }
            }

            property JsonObject language: JsonObject {
                property string ui: "auto" // UI language. "auto" for system locale, or specific language code like "zh_CN", "en_US"
                property JsonObject translator: JsonObject {
                    property string engine: "auto" // Run `trans -list-engines` for available engines. auto should use google
                    property string targetLanguage: "auto" // Run `trans -list-all` for available languages
                    property string sourceLanguage: "auto"
                }
            }

            property JsonObject launcher: JsonObject {
                property list<string> pinnedApps: [ "org.gnome.Nautilus", "kitty", "cmake-gui"]
            }

            property JsonObject light: JsonObject {
                property JsonObject night: JsonObject {
                    property bool automatic: true
                    property string from: "19:00" // Format: "HH:mm", 24-hour time
                    property string to: "06:30"   // Format: "HH:mm", 24-hour time
                    property int colorTemperature: 5000
                }
                property JsonObject antiFlashbang: JsonObject {
                    property bool enable: false
                }
            }

            property JsonObject gameMode: JsonObject {
                property bool active: false
                property bool autoOnFullscreen: false
                property bool visual: true
                property bool system: true
                property bool wallpaper: true
                /// How long a game has to hold a screen before the shell gives up its
                /// windows on it, in seconds, or nought to keep them for good. Standing
                /// aside is instant either way, this is only about letting the surfaces
                /// go, which is the part that costs a rebuild to undo and which measured
                /// out as buying nothing. See GameMode.standDownOn.
                property int standDownDelay: 0

                /**
                 * The watchdog that keeps a game the only thing on the machine.
                 *
                 * Read by scripts/system/game-guard.py, which runs as a unit of
                 * its own and is handed these through a state file, so nothing
                 * here takes effect in this process. It steps in twice: memory
                 * that has run out closes the fattest thing that is not the
                 * game, and a game being kept off the processor freezes the
                 * greediest thing that is not the game until the game is over.
                 */
                property JsonObject guard: JsonObject {
                    /// Off until somebody asks for it. It closes programs.
                    property bool enable: false
                    property bool killOnMemory: true
                    property bool freezeOnCpu: true
                    /// On a processor with performance and efficiency cores,
                    /// whether everything that is not the game or the session
                    /// runs on the efficiency cores while the mode is on.
                    property bool pinBackground: true
                    /// Whether to tell the kernel's own killer the same order of
                    /// preference. Everything under the user manager starts on
                    /// one adjustment, which leaves the choice to resident size
                    /// alone and puts a game with a gigabyte of textures near the
                    /// front of the queue.
                    property bool raiseOomScores: true
                    /// How little of memory may be left available, as a share of
                    /// all of it, before something is closed for it.
                    property real memoryFloor: 0.08
                    /// The other way in: memory pressure over ten seconds, which
                    /// is what a machine reads while it swaps rather than while
                    /// it fills up.
                    property real memoryPressure: 20
                    /// How many ticks in a row a reading has to hold. One tick is
                    /// a second.
                    property int memoryTicks: 2
                    /// How long a program is given to close itself before it is
                    /// killed, in seconds.
                    property int killGrace: 3
                    /// How much closing something has to give back to be worth
                    /// doing, in megabytes, counted proportionally so a browser's
                    /// shared pages are not counted once per process.
                    property int minReclaimMb: 200
                    /// How much of a running game process's time may be lost
                    /// waiting for a core, as a share of the time it got, before
                    /// something is frozen for it. Counted per process and only
                    /// for ones actually running: a launcher idling on sixty
                    /// threads reads as starving otherwise, since every wakeup is
                    /// charged the scheduler's own latency.
                    property real cpuStarvation: 0.25
                    /// Processor pressure over ten seconds, read only when there
                    /// is no game window to measure directly.
                    property real cpuPressure: 25
                    property int cpuTicks: 5
                    /// How many cores something has to be taking to be frozen.
                    property real minCpuShare: 2.0
                    /// Seconds of quiet after each intervention.
                    property int cooldown: 10
                    /// How long a process is left alone after it starts, in
                    /// seconds. A game spends its first minute loading with every
                    /// core it can reach and no window to show for it, which is
                    /// exactly what this would otherwise pick as a victim.
                    property int youngGrace: 60
                    /// How much of the graphics card something has to be using to
                    /// be left alone, as a share. Whatever is drawing is either
                    /// the game before it has a window or something being watched.
                    property real gpuFloor: 0.05
                    /// What the rest of the session's oom_score_adj is raised to
                    /// while the mode is on. Only raising is possible without
                    /// privileges, and relative order is all the kernel reads.
                    property int oomScoreAdj: 700
                    /// Names never touched, on top of the session's own, matched
                    /// against both the short name the kernel keeps and the
                    /// executable's.
                    property list<string> keep: []
                    /// Log what would happen without doing any of it.
                    property bool dryRun: false
                }
            }

            property JsonObject lock: JsonObject {
                property bool useHyprlock: false
                property bool launchOnStartup: false
                property JsonObject blur: JsonObject {
                    property bool enable: true
                    property real radius: 100
                    property real extraZoom: 1.1
                }
                property bool centerClock: true
                property bool showLockedText: true
                property JsonObject security: JsonObject {
                    property bool unlockKeyring: true
                    property bool requirePasswordToPower: false
                }
                property bool materialShapeChars: true
            }

            property JsonObject media: JsonObject {
                // Attempt to remove dupes (the aggregator playerctl one and browsers' native ones when there's plasma browser integration)
                property bool filterDuplicatePlayers: true
            }

            property JsonObject networking: JsonObject {
                // Naming the client beats impersonating a browser: Cloudflare challenges a
                // Chrome user agent that arrives without a Chrome TLS fingerprint, which is
                // what turned every Danbooru request -- api and cdn alike -- into a 403.
                property string userAgent: "YukiUI-Shell/1.0 (+https://github.com/Kitty-Hivens/YukiUI)"
            }

            property JsonObject notifications: JsonObject {
                property int timeout: 7000
                // How many are kept once they stop being shown. The stored list
                // had no ceiling and is rewritten whole on every new one, so
                // left alone it grows for as long as nobody clears it.
                property int keep: 200
                // Applications whose notifications are turned away, by desktop
                // entry id. Neither shown nor kept.
                property list<string> blockedApps: []
                // Named the way the two places that read it have named it since
                // the rename that never reached this file: the switch wrote to a
                // key that did not exist, so it threw instead of writing, and the
                // popup asked for the same missing key through a guard and got
                // false every time. Nothing was ever stored under the old name.
                property JsonObject forceMonitor: JsonObject {
                    property bool enable: false
                    property string name: "" // Name of the monitor to show notifications on, like "eDP-1". Find out with 'hyprctl monitors' command
                }
            }

            property JsonObject osd: JsonObject {
                property int timeout: 1000
            }

            property JsonObject osk: JsonObject {
                property string layout: "qwerty_full"
                property bool pinnedOnStartup: false
            }

            property JsonObject overlay: JsonObject {
                property bool openingZoomAnimation: true
                property bool darkenScreen: true
                property real clickthroughOpacity: 0.8
                property JsonObject floatingImage: JsonObject {
                    // Empty by default. The widget fetches whatever address is
                    // here as soon as it is built, and shipping one means the
                    // desktop reaches a stranger's server on its own account.
                    property string imageSource: ""
                    property real scale: 0.5
                }
            }

            property JsonObject overview: JsonObject {
                property bool enable: true
                property real scale: 0.18 // Relative to screen size
                property real rows: 2
                property real columns: 5
                property bool orderRightLeft: false
                property bool orderBottomUp: false
                property bool centerIcons: true
            }

            property JsonObject regionSelector: JsonObject {
                property JsonObject targetRegions: JsonObject {
                    property bool windows: true
                    property bool layers: false
                    property bool content: true
                    property bool showLabel: false
                    property real opacity: 0.3
                    property real contentRegionOpacity: 0.8
                    property int selectionPadding: 5
                }
                property JsonObject rect: JsonObject {
                    property bool showAimLines: true
                }
                property JsonObject circle: JsonObject {
                    property int strokeWidth: 6
                    property int padding: 10
                }
                property JsonObject annotation: JsonObject {
                    property bool useSatty: false
                }
            }

            property JsonObject resources: JsonObject {
                property int updateInterval: 3000
                property int historyLength: 60
            }

            property JsonObject tray: JsonObject {
                property bool monochromeIcons: true
                property bool showItemId: false
                property bool invertPinnedItems: true // Makes the below a whitelist for the tray and blacklist for the pinned area
                property list<var> pinnedItems: [ "Fcitx" ]
                property bool filterPassive: true
            }

            property JsonObject musicRecognition: JsonObject {
                property int timeout: 16
                property int interval: 4
            }

            property JsonObject search: JsonObject {
                property int nonAppResultDelay: 30 // This prevents lagging when typing
                property string engineBaseUrl: "https://www.google.com/search?q="
                property list<string> excludedSites: ["quora.com", "facebook.com"]
                property bool sloppy: false // Uses levenshtein distance based scoring instead of fuzzy sort. Very weird.
                property JsonObject prefix: JsonObject {
                    property bool showDefaultActionsWithoutPrefix: true
                    property string action: "/"
                    property string app: ">"
                    property string clipboard: ";"
                    property string emojis: ":"
                    property string math: "="
                    property string shellCommand: "$"
                    property string webSearch: "?"
                }
                property JsonObject imageSearch: JsonObject {
                    property string imageSearchEngineBaseUrl: "https://lens.google.com/uploadbyurl?url="
                    property bool useCircleSelection: false
                }
            }

            property JsonObject sidebar: JsonObject {
                property bool keepRightSidebarLoaded: true
                property JsonObject translator: JsonObject {
                    property bool enable: false
                    property int delay: 300 // Delay before sending request. Reduces (potential) rate limits and lag.
                }
                property JsonObject ai: JsonObject {
                    property bool textFadeIn: false
                }
                property JsonObject booru: JsonObject {
                    property bool allowNsfw: false
                    property string defaultProvider: "yandere"
                    property int limit: 20
                    property JsonObject zerochan: JsonObject {
                        property string username: "[unset]"
                    }
                    // Gelbooru answers 401 to every anonymous api call. Its account page
                    // hands the credentials out as one ready-made `&api_key=...&user_id=...`
                    // line, so that whole line is what gets kept and pasted around.
                    property JsonObject gelbooru: JsonObject {
                        property string credentials: ""
                    }
                }
                property JsonObject cornerOpen: JsonObject {
                    property bool enable: true
                    property bool bottom: false
                    property bool valueScroll: true
                    property bool clickless: false
                    property int cornerRegionWidth: 250
                    property int cornerRegionHeight: 5
                    property bool visualize: false
                    property bool clicklessCornerEnd: true
                    property int clicklessCornerVerticalOffset: 1
                }

                property JsonObject quickToggles: JsonObject {
                    property string style: "android" // Options: classic, android
                    property JsonObject android: JsonObject {
                        property int columns: 5
                        property list<var> toggles: [
                            { "size": 2, "type": "network" },
                            { "size": 2, "type": "bluetooth"  },
                            { "size": 1, "type": "idleInhibitor" },
                            { "size": 1, "type": "mic" },
                            { "size": 2, "type": "audio" },
                            { "size": 2, "type": "nightLight" }
                        ]
                    }
                }

                property JsonObject quickSliders: JsonObject {
                    property bool enable: false
                    property bool showMic: false
                    property bool showVolume: true
                    property bool showBrightness: true
                }
            }

            property JsonObject screenRecord: JsonObject {
                property string savePath: Directories.videos.replace("file://","") // strip "file://"
            }

            property JsonObject screenSnip: JsonObject {
                property string savePath: "" // only copy to clipboard when empty
            }

            property JsonObject sounds: JsonObject {
                property bool battery: false
                property bool pomodoro: false
                property string theme: "freedesktop"
            }

            property JsonObject time: JsonObject {
                // https://doc.qt.io/qt-6/qtime.html#toString
                property string format: "hh:mm"
                property string shortDateFormat: "dd/MM"
                property string dateWithYearFormat: "dd/MM/yyyy"
                property string dateFormat: "ddd, dd/MM"
                property JsonObject pomodoro: JsonObject {
                    property int breakTime: 300
                    property int cyclesBeforeLongBreak: 4
                    property int focus: 1500
                    property int longBreak: 900
                }
                property bool secondPrecision: false
            }

            property JsonObject updates: JsonObject {
                property bool enableCheck: true
                // Whether YukiUI's own repository is asked for new commits as
                // well, on the same schedule. That fetch goes to the repository's
                // remote, GitHub for a clone of it.
                property bool checkShell: true
                // Whether AUR packages are counted and upgraded as well. Counting
                // them asks the AUR with the names of those installed.
                property bool aur: true
                property int checkInterval: 120 // minutes
                property int adviseUpdateThreshold: 75 // packages
                property int stronglyAdviseUpdateThreshold: 200 // packages
            }
            
            property JsonObject wallpaperSelector: JsonObject {
                property bool useSystemFileDialog: false
            }
            
            property JsonObject windows: JsonObject {
                property bool showTitlebar: true // Client-side decoration for shell apps
                property bool centerTitle: true
            }

            property JsonObject hacks: JsonObject {
                property int arbitraryRaceConditionDelay: 20 // milliseconds
            }

            property JsonObject workSafety: JsonObject {
                property JsonObject enable: JsonObject {
                    property bool wallpaper: false
                    property bool clipboard: false
                }
                property JsonObject triggerCondition: JsonObject {
                    property list<string> networkNameKeywords: ["airport", "cafe", "college", "company", "eduroam", "free", "guest", "public", "school", "university"]
                    property list<string> fileKeywords: ["anime", "booru", "ecchi", "hentai", "yande.re", "konachan", "breast", "nipples", "pussy", "nsfw", "spoiler", "girl"]
                    property list<string> linkKeywords: ["hentai", "porn", "sukebei", "hitomi.la", "rule34", "gelbooru", "fanbox", "dlsite"]
                }
            }

            property JsonObject blueberry: JsonObject {
                // The panels that are slow to build, the launcher first, are built
                // ahead and only put away when closed, and the shell is held in
                // memory more firmly. Opening them is then immediate, after a game
                // too, at the cost of the memory they keep.
                property bool keepReady: true
                property JsonObject dock: JsonObject {
                    property string edge: "bottom" // "bottom", "top", "left" or "right"
                    // "attached" runs the whole edge and touches it, "floating" runs the
                    // whole edge but stands off it, "island" stands off it and is only
                    // as long as what it holds.
                    property string style: "attached"
                    property string alignment: "center" // Where the apps gather: "center" or "start"
                    // A sliver at the dock's far end that minimises everything on
                    // the workspace and brings it back, as on Windows.
                    property bool showDesktop: false
                    property bool launcherButton: true
                    // Counts and the call for attention applications put on their buttons.
                    property bool badges: true
                    property bool clockSeconds: false
                    property bool clockDate: true
                    // Out of the way until the pointer reaches its edge.
                    property bool autoHide: false
                    // Windows' "combine buttons and hide labels": "always" one icon per
                    // application, "whenFull" a labelled button per window until they
                    // no longer fit, "never" a labelled button per window.
                    property string combine: "always"
                    // Which windows the dock shows: "workspace" those on the
                    // workspace on screen, "all" every one.
                    property string windowsFrom: "workspace"
                    // "all" a dock on every screen, "main" on the main one only.
                    property string screens: "all"
                    // With a dock on every screen: "all" each shows every
                    // application, "own" each shows the windows on its screen.
                    property string appsOn: "all"
                    // How much of the dock's plate covers what is behind it, in
                    // per cent, and whether what shows through is blurred.
                    property int opacity: 95
                    property bool blur: false
                    // Tray icons in the order they were carried into, by id.
                    // Which of them the dock shows is the tray's own list.
                    property list<string> trayOrder: []
                }
                property JsonObject snap: JsonObject {
                    // Windows dragged to an edge or a corner take that part of the screen.
                    property bool enabled: true
                }
                property JsonObject switcher: JsonObject {
                    // Alt+Tab: "workspace" the windows of the workspace on
                    // screen, "all" every one.
                    property string windowsFrom: "workspace"
                }
                property JsonObject desktop: JsonObject {
                    property bool showIcons: true
                    property string iconSize: "medium" // "small", "medium" or "large"
                    property string sortBy: "name" // "name", "size", "type" or "date"
                }
                property JsonObject quickSettings: JsonObject {
                    // The tiles of quick settings in their order, by key: a tile of
                    // the environment's own, or a plugin's id. One whose service or
                    // plugin is not there is left out and keeps its place.
                    property list<string> tiles: ["wifi", "bluetooth", "nightLight", "doNotDisturb", "powerMode", "keepAwake", "gameMode", "easyEffects"]
                }
                // What swipes on a touchpad do, by how many fingers. Each mode is
                // "workspaces" (sideways between workspaces, up for search, down
                // for the desktop), "move" (the window under the fingers moves,
                // and a pinch makes it fullscreen), "none", or "custom", which
                // takes the three directions below. A direction's action is
                // "none", "workspace" (sideways only), "search", "showDesktop",
                // "notifications", "quickSettings" or "maximize".
                property JsonObject gestures: JsonObject {
                    property JsonObject three: JsonObject {
                        property string mode: "move"
                        property string sideways: "workspace"
                        property string up: "search"
                        property string down: "showDesktop"
                    }
                    property JsonObject four: JsonObject {
                        property string mode: "workspaces"
                        property string sideways: "workspace"
                        property string up: "none"
                        property string down: "none"
                    }
                }
            }

            property JsonObject waffles: JsonObject {
                // Some spots are kinda janky/awkward. Setting the following to
                // false will make (some) stuff also be like that for accuracy. 
                // Example: the right-click menu of the Start button
                property JsonObject tweaks: JsonObject {
                    property bool switchHandlePositionFix: true
                    property bool smootherMenuAnimations: true
                    property bool smootherSearchBar: true
                }
                property JsonObject startMenu: JsonObject {
                    // Two switches, the same two the reference offers, because what
                    // fills the recommended section is a list of what has been opened
                    // and that is not everyone's idea of something to put on screen.
                    property bool showRecentlyAdded: true
                    property bool showRecentFiles: true
                }
                property JsonObject bar: JsonObject {
                    property bool bottom: true
                    property bool leftAlignApps: false
                    property bool hideWhenFullscreen: true // Unmap bar under a fullscreen window so Hyprland can direct-scanout it (fixes VRR pacing)
                }
                property JsonObject actionCenter: JsonObject {
                    property list<string> toggles: [ "network", "bluetooth", "easyEffects", "powerProfile", "idleInhibitor", "nightLight", "darkMode", "antiFlashbang", "cloudflareWarp", "mic", "musicRecognition", "notifications", "onScreenKeyboard", "gameMode", "screenSnip", "colorPicker" ]
                }
                property JsonObject calendar: JsonObject {
                    property bool force2CharDayOfWeek: true
                }
                property JsonObject widgets: JsonObject {
                    property list<string> cards: ["weather", "calendar", "todo"]
                    // The board can run the height of the screen or stop at a height of
                    // its own, which is a matter of taste rather than of layout.
                    property bool fullHeight: false
                    property int height: 860
                    /// How big each card is, in cells, as "id:columnsXrows". A card with
                    /// no entry is one column wide and as tall as its contents need.
                    property list<string> sizes: []
                    /// Cards listed here take two columns instead of one. Superseded by
                    /// sizes, and read only for boards arranged before it existed.
                    property list<string> wideCards: []
                    /// Where each card sits, as "id:column,row". A card with no entry is
                    /// given the first free spot. Empty cells between cards are allowed --
                    /// a card stays where it was put.
                    property list<string> placements: []
                    // The board of the thing this copies opens on its own cards and keeps
                    // the story feed folded away. Ours has nowhere to fetch stories from
                    // until feeds are named here, so it stays off and silent until then.
                    property JsonObject feed: JsonObject {
                        property bool enable: false
                        property list<string> sources: []
                        property int refreshInterval: 30 // minutes
                        property int maxArticles: 40
                    }
                }
            }
        }
    }
}
