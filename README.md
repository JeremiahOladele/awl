# awl

A desktop for [Hyprland](https://hypr.land), made with [Quickshell](https://quickshell.org): a dock,
a start menu, side and top panels, lock and login screens, and its own apps (Files Plus, Settings,
Config, Terminal, Notes, Clipper, Task Manager, the Installer, Flare and more). It's free and runs
on your own computer: no feature needs a paid account or an API key.

A tour of the basics starts the first time you log in. Take it again from Settings › About this
PC › Tutorial mode.

## Install (Arch, CachyOS and other Arch-based systems)

```sh
git clone https://github.com/JeremiahOladele/awl.git
cd awl/packaging/arch
makepkg -si
```

Then log out and choose **awl** on the login screen. **awl (safe mode)** is there too, in case
something goes wrong: a plain bar, a terminal and awl's crash logs.

Optional extras (the Installer and Settings also offer them when you reach a feature that needs one):

| For | Install |
| --- | --- |
| awl's own login screen | `greetd`, then `sudo /usr/share/awl/greeter/install.sh` and `sudo /usr/share/awl/greeter/switch.sh awl` |
| Fingerprint unlock | `fprintd` |
| Clipper (screen recording) | `gpu-screen-recorder` |
| Wallpaper Engine scenes | `linux-wallpaperengine-git` (AUR) |
| Lex, the voice assistant, and dictation | `python-vosk`, `whisper-cpp` |
| The clean mic and Audio Labs | `swh-plugins`, `noise-suppression-for-voice` |

## Changing awl

Copy it to `~/.config/quickshell/awl` and edit it there: your copy is used instead of the installed
one, and changes show as soon as you save. To use your own Hyprland settings, copy
`/usr/share/awl/hypr/hyprland.lua` to `~/.config/awl/hyprland.lua`.
