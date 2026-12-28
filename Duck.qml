pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Pipewire
import QtQuick

// Sounds that overlap: one stays as it is and every other app's sound is lowered (to Settings.duckLevel,
// a quarter at first) until it stops, then they come back up.
//   - The app you're using (its window has focus) stays loudest while it plays (Settings.duckFocus),
//     except against the first group in the list: that one is never lowered for the app in front.
//   - Otherwise an app higher in the priority list (order: voice assistants, calls, then videos and
//     games, then music, by default) lowers the ones below it; apps in the same group leave each other alone.
//   - Apps you put in "Left alone" (Settings › Sound) are never lowered. They still lower the others as
//     the group they'd be in otherwise (Claude as a voice assistant, an unknown app as videos and games).
//   - An awl app can ask for it too, as Clipper's review of a recording does:
//     `qs -p ~/.config/quickshell/awl ipc call mixer duck PID true` (false when it stops); if it
//     closes without saying, the volumes come back anyway.
// scripts/audiowatch.py says which apps are playing. Each lowered stream's own volume is kept (also in
// a file, so a restart of the shell puts them back). A lowered sound whose volume you change yourself is
// left at that volume: not lowered again, and not brought back up after, until what's going on changes
// (another app takes over, or the lowering ends and starts again: see handsOff).
Singleton {
	id: root

	function start(): void {} // made at login (shell.qml), so it follows the sounds from the start

	// ---- asked by an awl app
	property int owner: 0 // the process whose sound stays as it is
	function duck(pid: int, on: bool): void {
		if (on) owner = pid;
		else if (owner === pid) owner = 0;
	}
	Timer { running: root.owner !== 0; repeat: true; interval: 1500; onTriggered: alive.running = true }
	Process {
		id: alive
		command: ["kill", "-0", String(root.owner)]
		onExited: code => { if (code !== 0) root.owner = 0; }
	}

	// ---- by itself: who plays, the app in front, and the priority list
	property var playing: [] // audiowatch.py's streams: id, app, binary, pid, chain, since
	Process {
		running: Settings.duckAuto
		command: ["python3", Quickshell.shellPath("scripts/audiowatch.py")]
		stdout: SplitParser { onRead: line => { try { root.playing = JSON.parse(line).streams ?? []; } catch (e) {} settle.restart(); } }
		onRunningChanged: if (!running) { root.playing = []; settle.restart(); }
	}
	readonly property int focusPid: testFocus > 0 ? testFocus : Hyprland.activeToplevel?.lastIpcObject?.pid ?? 0
	property int testFocus: Number(Quickshell.env("AWL_DUCK_FOCUS") || 0) // for tests: the process taken as the app in front
	onFocusPidChanged: settle.restart()

	// The groups, and the apps each has unless put elsewhere by hand (Settings.duckApps)
	readonly property var groupNames: ({ assistant: "Voice assistants", calls: "Calls", video: "Videos and games", music: "Music", alone: "Left alone" })
	readonly property var groupApps: ({
		assistant: ["claude", "chatgpt"], // their voice modes: claude-desktop's stream is "Claude"
		calls: ["discord", "vesktop", "webcord", "legcord", "zoom", "teams", "skype", "telegram", "signal", "element", "slack", "whatsapp", "jitsi", "mumble", "teamspeak"],
		video: ["vlc", "mpv", "celluloid", "totem", "haruna", "smplayer", "clipper", "steam", "obs", "kdenlive", "firefox", "chromium", "chrome", "brave", "vivaldi", "flare", "files plus", "notes"],
		music: ["spotify", "rhythmbox", "elisa", "strawberry", "lollypop", "amberol", "cider", "tidal", "audacious", "deadbeef", "clementine", "quodlibet", "youtube music", "spotube", "g4music", "gapless", "tauon", "feishin"]
	})
	function key(s: var): string { return String(s.app || s.binary || s.node || "").toLowerCase(); }
	function groupOf(s: var): string {
		const k = key(s), bin = String(s.binary ?? "").toLowerCase();
		for (const e of Settings.duckApps) {
			const at = e.lastIndexOf("=");
			if (at > 0 && e.slice(0, at) === k) return e.slice(at + 1);
		}
		for (const g in groupApps) if (groupApps[g].some(a => k.includes(a) || bin.includes(a))) return g;
		return "video"; // an app not known: with videos and games
	}
	// Settings.duckOrder, with any group it doesn't have yet (one saved before voice assistants were a
	// group) added: a new group at the top, the others at the end
	readonly property var order: {
		const o = Array.from(Settings.duckOrder);
		if (!o.includes("assistant")) o.unshift("assistant");
		for (const g of ["calls", "video", "music"]) if (!o.includes(g)) o.push(g);
		return o;
	}
	// "Left alone": never lowered; against the others it counts as the group it would be in otherwise
	function alone(s: var): bool { return groupOf(s) === "alone"; }
	function usualGroup(s: var): string {
		const k = key(s), bin = String(s.binary ?? "").toLowerCase();
		for (const e of Settings.duckApps) {
			const at = e.lastIndexOf("=");
			if (at > 0 && e.slice(0, at) === k && e.slice(at + 1) !== "alone") return e.slice(at + 1);
		}
		for (const g in groupApps) if (groupApps[g].some(a => k.includes(a) || bin.includes(a))) return g;
		return "video";
	}
	function aloneNode(n: var): bool {
		const s = playing.find(p => p.id === n.id);
		if (s) return alone(s);
		const p = n.properties;
		return alone({ app: p["application.name"] ?? "", binary: p["application.process.binary"] ?? "", node: p["node.name"] ?? "" });
	}
	function rank(s: var): int { const i = order.indexOf(usualGroup(s)); return i < 0 ? order.length : i; }
	function setGroup(appKey: string, group: string): void {
		const list = Array.from(Settings.duckApps).filter(e => e.slice(0, e.lastIndexOf("=")) !== appKey);
		list.push(appKey + "=" + group);
		Settings.set("duckApps", list);
	}
	// the shell's own sounds (the wallpaper's) never lower anything
	function own(s: var): bool {
		const k = key(s);
		return s.node === "linux-wallpaperengine" || ["quickshell", "qs", "linux-wallpaperengine"].includes(k);
	}

	// The streams that stay as they are (by node id); none: nothing is lowered
	property var loud: []
	property string why: "" // "focus", "priority" or "" (for Settings)
	function decide(): void {
		const now = Date.now() / 1000;
		// (Left alone apps take part: they lower the others as their usual group; keeps() spares them)
		const on = playing.filter(s => !own(s) && now - s.since >= 0.6); // a blip doesn't count
		let keep = [], reason = "";
		if (on.length > 1 || on.length === 1 && playing.some(s => s.id !== on[0].id && !own(s))) {
			const front = Settings.duckFocus && focusPid ? on.filter(s => s.chain.includes(focusPid)) : [];
			// the first group (voice assistants, by default) isn't lowered for the app in front
			const first = front.length ? on.filter(s => rank(s) === 0 && !front.includes(s)) : [];
			if (front.length && front.length < on.length) {
				const k = front.concat(first);
				if (k.length < on.length) { keep = k; reason = "focus"; }
				// else the app in front and the first group are all that play: both stay as they are
			} else {
				const top = Math.min(...on.map(s => rank(s)));
				const best = on.filter(s => rank(s) === top);
				if (best.length < on.length) { keep = best; reason = "priority"; }
			}
		}
		const ids = keep.map(s => s.id);
		if (!ids.length && loud.length) { if (!letGo.running) letGo.restart(); return; } // a moment's gap (between songs) keeps it
		letGo.stop();
		if (JSON.stringify(ids) !== JSON.stringify(loud)) { loud = ids; why = reason; }
	}
	Timer { id: settle; interval: 650; onTriggered: root.decide() }
	Timer { id: letGo; interval: 1800; onTriggered: { root.loud = []; root.why = ""; } }
	Timer { running: Settings.duckAuto && root.playing.length > 1; repeat: true; interval: 1000; onTriggered: root.decide() } // "since" ripens

	// ---- lowering and bringing back
	readonly property bool active: owner !== 0 || loud.length > 0
	readonly property real quiet: owner !== 0 ? 0.2 : Settings.duckLevel
	property real depth: active ? 1 : 0
	Behavior on depth { NumberAnimation { duration: 450; easing.type: Easing.InOutQuad } }
	function keeps(n: var): bool {
		if (aloneNode(n)) return true;
		// (awl's apps' streams carry no process id themselves: audiowatch.py takes their client's)
		if (owner !== 0) return Number(n.properties["application.process.id"]) === owner || playing.some(s => s.id === n.id && s.chain.includes(owner));
		return loud.includes(n.id);
	}
	// playback streams (a stream's properties stay empty until it is tracked, so not picked by them)
	readonly property var streams: Pipewire.nodes.values.filter(n => n.isStream && n.isSink)
	// A stream's volume arrives only once it is tracked, and reads 0 until then: so they're tracked all
	// along (not just when lowering starts), and one not loaded yet is left alone (known())
	PwObjectTracker { objects: Settings.duckAuto || root.active || root.depth > 0 || root.restoring ? root.streams : [] }
	function known(n: var): bool { return n.ready && !!n.audio && n.audio.volumes.length > 0; }

	property var kept: ({})    // node id → its own volume from before
	property var lastSet: ({}) // node id → the volume set here, to notice a slider moved
	// node id → what was going on (situation()) when you changed its volume yourself while it was lowered:
	// left alone until that changes
	property var handsOff: ({})
	function situation(): string { return owner + "|" + loud.join(","); }
	// app → its own volume, past its streams. A short sound that ends while lowered has its lowered
	// volume saved by WirePlumber and given to the app's next sound; lowered again from there, it
	// went down to nothing (Audio Labs' playback, 0.0001). Its own volume comes from here instead.
	property var appOwn: ({})
	// kept for good (a sound's saved volume outlives a restart), in awl's state folder
	FileView {
		id: appStore
		path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/awl/duck-apps.json"
		printErrors: false
		atomicWrites: true
		blockLoading: true
		Component.onCompleted: { try { root.appOwn = JSON.parse(text() || "{}") ?? {}; } catch (e) { root.appOwn = {}; } }
	}
	function keepApps(): void { appStore.setText(JSON.stringify(appOwn)); }
	property var fixed: ({})   // node id → already given its app's own volume back
	function app(n: var): string { return n.properties["application.name"] ?? ""; }
	onDepthChanged: apply()
	onLoudChanged: apply()
	onStreamsChanged: { if (depth > 0) apply(); else giveBack(); }
	// A new sound that starts at a lowered volume (from a sound that ended while lowered) gets its
	// app's own volume back
	function giveBack(): void {
		for (const n of streams) {
			if (!known(n) || n.id in fixed || n.id in kept || aloneNode(n)) continue;
			const own = appOwn[app(n)];
			fixed[n.id] = true;
			if (own !== undefined && n.audio.volume < own * Math.max(quiet, 0.2) + 0.01) n.audio.volume = own;
		}
	}
	function apply(): void {
		const factor = 1 - depth * (1 - quiet);
		let changed = false;
		for (const n of streams) {
			if (!known(n)) continue;
			const id = n.id;
			const lower = depth > 0 && !keeps(n);
			if (id in handsOff) {
				if (handsOff[id] === situation()) continue;
				delete handsOff[id]; // things changed: lowered again, from the volume you gave it
			}
			if (lower) {
				if (!(id in kept)) {
					const own = appOwn[app(n)];
					// started at a volume lowered before (see appOwn): its app's own volume, not that
					kept[id] = own !== undefined && n.audio.volume < own * Math.max(quiet, 0.2) + 0.01 ? own : n.audio.volume;
					if (app(n) && appOwn[app(n)] !== kept[id]) { appOwn[app(n)] = kept[id]; keepApps(); }
					changed = true;
				}
				else if (id in lastSet && Math.abs(n.audio.volume - lastSet[id]) > 0.02) {
					// changed by hand meanwhile: that's its volume now, and it stays there
					handsOff[id] = situation();
					delete kept[id];
					delete lastSet[id];
					if (app(n)) { appOwn[app(n)] = n.audio.volume; keepApps(); }
					changed = true;
					continue;
				}
				const to = kept[id] * factor;
				if (Math.abs(n.audio.volume - to) > 0.002) n.audio.volume = to;
				lastSet[id] = to;
			} else if (id in kept) {
				n.audio.volume = kept[id];
				delete kept[id];
				delete lastSet[id];
				changed = true;
			}
		}
		if (depth <= 0) { kept = {}; lastSet = {}; handsOff = {}; changed = true; }
		if (changed) save();
	}
	// streams that start while others are lowered go quiet too
	Timer { running: root.depth > 0; repeat: true; interval: 500; onTriggered: root.apply() }

	// ---- kept volumes in a file: the shell restarting while sounds are lowered puts them back
	readonly property string keptFile: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-duck.json"
	// each with its stream's serial, which PipeWire never gives out twice (its id it does)
	function serial(n: var): string { return String(n.properties["object.serial"] ?? ""); }
	function save(): void {
		if (restoring) return; // not before the ones from last time are put back
		const out = {};
		for (const n of streams) if (n.id in kept) out[n.id] = { volume: kept[n.id], serial: serial(n) };
		keptStore.setText(JSON.stringify(out));
	}
	property bool restoring: true // until last time's are read (and put back): nothing saved over them
	property var toRestore: ({})
	FileView {
		id: keptStore
		path: root.keptFile
		printErrors: false
		atomicWrites: true
		blockLoading: true // read at once, before anything here saves over it
		Component.onCompleted: {
			try { root.toRestore = JSON.parse(text() || "{}") ?? {}; } catch (e) { root.toRestore = {}; }
			if (Object.keys(root.toRestore).length) restoreTry.start();
			else root.restoring = false;
		}
	}
	Timer {
		id: restoreTry
		interval: 700
		repeat: true
		property int tries: 0
		onTriggered: {
			for (const n of root.streams) {
				const was = root.toRestore[String(n.id)];
				if (!was || !root.known(n)) continue;
				if (was.serial === root.serial(n) && typeof was.volume === "number") n.audio.volume = was.volume;
				delete root.toRestore[String(n.id)];
			}
			if (!Object.keys(root.toRestore).length || ++tries > 10) { stop(); root.restoring = false; root.toRestore = {}; root.save(); }
		}
	}
	Component.onDestruction: { // leaving: everything back up
		for (const n of streams) if (known(n) && n.id in kept) n.audio.volume = kept[n.id];
	}
}
