-- The Hyprland the login screen runs in (run.sh starts it as the "greeter" user). It shows only
-- awl's login screen (shell.qml) and ends when that quits: after a login, greetd then starts the
-- session picked. No keys open anything: a login screen mustn't hand out a terminal.
-- Installed by install.sh to /usr/local/share/awl/greeter/.

local here = "/usr/local/share/awl/greeter/"
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.config({
    -- started straight, not through start-hyprland, on purpose: after a crash start-hyprland would
    -- restart it in Hyprland's own safe mode, in place of run.sh's fallback to the text login
    misc = { disable_hyprland_logo = true, disable_splash_rendering = true, force_default_wallpaper = 0,
             disable_watchdog_warning = true },
    input = { kb_layout = "LAYOUT", follow_mouse = 1, touchpad = { tap_to_click = true } },
    cursor = { sync_gsettings_theme = false },
    animations = { enabled = false },
})
hl.on("hyprland.start", function ()
    -- when the login screen quits (logged in, or it failed), this Hyprland ends too
    hl.exec_cmd("sh -c 'qs -p " .. here .. "shell.qml; hyprctl eval \"hl.dispatch(hl.dsp.exit())\"'")
end)
