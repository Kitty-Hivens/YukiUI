-- Compositor rules of Blueberry.

-- Qt programs pick files through the portal, the shell's own picker, as
-- everything else here does. The KDE platform theme's own dialog was kept for
-- them at first, and turned out the worse of the two in use. The theme reads
-- this once, as a program starts. Listed for uwsm to hand on to the user's
-- services, where programs started from the shell take their environment
-- from: as the session starts, and again when the shell switches to here.
hl.env("PLASMA_INTEGRATION_USE_PORTAL", "1")
hl.env("UWSM_FINALIZE_VARNAMES", "PLASMA_INTEGRATION_USE_PORTAL")

-- A desktop of overlapping windows, not a tiling one: from core/compositor/floating.lua.
YUKI_FLOATING_DESKTOP()

-- Focus by click, as on Windows. The pointer still reaches what it is over,
-- scrolling included, but only a click moves the keyboard. With focus
-- following the pointer, the window a person meant was lost on the way to the
-- dock: crossing another window took focus to it, so a click on the first
-- window's button brought it up again instead of minimising it.
hl.config({ input = { follow_mouse = 2 } })

-- Blur behind the dock, as its settings ask. The shell calls this as it
-- starts, whenever the setting changes and after every reload, which builds
-- the rules anew. A pixel at or below the given opacity is not blurred, which
-- keeps the shadow round a floating dock clear of it, and what is behind the
-- dock is blurred as it is, windows included, rather than the wallpaper alone.
-- A reload builds every rule anew, so one kept from before it is gone.
YUKI_DOCK_BLUR_RULE = nil
function YUKI_SET_DOCK_BLUR(enabled, ignoreAlpha)
    if YUKI_DOCK_BLUR_RULE then
        YUKI_DOCK_BLUR_RULE:set_enabled(false)
        YUKI_DOCK_BLUR_RULE = nil
    end
    if enabled then
        YUKI_DOCK_BLUR_RULE = hl.layer_rule({ match = { namespace = "^(quickshell:dock)$" }, blur = true, ignore_alpha = ignoreAlpha, xray = false })
    end
end
-- Nothing is blurred behind the flyouts that open from the dock, quick
-- settings, notifications and menus among them. The shared rules blur the
-- popups of every shell layer. These flyouts are opaque, so that blur only
-- showed while one faded in or out, as a smeared wash through the panel.
hl.layer_rule({ match = { namespace = "^(quickshell:dock)$" }, blur_popups = false })

-- The welcome, opened by the shell on the first start, again by hand.
hl.bind("SHIFT + SUPER + ALT + Slash", hl.dsp.exec_cmd("qs -p $HOME/.config/quickshell/$qsConfig/blueberryWelcome.qml"))

-- Print Screen opens the snipping tool, as on Windows 11, rather than putting
-- the whole screen on the clipboard. Win+Shift+S and Win+Shift+R open it too,
-- for a picture and for a video, through the shell's shortcuts the shared
-- binds already name. Ctrl+Print Screen still saves the whole screen.
hl.unbind("Print")
hl.bind("Print", hl.dsp.global("quickshell:snipOpen"), { description = "Utilities: Snipping tool" })
-- The frozen screens come up as they are, at once, as on Windows. Faded and
-- grown in as any other layer, the screen seemed to jump.
hl.layer_rule({ match = { namespace = "^(quickshell:snip)$" }, no_anim = true })
-- The list of keys comes in by itself too.
hl.layer_rule({ match = { namespace = "^(quickshell:shortcuts)$" }, no_anim = true })
-- So does the launcher, out of the dock. Kept ready, its layer stays mapped as
-- a point in the corner of the screen while closed and takes the whole screen
-- as it opens, and the compositor grew it out of that corner, the panel
-- drawn small near the middle of the screen first.
hl.layer_rule({ match = { namespace = "^(quickshell:launcher)$" }, no_anim = true })
-- The game bar fades in by itself, the bar and its widgets in place, as on
-- Windows, rather than growing in as one layer. The game is blurred behind its
-- glass and only dimmed around it: the glass is more opaque than the
-- threshold, the dimming with a shadow over it is less.
hl.layer_rule({ match = { namespace = "^(quickshell:gamebar)$" }, no_anim = true, blur = true, ignore_alpha = 0.6, xray = false })

-- Alt+Tab, drawn by the shell. Letting go of Alt is what picks the window, and
-- a key pressed before the switcher took the keyboard is not released to it,
-- so letting go of Alt is bound. Non-consuming: a bind on the release of a key
-- otherwise swallows the key's press as well, and Alt stopped reaching
-- applications at all. Transparent: Hyprland lets the release of a key fire
-- only if no other key was pressed meanwhile, Tab say, and spares transparent
-- binds from that, and without it the switcher waited for good. Both were
-- measured on the test bench, not taken from the source alone. Every release
-- of Alt reaches the shell, which does nothing with it unless a switch is
-- under way.
hl.bind("ALT + Tab", hl.dsp.global("quickshell:altTabNext"), { description = "Shell: Switch windows" })
hl.bind("ALT + SHIFT + Tab", hl.dsp.global("quickshell:altTabPrevious"))
for _, key in ipairs({ "ALT_L", "ALT_R" }) do
    hl.bind(key, hl.dsp.global("quickshell:altTabCommit"), { ignore_mods = true, release = true, non_consuming = true, transparent = true })
end
-- A bind on the release of a modifier does not fire while another key is down,
-- and a hand lets go of Alt with Tab still pressed as often as not: the switcher
-- then stayed up until Alt was next tapped. The key event comes whatever else is
-- held. The bind stays for an Alt moved to another key, which the codes of the
-- two Alt keys here do not know of.
local ALT_KEYCODES = { [64] = true, [108] = true }
hl.on("input.keyboard.key", function(keycode, _, state)
    if state == 0 and ALT_KEYCODES[keycode] then
        hl.dispatch(hl.dsp.global("quickshell:altTabCommit"))
    end
end)

-- Touchpad gestures, as the settings have them. The shell writes them down,
-- one a line: fingers, direction and action, tab between, and reloads, since a
-- gesture once made cannot be taken back otherwise. Plain lines, as for the
-- places of windows, and only the actions named here are acted on. Before the
-- shell has written any, three fingers move the window under them and a pinch
-- makes it fullscreen, and four switch workspaces sideways.
-- Found by XDG_STATE_HOME, as the shell writes it: the test bench gives the
-- compositor and its shells a state folder of their own and leaves HOME the
-- person's.
local stateHome = os.getenv("XDG_STATE_HOME")
if not stateHome or stateHome == "" then
    stateHome = HOME .. "/.local/state"
end
local gesturesPath = stateHome .. "/yuki/gestures"

local GESTURE_DIRECTIONS = { swipe = true, horizontal = true, up = true, down = true, pinch = true }
-- Hyprland's own, and those the shell answers as global shortcuts.
local GESTURE_BUILTINS = { workspace = true, move = true, fullscreen = true }
local GESTURE_GLOBALS = {
    search = "searchToggle",
    showDesktop = "showDesktop",
    notifications = "dockNotifications",
    quickSettings = "dockQuickSettings",
    maximize = "maximizeToggle",
}

local function gestureAction(name)
    if GESTURE_BUILTINS[name] then
        return name
    end
    local global = GESTURE_GLOBALS[name]
    if global then
        return function()
            hl.dispatch(hl.dsp.global("quickshell:" .. global))
        end
    end
    return nil
end

local function readGestures()
    local file = io.open(gesturesPath, "r")
    if not file then
        return { { 3, "swipe", "move" }, { 3, "pinch", "fullscreen" }, { 4, "horizontal", "workspace" } }
    end
    local found = {}
    for line in file:lines() do
        local fingers, direction, action = line:match("^(%d)\t(%a+)\t(%a+)$")
        fingers = tonumber(fingers)
        if fingers and fingers >= 3 and fingers <= 5 and GESTURE_DIRECTIONS[direction] then
            found[#found + 1] = { fingers, direction, action }
        end
    end
    file:close()
    return found
end

for _, g in ipairs(readGestures()) do
    local action = gestureAction(g[3])
    if action then
        hl.gesture({ fingers = g[1], direction = g[2], action = action })
    end
end

-- The blur behind the dock as the shell last asked for it, built as the rules
-- load. Left to the shell alone, a reload left the dock unblurred until the
-- shell heard of it and asked again, and the blur blinked on every reload.
-- One line: 1 or 0, a tab, the opacity at or below which nothing is blurred.
do
    local file = io.open(stateHome .. "/yuki/dock-blur", "r")
    if file then
        local enabled, threshold = (file:read("*l") or ""):match("^([01])\t([%d.]+)$")
        file:close()
        if enabled then
            YUKI_SET_DOCK_BLUR(enabled == "1", tonumber(threshold))
        end
    end
end
