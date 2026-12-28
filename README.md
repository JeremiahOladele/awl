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

Flare, Files Plus, Clipper, Audio Labs, Lex and the rest come with it, along with the programs they
need. Lex and dictation download their speech model the first time you turn them on. Optional extras:

| For | Install |
| --- | --- |
| awl's own login screen | `greetd`, then `sudo /usr/share/awl/greeter/install.sh` and `sudo /usr/share/awl/greeter/switch.sh awl` |
| Fingerprint unlock | `fprintd` |
| Wallpaper Engine scenes | `linux-wallpaperengine-git` (AUR) |

## Changing awl

Copy it to `~/.config/quickshell/awl` and edit it there: your copy is used instead of the installed
one, and changes show as soon as you save. To use your own Hyprland settings, copy
`/usr/share/awl/hypr/hyprland.lua` to `~/.config/awl/hyprland.lua`.

## License

awl is free software: you can share it and change it under the terms of the GNU General Public
License, version 3 or (at your option) any later version. See [LICENSE](LICENSE).

The dino game (`DinoGame.js` and the pictures in `dino/`) comes from Chromium and stays under
Chromium's BSD license: see [dino/LICENSE](dino/LICENSE).
