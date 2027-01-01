# awl

A desktop for [Hyprland](https://hypr.land), made with [Quickshell](https://quickshell.org): a dock,
a start menu, side and top panels, lock and login screens, and its own apps (Files Plus, Settings,
Config, Terminal, Notes, Clipper, Task Manager, the Installer, Flare and more). It's free and runs
on your own computer: no feature needs a paid account or an API key.

A tour of the basics starts the first time you log in. Take it again from Settings › About this
PC › Tutorial mode.

There are three ways to get it:

| | For | Takes |
| --- | --- | --- |
| [As dotfiles](#as-dotfiles) | trying awl next to the setup you have | about 1.7 GB on a bare Hyprland, less if you have some of the programs; about 0.9 GB with `--light` |
| [As a package](#as-a-package) | an Arch-based system where awl is the desktop for everyone | the same |
| [The awl image](https://github.com/JeremiahOladele/awl/releases) | a computer of its own, or [a virtual machine](VIRTUAL-MACHINE.md) (steps for Windows) | a whole system |

## As dotfiles

For Arch and systems based on it (CachyOS, EndeavourOS, Manjaro...), with Hyprland 0.57 or newer. All of
awl's apps come with it, Flare included.

**1. Bring your system up to date**, so the programs awl needs fit the ones you have:

```sh
sudo pacman -Syu --needed git
```

**2. Get awl.** It has to be in this folder:

```sh
git clone --depth 1 https://github.com/JeremiahOladele/awl.git ~/.config/quickshell/awl
```

**3. Install it.** It says what it will do and asks first; pacman shows how much space the programs take
before you say yes.

```sh
~/.config/quickshell/awl/install.sh
```

Short on space? `install.sh --light` leaves out the biggest programs, and with them Flare (and the Media
tab's YouTube Music and Spotify), Google answers in the start menu, Lex, dictation, Files Plus' picture
search and Audio Labs' voice previews. The rest of awl is the same. `install.sh --full` adds them later.

**4. Log out, and choose "awl" on the login screen.** A tour of the basics starts by itself. No login
screen? Run `~/.local/bin/awl-session` from a text console.

Your own Hyprland setup isn't touched: choose it on the login screen to go back to it.

| To | Do |
| --- | --- |
| Update awl | Settings › About this PC, or `~/.config/quickshell/awl/install.sh update` |
| Change awl | edit the files in `~/.config/quickshell/awl`: changes show as soon as you save |
| Use your own Hyprland settings with awl | copy `~/.config/quickshell/awl/hypr/hyprland.lua` to `~/.config/awl/hyprland.lua` and change that |
| Remove awl | `~/.config/quickshell/awl/install.sh uninstall`, then delete `~/.config/quickshell/awl` |

If something's wrong:

- **Two bars, or two sets of notifications:** your other setup starts them as services, in every login.
  `systemctl --user list-units --type=service` shows them (waybar, mako, dunst, swaync...);
  `systemctl --user disable --now NAME` stops one, and `enable --now` brings it back.
- **awl doesn't start:** choose "awl (safe mode)" on the login screen. It shows awl's crash logs.
- **pacman can't download something:** do step 1 again, then step 3.

## As a package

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
| Airlock: opens links you don't trust in a throwaway mini OS (needs a kernel with virtiofs built in, such as CachyOS's) | `qemu-system-x86`, `virtiofsd`, `bubblewrap`, `socat` and `python-pyqt6-webengine` |
| awl's own login screen | `greetd`, then `sudo /usr/share/awl/greeter/install.sh` and `sudo /usr/share/awl/greeter/switch.sh awl` |
| Fingerprint unlock | `fprintd` |
| Wallpaper Engine scenes | `linux-wallpaperengine-git` (AUR) |

## Changing awl

With the package, copy `/usr/share/awl` to `~/.config/quickshell/awl` and edit it there: your copy is used instead of the installed
one, and changes show as soon as you save. To use your own Hyprland settings, copy
`/usr/share/awl/hypr/hyprland.lua` to `~/.config/awl/hyprland.lua`.

## License

awl is free software: you can share it and change it under the terms of the GNU General Public
License, version 3 or (at your option) any later version. See [LICENSE](LICENSE).

The dino game (`DinoGame.js` and the pictures in `dino/`) comes from Chromium and stays under
Chromium's BSD license: see [dino/LICENSE](dino/LICENSE).
