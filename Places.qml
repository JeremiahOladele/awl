pragma Singleton
import Quickshell
import QtQuick

// Every place in awl's settings, with the words people may look for it by: the Settings app's pages
// and cards, Config's tabs, and the top-right panel's Vault and Mail. The start menu's search finds
// them ("default apps" → Settings › Default apps), and so does the Settings app's own search box
// (SettingsView.qml). Only words and matching here: opening one is StartMenu.qml's openPlace.
Singleton {
	id: root

	// The Settings app's pages, in its order (SettingsView.qml), with words for the page as a whole
	readonly property var pages: [
		{ id: "network", name: "Network", icon: "wifi", words: "wifi wi-fi internet network ethernet hotspot vpn connection" },
		{ id: "bluetooth", name: "Bluetooth", icon: "bluetooth", words: "bluetooth pair devices headphones wireless" },
		{ id: "display", name: "Display", icon: "screen", words: "display screen monitor resolution night light projector" },
		{ id: "sound", name: "Sound", icon: "speaker", words: "sound audio volume speakers headphones microphone mic" },
		{ id: "printers", name: "Printers", icon: "file", words: "printer printers print printing" },
		{ id: "power", name: "Power", icon: "battery", words: "power battery sleep lid power button energy" },
		{ id: "keyboard", name: "Keyboard and touchpad", icon: "edit", words: "keyboard touchpad trackpad mouse layout typing scroll" },
		{ id: "time", name: "Date and time", icon: "globe", words: "date time clock timezone time zone" },
		{ id: "storage", name: "Storage", icon: "disk", words: "storage disk disks space drives usb free" },
		{ id: "accounts", name: "Accounts", icon: "key", words: "accounts account sign in login microsoft github google" },
		{ id: "apps", name: "Default apps", icon: "grid", words: "default apps applications open with" },
		{ id: "about", name: "About this PC", icon: "info", words: "about this pc computer system specs specifications version" }
	]
	function pageIndex(id: string): int { return pages.findIndex(p => p.id === id); }

	// One line per setting in the Settings app: the card's title, on which page, and its words
	readonly property var settings: [
		{ page: "network", title: "Wi-Fi", words: "wifi wireless internet on off network" },
		{ page: "network", title: "Networks", words: "connect join password ssid scan nearby" },
		{ page: "network", title: "Connected to", words: "ip address gateway dns mac disconnect details" },
		{ page: "network", title: "Saved networks", words: "forget known remembered" },
		{ page: "network", title: "Hotspot", words: "share internet tether access point phone" },
		{ page: "network", title: "Name and password", words: "hotspot ssid password band 5 ghz 2.4" },
		{ page: "network", title: "Connected devices", words: "hotspot clients phones" },
		{ page: "network", title: "VPN", words: "vpn wireguard openvpn private network tunnel work connect" },
		{ page: "bluetooth", title: "Bluetooth", words: "pair headphones speaker mouse keyboard controller devices wireless" },
		{ page: "display", title: "Night light", words: "night light blue light filter warm orange eyes evening sleep redshift sunset" },
		{ page: "display", title: "Night light warmth", words: "night light warmth temperature kelvin orange" },
		{ page: "display", title: "Screens", words: "monitor display resolution refresh rate hz scale size rotate rotation" },
		{ page: "display", title: "Project", words: "projection second screen duplicate mirror extend only external monitor projector" },
		{ page: "display", title: "Cast to a wireless display", words: "screencast miracast wireless tv chromecast project" },
		{ page: "display", title: "Screen sharing", words: "share screen record obs discord meet zoom portal" },
		{ page: "sound", title: "Output", words: "sound speakers headphones volume loud quiet audio device" },
		{ page: "sound", title: "Input", words: "microphone mic recording volume audio device" },
		{ page: "sound", title: "Wallpaper sound", words: "volume wallpaper engine" },
		{ page: "sound", title: "When sounds overlap", words: "ducking duck overlap lower quieter priority focus music video call volume mixer" },
		{ page: "printers", title: "Printers", words: "printer print cups ink paper" },
		{ page: "printers", title: "Printing now", words: "print queue job stuck cancel" },
		{ page: "printers", title: "Add a printer", words: "printer add network wifi usb ipp" },
		{ page: "power", title: "Battery", words: "charge percent health cycles time left charging" },
		{ page: "power", title: "Power mode", words: "power saver balanced performance profile battery saver fast" },
		{ page: "power", title: "Screen off when plugged in", words: "display timeout idle charging screen off" },
		{ page: "power", title: "Screen off on battery", words: "display timeout idle screen off" },
		{ page: "power", title: "Sleep when plugged in", words: "suspend idle charging don't sleep never" },
		{ page: "power", title: "Sleep on battery", words: "suspend idle timeout" },
		{ page: "power", title: "Closing the lid", words: "lid close laptop sleep lock screen" },
		{ page: "power", title: "Power button", words: "shut down off sleep menu press" },
		{ page: "power", title: "Sleep when the battery is nearly empty", words: "low battery critical suspend" },
		{ page: "keyboard", title: "Keyboard layout", words: "language typing qwerty azerty layout switch" },
		{ page: "keyboard", title: "Repeat delay", words: "key repeat hold keyboard" },
		{ page: "keyboard", title: "Pointer speed", words: "mouse touchpad cursor sensitivity speed acceleration" },
		{ page: "keyboard", title: "Touchpad scroll speed", words: "touchpad trackpad scroll scrolling speed slow fast two fingers" },
		{ page: "keyboard", title: "Mouse scroll speed", words: "mouse wheel scroll scrolling speed slow fast" },
		{ page: "keyboard", title: "Tap to click", words: "touchpad trackpad tap click" },
		{ page: "keyboard", title: "Natural scrolling on the touchpad", words: "touchpad trackpad scroll direction reverse" },
		{ page: "keyboard", title: "Touchpad off while typing", words: "palm touchpad typing disable" },
		{ page: "time", title: "Time zone", words: "timezone city region clock" },
		{ page: "time", title: "24-hour clock", words: "time format 12 hour am pm military" },
		{ page: "time", title: "Set the time automatically", words: "ntp internet clock sync date" },
		{ page: "storage", title: "Disks", words: "storage space free used drive ssd" },
		{ page: "storage", title: "Drives", words: "usb stick flash drive sd card external disk eject mount plug" },
		{ page: "storage", title: "Open drives when they're plugged in", words: "usb automount auto mount drive card" },
		{ page: "storage", title: "What takes up space", words: "storage documents downloads pictures videos music games cache" },
		{ page: "storage", title: "Apps", words: "uninstall delete remove app size storage" },
		{ page: "accounts", title: "Accounts", words: "account sign in login log in microsoft github google gmail fingerprint finger" },
		{ page: "accounts", title: "Sign-in codes from Gmail", words: "email code verification two factor 2fa otp gmail app password imap" },
		{ page: "accounts", title: "Flare as your browser", words: "default browser flare web links" },
		{ page: "apps", title: "Web browser", words: "default browser web links internet open with" },
		{ page: "apps", title: "Email", words: "default mail email mailto client open with" },
		{ page: "apps", title: "Folders", words: "default file manager folders explorer open with" },
		{ page: "apps", title: "Music", words: "default music audio player songs open with" },
		{ page: "apps", title: "Videos", words: "default video player movies open with" },
		{ page: "apps", title: "Pictures", words: "default image viewer photos pictures open with" },
		{ page: "apps", title: "Text files", words: "default text editor notes markdown open with" },
		{ page: "apps", title: "PDFs", words: "default pdf reader viewer documents open with" },
		{ page: "apps", title: "Office documents", words: "default word excel powerpoint libreoffice docx office open with" },
		{ page: "about", title: "This PC", words: "about computer name rename hostname model" },
		{ page: "about", title: "Inside", words: "cpu processor memory ram gpu graphics specs" },
		{ page: "about", title: "awl updates", words: "update updates upgrade new version check for updates latest awl github automatic startup login notification" },
		{ page: "about", title: "Tutorial mode", words: "tutorial tour guide help how to basics learn first start beginner walkthrough" },
		{ page: "about", title: "Firmware", words: "firmware bios uefi fwupd lvfs update updates device version" },
		{ page: "about", title: "Software", words: "system os version kernel hyprland quickshell uptime" },
		{ page: "about", title: "Reset awl", words: "reset factory restore start over default settings undo authenticator recovery code" }
	]

	// Config's tabs (ConfigView.qml): awl's own look and behaviour
	readonly property var configTabs: [
		{ tab: "Appearance", icon: "drop", words: "look glass colour color theme style transparency blur size scale rounded corners border dock wallpaper" },
		{ tab: "Motion", icon: "motion", names: "animations", words: "animation animations speed motion fast slow reduce" },
		{ tab: "Hotkeys", icon: "keys", names: "shortcuts keyboard shortcuts", words: "hotkeys keyboard shortcuts keys binds bindings super key" },
		{ tab: "Clipper", icon: "record", names: "screen recording recorder", words: "clipper screen recording record recorder clip clips replay save last screenshot camera" },
		{ tab: "Island", icon: "music", words: "island dynamic island notch media now playing notifications" },
		{ tab: "Lyrics", icon: "lyrics", words: "lyrics song words karaoke desktop" },
		{ tab: "Lock", icon: "lock", names: "lock screen", words: "lock screen lockscreen password fingerprint idle screen off sleep dim" },
		{ tab: "Voice", icon: "mic", names: "lex voice assistant", words: "voice lex assistant wake word speech commands brain clean mic noise spoken replies" },
		{ tab: "Gaming", icon: "gamepad", names: "gaming mode game mode", words: "gaming game mode games play performance fps focus edges notifications rest power" }
	]

	// The top-right panel's tabs (PocketPanel.qml)
	readonly property var pocket: [
		{ tab: 0, title: "Vault", icon: "lock", names: "passwords password manager", words: "vault passwords password manager pins pin recovery codes logins keys secrets" },
		{ tab: 1, title: "Mail", icon: "mail", names: "email inbox gmail", words: "mail email inbox gmail messages" }
	]

	// Little words that say nothing about the place ("open the default apps settings")
	readonly property var filler: ["open", "show", "go", "to", "the", "a", "an", "my", "me", "settings", "setting", "set", "change",
		"how", "do", "i", "where", "is", "can", "page", "options", "option", "turn", "on", "off", "for", "of", "in", "please",
		"find", "awl", "up", "edit", "adjust", "manage", "config", "configure", "with", "and"]

	function split(text: string): var {
		return text.toLowerCase().replace(/[^a-z0-9.+' -]/g, " ").split(/[\s-]+/).filter(w => w);
	}
	// a word typed fits a word of the place's when it starts it ("app" → "apps"), or is its plural
	function fits(part: string, words: var): bool {
		const bare = part.length > 3 && part.endsWith("s") ? part.slice(0, -1) : part;
		return words.some(w => w.startsWith(part) || w.startsWith(bare));
	}
	// 0 when a word typed isn't among the place's; more for words in its name (or what it's also
	// called, `names`), the most for its name just as it's written. `bonus` only for a place that fits.
	function score(parts: var, title: string, rest: string, names: string, bonus: real): real {
		const named = split(title), also = split(names ?? ""), all = named.concat(also, split(rest));
		if (!parts.every(p => fits(p, all))) return 0;
		let s = 1 + bonus;
		for (const p of parts) if (fits(p, named) || fits(p, also)) s += 3;
		const said = parts.join(" ");
		if (said === named.join(" ") || (names ?? "").split(/\s{2,}|,/).concat([names ?? ""]).some(n => n && said === split(n).join(" "))) s += 10;
		else if (named.join(" ").startsWith(said)) s += 5;
		return s;
	}

	// The best few places for what was typed: { kind: "settings" | "config" | "pocket", title, place,
	// icon, page (settings id) / tab (config name or pocket number), card (a Settings card's title, or "") }
	function match(text: string, most: int): var {
		const typed = split(text);
		const parts = typed.filter(w => !filler.includes(w));
		if (!parts.length || text.trim().length < 3) return [];
		const found = [];
		for (const p of pages)
			found.push({ kind: "settings", title: p.name, place: "Settings", icon: p.icon, page: p.id, card: "", score: score(parts, p.name, p.words, "", 2) });
		for (const s of settings) {
			const pg = pages[pageIndex(s.page)];
			found.push({ kind: "settings", title: s.title, place: "Settings › " + pg.name, icon: pg.icon, page: s.page, card: s.title, score: score(parts, s.title, s.words + " " + pg.name, "", 0) });
		}
		for (const c of configTabs)
			found.push({ kind: "config", title: c.tab, place: "Config", icon: c.icon, tab: c.tab, card: "", score: score(parts, c.tab, c.words, c.names, 1) });
		for (const k of pocket)
			found.push({ kind: "pocket", title: k.title, place: "Top-right panel", icon: k.icon, tab: k.tab, card: "", score: score(parts, k.title, k.words, k.names, 1) });
		return found.filter(f => f.score > 0)
			.sort((a, b) => b.score - a.score)
			.filter((f, i, all) => all.findIndex(g => g.title === f.title && g.place === f.place) === i)
			.slice(0, most);
	}
}
