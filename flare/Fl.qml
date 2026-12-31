pragma Singleton
import QtQuick
import Flare.Native

// Flare's shared state: colours, icons, and everything that is kept between runs
// (workspaces with their tabs and islands, settings, downloads, often-visited sites), saved to
// ~/.local/share/flare/session.json a moment after each change.
//
// `rev` goes up when the shape changes (a tab added, moved, pinned, put in an island...), so lists
// rebuild; `info` goes up when only a tab's title, address or icon changes, so rows just refresh.
QtObject {
	id: root

	// ---- colours
	readonly property color bg: "#0f0e15"
	readonly property color side: "#15131d" // the side panel
	readonly property color panel: "#1c1a28"
	readonly property color panel2: "#17151f"
	readonly property color raised: "#2c2938"
	readonly property color line: Qt.rgba(1, 1, 1, 0.07)
	readonly property color text: "#ece9f5"
	readonly property color soft: "#d9d5e4"
	readonly property color muted: "#a29db5"
	readonly property color dim: "#7d7890"
	readonly property color accent: "#ff8a3d"
	readonly property color accentInk: "#1a0f05"
	readonly property var pastels: ["#f4b48a", "#9fd8cc", "#c8b4f0", "#f2a7c0", "#a9c8f0"]

	// ---- icons: 24×24 stroke paths
	readonly property var icons: ({
		back: "M15 6l-6 6 6 6", forward: "M9 6l6 6-6 6", reload: "M20 12a8 8 0 1 1-2.3-5.7M20 4v5h-5",
		stop: "M6 6l12 12M18 6L6 18", lock: "M7 11h10a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2zM8 11V8a4 4 0 0 1 8 0v3", close: "M7 7l10 10M17 7L7 17", search: "M11 5a6 6 0 1 0 0 12 6 6 0 0 0 0-12zM20 20l-4.5-4.5",
		shield: "M12 3l8 3v6c0 4.5-3.3 8-8 9-4.7-1-8-4.5-8-9V6z", moon: "M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z",
		gauge: "M4 17a8 8 0 1 1 16 0M12 17l4-5", puzzle: "M10 4a2 2 0 0 1 4 0v2h4v4h-2a2 2 0 0 0 0 4h2v4h-4v-2a2 2 0 0 0-4 0v2H6v-4h2a2 2 0 0 0 0-4H6V6h4z",
		plus: "M12 5v14M5 12h14", pin: "M12 17v5M8 3h8l-1 7 3 4H6l3-4z", chevron: "M6 9l6 6 6-6", chevronRight: "M9 6l6 6-6 6",
		sidebar: "M5 5h14a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1zM9 5v14",
		music: "M9 18V6l10-2v12M9 18a3 3 0 1 1-3-3 3 3 0 0 1 3 3zM19 16a3 3 0 1 1-3-3 3 3 0 0 1 3 3z",
		download: "M12 4v11M7 10l5 5 5-5M5 20h14", folder: "M3 6h6l2 2h10v11H3z", image: "M4 5h16v14H4zM4 16l5-5 4 4 3-3 4 4",
		check: "M5 12l5 5 9-10", trash: "M5 7h14M10 7V4h4v3M7 7l1 13h8l1-13", star: "M12 3l2.6 5.6 6.1.7-4.5 4.2 1.2 6L12 16.6 6.6 19.5l1.2-6L3.3 9.3l6.1-.7z",
		open: "M14 4h6v6M20 4l-9 9M18 14v6H4V6h6", find: "M11 5a6 6 0 1 0 0 12 6 6 0 0 0 0-12zM20 20l-4.5-4.5",
		up: "M6 15l6-6 6 6", down: "M6 9l6 6 6-6", lock: "M6 10h12v10H6zM8 10V7a4 4 0 0 1 8 0v3",
		play: "M8 5l11 7-11 7z", pause: "M7 5h3.5v14H7zM13.5 5H17v14h-3.5z", next: "M16 5h2v14h-2zM4 5v14l11-7z", prev: "M6 5h2v14H6zM20 5v14L9 12z",
		key: "M7.5 8a4 4 0 1 0 0 8 4 4 0 0 0 0-8zM11.5 12H21M18 12v3M15.5 12v2",
		gear: "M12 9a3 3 0 1 0 0 6 3 3 0 0 0 0-6zM12 3v3M12 18v3M3 12h3M18 12h3M5.6 5.6l2.1 2.1M16.3 16.3l2.1 2.1M5.6 18.4l2.1-2.1M16.3 7.7l2.1-2.1",
		eye: "M2.5 12s3.5-6 9.5-6 9.5 6 9.5 6-3.5 6-9.5 6-9.5-6-9.5-6zM12 9.5a2.5 2.5 0 1 0 0 5 2.5 2.5 0 0 0 0-5z",
		copy: "M9 9h11v11H9zM5 15H4V4h11v1", minimize: "M6 12h12", expand: "M4.5 9V4.5H9M15 4.5h4.5V9M19.5 15v4.5H15M9 19.5H4.5V15",
		install: "M12 4v9M8 9.5l4 4 4-4M4 11v7a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1v-7", dots: "M5.5 12h.01M12 12h.01M18.5 12h.01",
		flame: "M12 2c1 4 6 6 6 12a6 6 0 0 1-12 0c0-3 2-5 3-6 0 2 1 3 2 3-1-3 0-6 1-9z"
	})
	// Icons a workspace can have
	readonly property var wsIcons: ({
		briefcase: "M4 8h16v11H4zM9 8V5h6v3M4 13h16", film: "M4 5h16v14H4zM8 5v14M16 5v14M4 9h4M4 15h4M16 9h4M16 15h4",
		home: "M4 11l8-7 8 7v9h-5v-6H9v6H4z", music: "M9 18V6l10-2v12M9 18a3 3 0 1 1-3-3 3 3 0 0 1 3 3zM19 16a3 3 0 1 1-3-3 3 3 0 0 1 3 3z",
		code: "M8 8l-4 4 4 4M16 8l4 4-4 4M14 5l-4 14", book: "M5 4h10a3 3 0 0 1 3 3v13H8a3 3 0 0 1-3-3zM5 17a3 3 0 0 1 3-3h10",
		game: "M6 9h12a3 3 0 0 1 3 3l-1 5a2 2 0 0 1-3.5 1L14 16h-4l-2.5 2A2 2 0 0 1 4 17l-1-5a3 3 0 0 1 3-3zM8 11v3M6.5 12.5h3",
		cart: "M3 4h2l2 11h11l2-8H6M9 20h.01M17 20h.01",
		palette: "M12 3a9 9 0 1 0 0 18c1.5 0 2-1 2-2s-1-1.5-1-2.5S14 15 15 15h2a4 4 0 0 0 4-4c0-4.4-4-8-9-8zM7.5 11h.01M10 7.5h.01M15 7.5h.01",
		globe: "M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18zM3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18",
		heart: "M12 20s-7-4.5-7-10a4 4 0 0 1 7-2.6A4 4 0 0 1 19 10c0 5.5-7 10-7 10z",
		star: "M12 3l2.6 5.6 6.1.7-4.5 4.2 1.2 6L12 16.6 6.6 19.5l1.2-6L3.3 9.3l6.1-.7z"
	})

	// Built-in wallpapers for the home page: a sky, a sun and two hills
	readonly property var scenes: [
		{ id: "w0", name: "Dusk", sky: "#3b2a5a", sun: "#ff9a5a", h1: "#6b3d6e", h2: "#2a1b3d" },
		{ id: "w1", name: "Dunes", sky: "#f2c38b", sun: "#fff1c9", h1: "#d98b4e", h2: "#a5582f" },
		{ id: "w2", name: "Night", sky: "#0e1a33", sun: "#e8ecff", h1: "#1d2f55", h2: "#0a1224" },
		{ id: "w3", name: "Mint", sky: "#bfe8dc", sun: "#ffffff", h1: "#5bb39a", h2: "#2e7d6a" },
		{ id: "w4", name: "Ember", sky: "#2a0f0f", sun: "#ff5c3a", h1: "#5a1d14", h2: "#1c0806" },
		{ id: "w5", name: "Ocean", sky: "#8cc8f0", sun: "#fff4c2", h1: "#2f7fc0", h2: "#174a80" },
		{ id: "w6", name: "Moss", sky: "#20301f", sun: "#e9f5b0", h1: "#3f5e34", h2: "#16220f" }
	]

	// Performance levels: memory cap in MB and processor share in % (0 = no cap)
	readonly property var levels: [
		{ name: "Lowest", mem: 1024, cpu: 15 }, { name: "Low", mem: 2048, cpu: 30 },
		{ name: "Balanced", mem: 4096, cpu: 60 }, { name: "High", mem: 8192, cpu: 85 },
		{ name: "Off", mem: 0, cpu: 0 }, { name: "Custom", mem: -1, cpu: -1 }
	]

	readonly property string file: Native.dataDir + "/session.json"
	readonly property string awlMode: Native.home + "/.local/state/awl/mode.json"
	readonly property string awlWalls: Native.home + "/.local/state/awl/wallpapers.json"

	property var st: fresh()
	property int rev: 0
	property int info: 0
	property bool gaming: false
	property string desktopWall: ""
	property var closed: [] // reopen with Ctrl+Shift+T

	function fresh(): var {
		return {
			v: 2, next: 10, ws: "w1",
			workspaces: [{ id: "w1", name: "Personal", icon: "home", color: pastels[1], active: "t1", islands: [],
				tabs: [{ id: "t1", kind: "home", url: "", title: "New tab", icon: "", island: "", pinned: false }] }],
			settings: { sbW: 208, slim: false, wall: "desktop", ownImage: "", level: 2, customMem: 3072, customCpu: 40,
				gameLevel: 1, ads: true, allowAds: [], dark: true, darkOff: [], music: false, src: "yt",
				musicW: 400, uiScale: 1, neverSave: [], kept: {},
				autoSave: true, saveDir: "" }, // downloads: saved on their own, into saveDir ("" = ~/Downloads)
			downloads: [], top: {},
			toVault: [] // new logins the vault couldn't take yet: { host, user, ref }, no passwords
		};
	}

	// ---- reading and saving
	function load(): void {
		const text = Native.read(file);
		if (text) {
			try {
				const s = JSON.parse(text);
				const f = fresh();
				for (const k in f.settings) if (s.settings && s.settings[k] === undefined) s.settings[k] = f.settings[k];
				if ((s.v || 1) < 2) { s.v = 2; if (s.settings) s.settings.sbW = f.settings.sbW; } // the narrower side panel
				if (s.workspaces && s.workspaces.length) st = Object.assign(f, s);
			} catch (e) { console.warn("Flare: couldn't read the session:", e); }
		}
		Native.adsOn = st.settings.ads;
		Native.setAllowed(st.settings.allowAds);
		readMode();
		readWall();
		Native.watch(awlMode);
		Native.watch(awlWalls);
		rev++;
	}
	property Timer saver: Timer { interval: 700; onTriggered: root.saveNow() }
	function save(): void { saver.restart(); }
	function saveNow(): void { Native.write(file, JSON.stringify(st, null, 1)); }
	function changed(): void { rev++; save(); }
	function touched(): void { info++; save(); }

	// Keyring calls answer later (it may wait to be unlocked): ask(fn) gives the id to pass, and
	// fn(ok, value) runs with the answer.
	property var calls: ({})
	property int callN: 0
	function ask(fn: var): int { callN++; calls[callN] = fn; return callN; }
	property Connections watch: Connections {
		target: Native
		function onDone(id, ok, value) {
			const fn = root.calls[id];
			delete root.calls[id];
			if (fn) fn(ok, value);
		}
		function onFileChanged(path) {
			if (path === root.awlMode) root.readMode();
			if (path === root.awlWalls) root.readWall();
		}
	}
	function readMode(): void {
		try { gaming = JSON.parse(Native.read(awlMode) || "{}").mode === "gaming"; } catch (e) {}
	}
	function readWall(): void {
		try {
			const w = JSON.parse(Native.read(awlWalls) || "{}");
			const cur = (w.list || []).find(x => x.id === w.current);
			desktopWall = cur ? "file://" + (cur.still || cur.path) : "";
		} catch (e) {}
	}

	// ---- performance
	readonly property int levelIndex: rev, gaming ? Math.min(st.settings.level, st.settings.gameLevel) : st.settings.level
	readonly property int capMem: { rev; const l = levels[levelIndex]; return l.mem < 0 ? st.settings.customMem : l.mem; }
	readonly property int capCpu: { rev; const l = levels[levelIndex]; return l.cpu < 0 ? st.settings.customCpu : l.cpu; }
	readonly property bool lowPower: levelIndex <= 1 || (levelIndex === 5 && capCpu > 0 && capCpu <= 30)
	onCapMemChanged: applyLimits.restart()
	onCapCpuChanged: applyLimits.restart()
	property Timer applyLimits: Timer { interval: 300; onTriggered: Native.setLimits(root.capMem, root.capCpu) }

	// ---- lookups
	function newId(p: string): string { st.next = (st.next || 10) + 1; return p + st.next; }
	function ws(): var { rev; return st.workspaces.find(w => w.id === st.ws) || st.workspaces[0]; }
	function wsById(id: string): var { return st.workspaces.find(w => w.id === id); }
	function tab(id: string): var {
		info; rev;
		for (const w of st.workspaces) { const t = w.tabs.find(t => t.id === id); if (t) return t; }
		return null;
	}
	// a copy for showing: changes to the tab give a new object, so rows refresh
	function view(id: string): var { info; rev; const t = tab(id); return t ? Object.assign({}, t) : null; }
	function wsOf(id: string): var { return st.workspaces.find(w => w.tabs.some(t => t.id === id)); }
	function island(w: var, id: string): var { return id ? w.islands.find(i => i.id === id) : null; }
	function rawHost(url: string): string { const m = /^[a-z]+:\/\/([^\/:?#]+)/i.exec(url || ""); return m ? m[1] : ""; }
	function host(url: string): string { const m = /^[a-z]+:\/\/([^\/:?#]+)/i.exec(url || ""); return m ? m[1].replace(/^www\./, "") : ""; }

	// Typed text: an address if it looks like one, otherwise a search
	function toUrl(text: string): string {
		const t = text.trim();
		if (/^[a-z]+:\/\//i.test(t) || t.startsWith("about:") || t.startsWith("file:") || t.startsWith("chrome:")) return t;
		if (/^[^\s]+\.[a-z]{2,}(:\d+)?(\/.*)?$/i.test(t) || /^localhost(:\d+)?(\/.*)?$/.test(t)) return "https://" + t;
		return "https://duckduckgo.com/?q=" + encodeURIComponent(t);
	}

	// ---- tabs
	signal activated(string id)
	function activate(id: string): void {
		const w = wsOf(id);
		if (!w) return;
		w.active = id;
		if (st.ws !== w.id) st.ws = w.id;
		changed();
		activated(id);
	}
	function newTab(url: string, kind: string, after: string): var {
		const w = ws();
		const t = { id: newId("t"), kind: kind || (url ? "web" : "home"), url: url || "", title: pageTitles[kind] || (url ? host(url) : "New tab"), icon: "", island: "", pinned: false };
		const a = w.tabs.findIndex(x => x.id === after);
		if (a >= 0) { t.island = w.tabs[a].island; w.tabs.splice(a + 1, 0, t); } else w.tabs.push(t);
		activate(t.id);
		return t;
	}
	// Flare's own pages (downloads, passwords): one tab each per workspace
	function openPage(kind: string): void {
		const w = ws();
		const have = w.tabs.find(t => t.kind === kind);
		if (have) activate(have.id); else newTab("", kind, "");
	}
	function openDownloads(): void { openPage("downloads"); }
	function openSettings(): void { openPage("settings"); }
	readonly property var pageTitles: ({ downloads: "Downloads", passwords: "Passwords", settings: "Settings" })
	// where downloads are saved (Settings › Downloads), and awl's picker that asks when auto-save is off
	function saveFolder(): string { rev; return st.settings.saveDir || Native.home + "/Downloads"; }
	// awl's folder, wherever it's installed: as Hyprland tells it (AWL_DIR), else the one Flare lives in (flare/)
	readonly property string awlDir: {
		const told = Native.env("AWL_DIR");
		if (told) return told;
		const here = String(Qt.resolvedUrl(".."));
		return here.startsWith("file://") ? decodeURIComponent(here.slice(7)).replace(/\/$/, "") : Native.home + "/.config/quickshell/awl";
	}
	function picker(): var {
		const test = Native.env("FLARE_PICKER"); // tests: a stand-in that doesn't open a window
		return test ? [test] : ["qs", "-p", awlDir + "/FilePicker.qml"];
	}
	function canPick(): bool { return Native.env("FLARE_PICKER") !== "" || Native.exists(awlDir + "/FilePicker.qml"); }
	signal closing(string id)
	signal toSidebar(string id) // the tab moves to awl's side panel (Flare.qml sendToSide)
	function closeTab(id: string): void {
		const w = wsOf(id);
		if (!w) return;
		const i = w.tabs.findIndex(t => t.id === id);
		const t = w.tabs[i];
		if (t.kind === "web") closed = closed.concat([{ ws: w.id, url: t.url }]).slice(-20);
		w.tabs.splice(i, 1);
		if (!w.tabs.length) w.tabs.push({ id: newId("t"), kind: "home", url: "", title: "New tab", icon: "", island: "", pinned: false });
		if (w.active === id) w.active = (w.tabs[Math.min(i, w.tabs.length - 1)] || w.tabs[0]).id;
		for (const isl of w.islands.slice()) if (!w.tabs.some(x => x.island === isl.id)) w.islands.splice(w.islands.indexOf(isl), 1);
		closing(id);
		changed();
		activated(w.active);
	}
	function reopen(): void {
		const c = closed[closed.length - 1];
		if (!c) return;
		closed = closed.slice(0, -1);
		if (wsById(c.ws)) st.ws = c.ws;
		newTab(c.url, "web", "");
	}
	function setInfo(id: string, key: string, value: string): void {
		const t = tab(id);
		if (!t || t[key] === value) return;
		t[key] = value;
		if (key === "icon" && value && st.top[host(t.url)]) st.top[host(t.url)].icon = value;
		if (key === "title" && value && st.top[host(t.url)]) st.top[host(t.url)].title = value;
		if (key === "url" && value && !value.startsWith("chrome:")) {
			if (t.kind !== "web") { t.kind = "web"; rev++; }
			countVisit(value);
		}
		touched();
	}
	function countVisit(url: string): void {
		const h = host(url);
		if (!h) return;
		const e = st.top[h] || { url: "https://" + h + "/", title: h, n: 0 };
		e.n += 1;
		st.top[h] = e;
	}
	function topSites(n: int): var {
		const all = Object.keys(st.top).map(h => Object.assign({ host: h }, st.top[h]));
		all.sort((a, b) => b.n - a.n);
		return all.slice(0, n);
	}
	function pinTab(id: string): void { const t = tab(id); t.pinned = !t.pinned; if (t.pinned) t.island = ""; changed(); }
	function toIsland(id: string, islandId: string): void {
		const w = ws();
		const i = w.tabs.findIndex(t => t.id === id);
		const t = w.tabs.splice(i, 1)[0];
		t.island = islandId; t.pinned = false;
		let last = -1;
		w.tabs.forEach((x, k) => { if (x.island === islandId) last = k; });
		w.tabs.splice(last < 0 ? w.tabs.length : last + 1, 0, t);
		changed();
	}
	function duplicate(id: string): void { const t = tab(id); if (t.kind === "web") newTab(t.url, "web", id); }
	function moveOut(id: string): void { const t = tab(id); t.island = ""; changed(); }

	// ---- islands
	function makeIsland(ids: var): void {
		const w = ws();
		const id = newId("i");
		w.islands.push({ id: id, name: "New island", color: pastels[w.islands.length % pastels.length], collapsed: false, pinned: false });
		// the tabs move together, to where the first of them was
		const first = w.tabs.findIndex(t => ids.includes(t.id));
		const moving = w.tabs.filter(t => ids.includes(t.id));
		const rest = w.tabs.filter(t => !ids.includes(t.id));
		const at = rest.indexOf(w.tabs.slice(first).find(t => !ids.includes(t.id)));
		moving.forEach(t => { t.island = id; t.pinned = false; });
		rest.splice(at < 0 ? rest.length : at, 0, ...moving);
		w.tabs = rest;
		changed();
		islandMade(id);
	}
	signal islandMade(string id)
	function islandSet(id: string, key: string, value: var): void {
		const isl = island(ws(), id);
		if (isl) { isl[key] = value; changed(); }
	}
	function cycleIsland(id: string): void {
		const isl = island(ws(), id);
		isl.color = pastels[(pastels.indexOf(isl.color) + 1) % pastels.length];
		changed();
	}
	function ungroup(id: string): void {
		const w = ws();
		w.tabs.forEach(t => { if (t.island === id) t.island = ""; });
		w.islands = w.islands.filter(i => i.id !== id);
		changed();
	}
	function closeIsland(id: string): void {
		ws().tabs.filter(t => t.island === id).map(t => t.id).forEach(t => closeTab(t));
	}

	// ---- workspaces
	function switchWs(id: string): void { const w = wsById(id); if (!w) return; st.ws = id; changed(); activated(w.active); }
	function createWs(name: string, icon: string, color: string): void {
		const id = newId("w");
		st.workspaces.push({ id: id, name: name || "Workspace", icon: icon, color: color, active: "", islands: [], tabs: [] });
		st.ws = id;
		newTab("", "home", "");
	}
	function deleteWs(id: string): void {
		if (st.workspaces.length < 2) return;
		const w = wsById(id);
		w.tabs.map(t => t.id).forEach(t => closing(t));
		st.workspaces = st.workspaces.filter(x => x.id !== id);
		if (st.ws === id) st.ws = st.workspaces[0].id;
		changed();
		activated(ws().active);
	}

	// ---- settings
	function s(key: string): var { rev; return st.settings[key]; }
	function set(key: string, value: var): void {
		st.settings[key] = value;
		if (key === "ads") Native.adsOn = value;
		if (key === "allowAds") Native.setAllowed(value);
		changed();
	}
	function toggleIn(key: string, item: string): void {
		const a = st.settings[key].slice();
		const i = a.indexOf(item);
		if (i >= 0) a.splice(i, 1); else a.push(item);
		set(key, a);
	}
	function darkFor(url: string): bool { rev; return st.settings.dark && !st.settings.darkOff.includes(host(url)); }
}
