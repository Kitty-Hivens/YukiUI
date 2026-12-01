local home_dir = os.getenv("HOME")

-- Wayland
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")

-- Applications
-- This file runs again on every reload, in a compositor whose environment
-- already holds what the previous run set. Prepended unconditionally, the list
-- grew by these four directories each time, and everything started afterwards
-- inherited it: the shell walked every copy on each desktop entry rescan.
local data_dirs = {}
local seen = {}
local function add_data_dir(dir)
    if dir ~= "" and not seen[dir] then
        seen[dir] = true
        table.insert(data_dirs, dir)
    end
end
for _, dir in ipairs({ home_dir .. "/.local/share/flatpak/exports/share", "/var/lib/flatpak/exports/share", "/usr/local/share", "/usr/share" }) do
    add_data_dir(dir)
end
for dir in string.gmatch(os.getenv("XDG_DATA_DIRS") or "", "[^:]+") do
    add_data_dir(dir)
end
hl.env("XDG_DATA_DIRS", table.concat(data_dirs, ":"))

-- Themes
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_QPA_PLATFORMTHEME", "kde")
hl.env("XDG_MENU_PREFIX", "plasma-")

-- Virtual environment
hl.env("YUKI_VIRTUAL_ENV", home_dir .. "/.local/state/quickshell/.venv")
