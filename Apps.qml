pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

// Installed applications, plus which ones are pinned and favorites, and how much each is used.
// App search with nothing typed (match("")): pinned, then favorites, then the apps used most and
// most lately, then everything else from A to Z.
Singleton {
	id: root
	// On awl's live image "Install awl" is pinned first, so it is the first thing people see
	readonly property bool live: all.some(e => e.id === "awl-install")
	readonly property var pinned: live && !adapter.pinned.includes("awl-install") ? ["awl-install"].concat(adapter.pinned) : adapter.pinned
	readonly property var favorites: adapter.favorites
	// The last 7 apps opened, newest first (app ids, kept between logins)
	readonly property var recent: adapter.recent

	readonly property var all: Array.from(DesktopEntries.applications.values)
		.filter(e => !e.noDisplay && e.name)
		.sort((a, b) => a.name.localeCompare(b.name))

	// The app behind a desktop file id or a window's app id, or null
	// A window's name when no app shortcut matches it. Most ids are org.kde.dolphin: the last part.
	// Others are a title with a version (Minecraft's window is "Minecraft* 1.21.1"): the words before
	// the version, not the "1" after the last dot.
	function nameOf(id: string): string {
		const s = String(id ?? "").trim();
		if (/^[\w-]+(\.[\w-]+)+$/.test(s)) return s.split(".").pop();
		const words = [];
		for (const w of s.split(/\s+/).map(w => w.replace(/[^A-Za-z0-9\u00C0-\uFFFF._-]/g, ""))) {
			if (/^v?\d[\d.]*$/.test(w) && words.length) break; // the version: the name is before it
			if (w) words.push(w);
		}
		return words.join(" ") || s;
	}
	function find(id: string): var {
		DesktopEntries.applications.values; // look again once the app list has loaded
		const game = id.match(/^steam_app_(\d+)$/)?.[1];
		if (game) return steamGame(game);
		if (id === "awl-clipper-review") id = "awl-clipper"; // Clipper's review window
		return DesktopEntries.byId(id) ?? DesktopEntries.heuristicLookup(id);
	}

	// Steam games' windows are only called steam_app_NUMBER. Their shortcut, if Steam made one
	// where awl looks, says which game; for the Flatpak Steam it is in a folder of its own, so the
	// game's name and icon come from Steam's own files (scripts/steam-games.py).
	property var games: ({})
	property var gameEntries: ({}) // one object per game, so it compares equal to itself
	function steamGame(number: string): var {
		const shortcut = DesktopEntries.applications.values.find(e => e.command.some(part => part.endsWith("rungameid/" + number)));
		if (shortcut) return shortcut;
		const game = games[number];
		if (!game) {
			// a game installed since the last look: looked for once, after this (it's asked while an icon
			// is being worked out, and changing what that read then would loop)
			Qt.callLater(() => {
				if (steamList.running || steamList.asked.includes(number)) return;
				steamList.asked = steamList.asked.concat([number]);
				steamList.running = true;
			});
			return null;
		}
		if (!gameEntries[number]) {
			const command = game.flatpak ? ["flatpak", "run", "com.valvesoftware.Steam", "steam://rungameid/" + number] : ["steam", "steam://rungameid/" + number];
			gameEntries[number] = {
				id: "steam_app_" + number, name: game.name, icon: game.icon, comment: "Game on Steam", genericName: "",
				categories: ["Game"], keywords: [], command: command, runInTerminal: false, noDisplay: false,
				execute: () => Quickshell.execDetached(command)
			};
		}
		return gameEntries[number];
	}
	Process {
		id: steamList
		property var asked: []
		running: true
		command: ["python3", Quickshell.shellPath("scripts/steam-games.py")]
		stdout: StdioCollector {
			onStreamFinished: {
				try {
					root.gameEntries = {};
					root.games = JSON.parse(text);
				} catch (e) {}
			}
		}
	}

	// Where an app's icon is, or "". The usual lookup reads the icon index once, when the shell starts,
	// so it never sees the icons of apps installed after that (and the first Flathub apps' icons land
	// in a folder that did not exist yet): those are found by looking in the folders themselves.
	property var late: ({})
	function icon(name: string): string {
		if (name.startsWith("/")) return "file://" + name; // a picture of its own, like Steam games'
		return Quickshell.iconPath(name, true) || (late[name] ? "file://" + late[name] : "");
	}
	// ---- your own icons (scripts/app-icon.py): an app's own one, chosen on the dock's card or in the
	// Start menu, for apps whose icon can't be found (Minecraft's window, some Flatpaks) or that you'd rather
	// see another way. Kept by keyOf: the shortcut's id, or the window's name without its version.
	readonly property string ownFolder: (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/awl/app-icons"
	property var own: ({}) // key: file name in ownFolder
	FileView {
		id: ownIndex
		path: root.ownFolder + "/index.json"
		watchChanges: true
		printErrors: false
		onFileChanged: reload()
		onLoaded: {
			try {
				const got = JSON.parse(text());
				root.own = got && typeof got === "object" ? got : {};
			} catch (e) {
				root.own = {};
			}
		}
		onLoadFailed: { root.own = {}; ownLater.start(); }
	}
	// No icons of your own yet: the file isn't there to watch, so look again now and then
	Timer { id: ownLater; interval: 3000; onTriggered: ownIndex.reload() }
	function keyOf(id: string): string {
		const e = find(id ?? "");
		return e ? e.id : nameOf(id ?? "");
	}
	function hasOwn(id: string): bool { return !!own[keyOf(id)]; }
	// The icon of the app behind a desktop file id or a window's app id: yours, its own, or ""
	function iconOf(id: string): string {
		const name = own[keyOf(id ?? "")];
		if (name) return "file://" + ownFolder + "/" + name;
		return icon(find(id ?? "")?.icon || (id ?? ""));
	}
	function pickIcon(id: string): void {
		Quickshell.execDetached(["python3", Quickshell.shellPath("scripts/app-icon.py"), "pick", keyOf(id), find(id)?.name || nameOf(id)]);
	}
	function clearIcon(id: string): void {
		Quickshell.execDetached(["python3", Quickshell.shellPath("scripts/app-icon.py"), "clear", keyOf(id)]);
	}

	Connections {
		target: DesktopEntries
		function onApplicationsChanged() { search.running = true; }
	}
	Process {
		id: search
		running: true
		command: ["sh", "-c", 'd="${XDG_DATA_HOME:-$HOME/.local/share}"; find -L /usr/share/icons/hicolor /usr/local/share/icons/hicolor "$d/icons/hicolor" /var/lib/flatpak/exports/share/icons "$d/flatpak/exports/share/icons" -path "*/apps/*" -type f 2>/dev/null']
		stdout: StdioCollector {
			onStreamFinished: {
				const found = {};
				const size = path => path.includes("/scalable/") ? 1000 : parseInt(path.match(/\/(\d+)x\d+(@\d+)?\//)?.[1] ?? "0");
				for (const path of text.split("\n").filter(p => p)) {
					const name = path.split("/").pop().replace(/\.(png|svg)$/, "");
					if (!found[name] || size(path) > size(found[name])) found[name] = path;
				}
				root.late = found;
			}
		}
	}

	// Apps ship their own one-line description; a few only say what kind of app they are.
	function about(entry: var): string {
		return entry.comment || entry.genericName || entry.categories.join(", ") || "Application";
	}

	// ---- how much each app is used: opens that fade with time (half every two weeks), so what you
	// use a lot and lately comes first, and something used a lot long ago slowly goes down
	readonly property real halfLife: 14 * 24 * 3600 * 1000
	function used(id: string): real {
		const u = adapter.uses[id];
		return u ? u.n * Math.pow(0.5, (Date.now() - u.last) / halfLife) : 0;
	}
	// The list with nothing typed
	readonly property var home: {
		const byId = {};
		for (const e of all) byId[e.id] = e;
		const out = [], taken = {};
		const add = e => { if (e && !taken[e.id]) { taken[e.id] = true; out.push(e); } };
		for (const id of adapter.pinned) add(byId[id]);
		for (const id of adapter.favorites) add(byId[id]);
		void adapter.uses; // look again when it changes
		all.filter(e => !taken[e.id] && used(e.id) > 0.05).sort((a, b) => used(b.id) - used(a.id) || a.name.localeCompare(b.name)).forEach(add);
		all.forEach(add);
		return out;
	}

	function match(text: string): var {
		const want = text.trim().toLowerCase();
		if (!want) return home;
		const score = e => {
			const name = e.name.toLowerCase();
			if (name.startsWith(want)) return 0;
			if (name.split(/[\s\-_.]+/).some(w => w.startsWith(want))) return 1;
			if (name.includes(want)) return 2;
			if ([e.genericName, ...e.keywords].some(w => w.toLowerCase().startsWith(want))) return 3;
			return about(e).toLowerCase().includes(want) ? 4 : 5;
		};
		return all.map(e => [score(e), e]).filter(s => s[0] < 5).sort((a, b) => a[0] - b[0] || a[1].name.localeCompare(b[1].name)).map(s => s[1]);
	}

	// The app being opened, until its window is there. Shown by Opening.qml.
	property var opening: null
	property bool shell: false // true in the shell itself, false in awl's separate windows
	property var lastLaunch: ({ id: "", at: 0 })

	function launch(entry: var): void {
		if (!entry) return;
		if (shell) return start(entry);
		// Leave it to the shell, which can show how it is going; by hand if it is not there.
		handOver.entry = entry;
		handOver.command = ["qs", "-p", Quickshell.shellDir, "ipc", "call", "awl", "open", entry.id];
		handOver.running = true;
	}
	Process {
		id: handOver
		property var entry
		onExited: code => { if (code !== 0) root.start(entry); }
	}

	// The windows an app already has open (as the dock counts them)
	function windowsOf(entry: var): var {
		return ToplevelManager.toplevels.values.filter(w => w.appId === entry.id || find(w.appId) === entry);
	}
	function start(entry: var): void {
		// Clicking again because nothing happens yet must not start it twice. Only a real start
		// counts: a skipped click doesn't move the time, or clicking on would never start it.
		const now = Date.now(), again = lastLaunch.id === entry.id && now - lastLaunch.at < 4000;
		if (!again) lastLaunch = { id: entry.id, at: now };
		opening = null;
		opening = { id: entry.id, name: entry.name, icon: icon(entry.icon), entry };
		// Already open: apps that can have more windows make another; the many that can't (Claude,
		// Discord, most Electron apps) only tell their running copy, which often can't bring itself
		// forward here. So if no new window comes soon, awl brings the open one to you instead.
		if (windowsOf(entry).length > 0) { alreadyOpen.entry = entry; alreadyOpen.restart(); }
		if (again) return;
		if (!entry.runInTerminal) return entry.execute();
		const quoted = Array.from(entry.command, part => /^[\w@%+=:,.\/-]+$/.test(part) ? part : `'${part.replace(/'/g, "'\\''")}'`);
		Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Terminal.qml")], environment: { AWL_RUN: quoted.join(" ") } });
	}

	Timer {
		id: alreadyOpen
		property var entry: null
		interval: 1500
		onTriggered: {
			if (!entry || root.opening?.id !== entry.id) return; // a window came: Opening.qml let go
			const open = root.windowsOf(entry);
			if (!open.length) return;
			root.opening = null;
			Windows.focus(open.find(w => w.activated) ?? open[open.length - 1], false);
		}
	}

	property var lastNoted: ({ id: "", at: 0 })
	function noteOpened(appId: string): void {
		if (!appId || appId === "awl-files-picker" || appId === "awl-clipper-review") return;
		// counted once (the dock on each screen tells of the same window)
		const t = Date.now();
		if (lastNoted.id === appId && t - lastNoted.at < 2000) return;
		lastNoted = { id: appId, at: t };
		const key = find(appId)?.id ?? appId, uses = Object.assign({}, adapter.uses), u = uses[key];
		uses[key] = { n: (u ? u.n * Math.pow(0.5, (t - u.last) / halfLife) : 0) + 1, last: t };
		adapter.uses = uses;
		const now = [appId].concat(Array.from(adapter.recent).filter(i => i !== appId)).slice(0, 7);
		adapter.recent = now;
		file.writeAdapter();
	}
	function togglePin(id: string): void { adapter.pinned = flip(adapter.pinned, id); file.writeAdapter(); }
	function toggleFavorite(id: string): void { adapter.favorites = flip(adapter.favorites, id); file.writeAdapter(); }
	function flip(list: var, id: string): var {
		const now = Array.from(list);
		return now.includes(id) ? now.filter(i => i !== id) : now.concat([id]);
	}

	FileView {
		id: file
		path: Quickshell.statePath("apps.json")
		blockLoading: true
		printErrors: false

		JsonAdapter {
			id: adapter
			property var pinned: []
			property var favorites: []
			property var recent: []
			property var uses: ({}) // app id: {n: opens, faded; last: when, ms}
		}
		// Before anything was counted: the recent list, so the list doesn't start bare
		onLoaded: {
			if (Object.keys(adapter.uses).length || !adapter.recent.length) return;
			const uses = {}, t = Date.now();
			Array.from(adapter.recent).forEach((id, i) => {
				const key = root.find(id)?.id ?? id;
				if (!uses[key]) uses[key] = { n: 1 + (adapter.recent.length - i) * 0.25, last: t - i * 3600000 };
			});
			adapter.uses = uses;
			writeAdapter();
		}
	}
}
