-- awl's safe login: Hyprland with none of awl. Chosen on the login screen as "Hyprland (awl safe
-- mode)" (awl-safe.desktop). It doesn't read ~/.config/hypr/hyprland.lua or start the awl shell,
-- plugins or watchers, so whatever broke there can't break this. It shows awl's safe shell (a plain
-- bar with a terminal and the crash logs); if that isn't there, a terminal opens.
--
-- Installed where the login screen can find it (install.sh): /usr/local/share/awl/hyprland-safe.lua
--
-- Keys:  Super+Enter or Super+Q  terminal          Super+C  close the window
--        Super+F  full screen    Super+V  float    Super+M  log out
--        Super+arrows  focus     Super+1…9  workspace  (Super+Shift+1…9: move the window there)
--        Super+drag  move a window, Super+right-drag  resize it

local home = os.getenv("HOME") or ""
local terminal = "alacritty"
-- awl's safe bar: from your own copy of awl (~/.config/quickshell/awl) if there is one, or the one
-- installed for everyone
local safeShell = home .. "/.config/quickshell/awl/safe/shell.qml"
for _, d in ipairs({ os.getenv("AWL_DIR") or "", (os.getenv("XDG_CONFIG_HOME") or (home .. "/.config")) .. "/quickshell/awl",
                     "/etc/xdg/quickshell/awl", "/usr/share/awl" }) do
    local f = d ~= "" and io.open(d .. "/safe/shell.qml", "r")
    if f then f:close(); safeShell = d .. "/safe/shell.qml"; break end
end

hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("AWL_SAFE_WHY", "login")

hl.config({
    general = { gaps_in = 4, gaps_out = 8, border_size = 2, layout = "dwindle",
        col = { active_border = "rgba(ff8a9aee)", inactive_border = "rgba(595959aa)" } },
    decoration = { rounding = 8 },
    misc = { disable_hyprland_logo = true, force_default_wallpaper = 0 },
    input = { kb_layout = "us", follow_mouse = 1 },
})

hl.on("hyprland.start", function ()
    hl.exec_cmd("/usr/lib/pam_kwallet_init") -- the keyring opens with the login, as in the usual login
    local f = io.open(safeShell, "r")
    if f then
        f:close()
        hl.exec_cmd("qs -p " .. safeShell)
    else
        hl.exec_cmd(terminal)
    end
end)

local mod = "SUPER"
hl.bind(mod .. " + Return", hl.dsp.exec_cmd(terminal))
hl.bind(mod .. " + Q", hl.dsp.exec_cmd(terminal))
hl.bind(mod .. " + C", hl.dsp.window.close())
hl.bind(mod .. " + F", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }))
hl.bind(mod .. " + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mod .. " + M", hl.dsp.exit())
hl.bind(mod .. " + left", hl.dsp.focus({ direction = "left" }))
hl.bind(mod .. " + right", hl.dsp.focus({ direction = "right" }))
hl.bind(mod .. " + up", hl.dsp.focus({ direction = "up" }))
hl.bind(mod .. " + down", hl.dsp.focus({ direction = "down" }))
for i = 1, 9 do
    hl.bind(mod .. " + " .. i, hl.dsp.focus({ workspace = i }))
    hl.bind(mod .. " + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))
end
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"), { locked = true, repeating = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
