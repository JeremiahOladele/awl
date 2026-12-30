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
// a file, so a restart of the shell puts them back).
//   - A lowered app whose volume you change yourself stays at that volume, and nothing playing then lowers
//     it again until it's really over (the call hung up, the game closed: see mine). Something new that
//     starts to play may.
//   - The switch in the bar (DuckPill.qml) leaves everything alone, whatever starts to play meanwhile, until
//     it's switched back or all of it is over: see letBe.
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

	// What to call an app: a call's sound is "WEBRTC VoiceEngine", Minecraft's "PipeWire ALSA [java]"
	function nameOf(s: var): string {
		const window = Hyprland.toplevels.values.find(t => s?.chain?.includes(t.lastIpcObject?.pid))?.lastIpcObject?.class ?? "";
		return window ? Apps.find(window)?.name || Apps.nameOf(window) : /webrtc|\[|^java$/i.test(s?.app ?? "") ? "this" : s?.app || "this";
	}

	// The streams that stay as they are (by node id); none: nothing is lowered
	property var loud: []
	property var loudApps: [] // and the apps they're of: another stream of one of them isn't lowered either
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
		if (JSON.stringify(ids) !== JSON.stringify(loud)) { 
			loudApps = [...new Set(keep.map(s => key(s)))];
			loudName = nameOf(keep.find(s => rank(s) === Math.min(...keep.map(k => rank(k)))));
			why = reason;
			if (loudApps.some(a => !letBe[a]) && Object.keys(letBe).length) { // the switch is on: these count too
				letBe = Object.assign({}, letBe, Object.fromEntries(loudApps.map(a => [a, true])));
				saveMine();
			}
			loud = ids;
		}
	}
	Timer { id: settle; interval: 650; onTriggered: root.decide() }
	Timer { id: letGo; interval: 1800; onTriggered: { root.loud = []; root.forgetLoud(); } }
	// not before the volumes are back up: until then free() still needs to know who played
	function forgetLoud(): void { if (!loud.length && depth === 0) { loudApps = []; why = ""; } }
	Timer { running: Settings.duckAuto && root.playing.length > 1; repeat: true; interval: 1000; onTriggered: root.decide() } // "since" ripens

	// ---- lowering and bringing back
	readonly property bool active: owner !== 0 || loud.length > 0 && !leaving
	readonly property real quiet: owner !== 0 ? 0.2 : Settings.duckLevel
	property real depth: active ? 1 : 0
	Behavior on depth { NumberAnimation { duration: 450; easing.type: Easing.InOutQuad } }
	function keeps(n: var): bool {
		if (aloneNode(n)) return true;
		// (awl's apps' streams carry no process id themselves: audiowatch.py takes their client's)
		if (owner !== 0) return Number(n.properties["application.process.id"]) === owner || playing.some(s => s.id === n.id && s.chain.includes(owner));
		return loud.includes(n.id) || loudApps.includes(nodeKey(n));
	}
	// playback streams (a stream's properties stay empty until it is tracked, so not picked by them)
	// (not the call after voice/call-echo.py: its app's own stream is there, it would count twice)
	readonly property var streams: Pipewire.nodes.values.filter(n => n.isStream && n.isSink && n.name !== "awl_call_out")
	// A stream's volume arrives only once it is tracked, and reads 0 until then: so they're tracked all
	// along (not just when lowering starts), and one not loaded yet is left alone (known())
	PwObjectTracker { objects: Settings.duckAuto || root.active || root.depth > 0 || root.restoring ? root.streams : [] }
	function known(n: var): bool { return n.ready && !!n.audio && n.audio.volumes.length > 0; }

	// Everything below by node id is about a stream that is there now: PipeWire gives an ended stream's id
	// to the next one, so it's all dropped with it (onStreamsChanged).
	property var kept: ({})    // node id → its own volume from before
	property var lastSet: ({}) // node id → the volume set here, to notice a slider moved
	property var wrote: ({})   // node id → when that was: a change shows a moment later, and that's not you
	property var seen: ({})    // node id → when it came
	property var fixed: ({})   // node id → past its start (settle()), its volume is its own
	property var objects: ({}) // node id → the stream it was then
	property int lowered: 0    // how many streams are lowered now

	// ---- your own say. It goes by app, not by stream: a player opens a new stream for each song or loop,
	// and a call for each time it reconnects.
	// app → the apps it isn't lowered for: you set its volume yourself while they played
	property var mine: ({})
	// The switch in the bar (DuckPill.qml): with anything in here, nothing is lowered. It holds the apps
	// that would have lowered something since it was switched, only to know when it's over. (It used to
	// spare the music from just the apps playing at that moment: Claude's next answer lowered it again.)
	property var letBe: ({})
	// `mine` holds until that app is really done, its last stream gone for `over` seconds: the call hung up,
	// the game closed. The switch, until all of its apps are. A pause, a quiet moment (Claude's sound goes
	// away between answers) or another window in front doesn't end them.
	property int over: Number(Quickshell.env("AWL_DUCK_OVER") || 300)
	property var gone: ({}) // app → when its last stream went
	function nodeKey(n: var): string {
		const p = n.properties;
		return String(p["application.name"] || p["node.name"] || p["application.process.binary"] || "").toLowerCase();
	}
	// everything that plays now, what lowers the others first
	function around(): var { return [...new Set(loudApps.concat(playing.filter(s => !own(s)).map(s => key(s))))]; }
	function free(n: var): bool {
		if (owner !== 0) return !!mine[nodeKey(n)]?.includes("#" + owner);
		const m = mine[nodeKey(n)];
		return !!m && loudApps.length > 0 && loudApps.every(a => m.includes(a));
	}
	// The volume of n was changed by you while it was lowered: that's its volume now, and it stays there
	function choose(n: var, v: real): void {
		const k = nodeKey(n), m = Object.assign({}, mine);
		if (!k) return;
		m[k] = [...new Set((m[k] ?? []).concat(owner !== 0 ? ["#" + owner] : around().filter(a => a !== k)))];
		for (const o of streams) {
			if (nodeKey(o) !== k || !(o.id in kept)) continue;
			if (o !== n && known(o)) put(o, v);
			delete kept[o.id];
			delete lastSet[o.id];
		}
		if (app(n)) { appOwn[app(n)] = v; delete left[app(n)]; keepApps(); }
		mine = m; // last: it looks at everything again
		saveMine();
		save();
	}
	// awl's own sliders say so (Controls.qml, MediaPage.qml); any other mixer's is noticed in apply()
	function byHand(n: var, v: real): void { if (n.id in kept) choose(n, v); }
	readonly property bool leaving: owner === 0 && Object.keys(letBe).length > 0
	// for the bar: something is lowered, or would be without the switch
	readonly property bool switchable: owner === 0 && loud.length > 0 && (leaving || lowered > 0)
	property string loudName: "" // the first of them, as it's called
	function toggleLetBe(): void {
		if (leaving) letBe = {};
		else if (loudApps.length) {
			const m = Object.assign({}, letBe);
			// not just what's loud now: with a game and a call, the one behind must not lower the music later
			const last = Math.max(...playing.filter(s => !own(s)).map(s => rank(s)));
			for (const a of loudApps.concat(playing.filter(s => !own(s) && rank(s) < last).map(s => key(s)))) m[a] = true;
			letBe = m;
		}
		saveMine();
	}
	Timer {
		running: Object.keys(root.mine).length + Object.keys(root.letBe).length > 0
		repeat: true
		interval: Math.min(3000, root.over * 250)
		onTriggered: root.sweep()
	}
	function sweep(): void {
		const here = streams.map(n => nodeKey(n)), now = Date.now(), waiting = {};
		for (const a of new Set(Object.keys(letBe).concat(...Object.values(mine))))
			if (!(a.startsWith("#") ? a === "#" + owner : here.includes(a))) waiting[a] = gone[a] ?? now;
		gone = waiting;
		const done = a => a in waiting && now - waiting[a] >= over * 1000;
		const m = {}, held = Object.keys(letBe);
		for (const k in mine) { const rest = mine[k].filter(a => !done(a)); if (rest.length) m[k] = rest; }
		const mineEnds = JSON.stringify(m) !== JSON.stringify(mine), switchEnds = held.length > 0 && held.every(done);
		if (mineEnds) mine = m;
		if (switchEnds) letBe = {};
		if (mineEnds || switchEnds) saveMine();
	}
	// kept while you're logged in, so the shell restarting doesn't forget them
	FileView {
		id: mineStore
		path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-duck-mine.json"
		printErrors: false
		atomicWrites: true
		blockLoading: true
		Component.onCompleted: { try { const o = JSON.parse(text() || "{}"); root.mine = o.mine ?? {}; root.letBe = o.letBe ?? {}; } catch (e) {} }
	}
	function saveMine(): void { mineStore.setText(JSON.stringify({ mine: mine, letBe: letBe })); }

	// app → its own volume, past its streams. A short sound that ends while lowered has its lowered
	// volume saved by WirePlumber and given to the app's next sound; lowered again from there, it
	// went down to nothing (Audio Labs' playback, 0.0001). Its own volume comes from here instead.
	property var appOwn: ({})
	property var left: ({}) // app → the volume set here last while it was lowered: what WirePlumber may have saved
	// kept for good (a sound's saved volume outlives a restart), in awl's state folder
	FileView {
		id: appStore
		path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/awl/duck-apps.json"
		printErrors: false
		atomicWrites: true
		blockLoading: true
		Component.onCompleted: { try { root.appOwn = JSON.parse(text() || "{}") ?? {}; } catch (e) { root.appOwn = {}; } }
	}
	Timer { id: keepLater; interval: 400; onTriggered: appStore.setText(JSON.stringify(root.appOwn)) }
	function keepApps(): void { keepLater.restart(); }
	function app(n: var): string { return n.properties["application.name"] ?? ""; }
	function put(n: var, v: real): void {
		if (Math.abs(n.audio.volume - v) <= 0.0005) return;
		n.audio.volume = v;
		wrote[n.id] = Date.now();
	}
	onDepthChanged: { apply(); forgetLoud(); }
	onLoudChanged: apply()
	onMineChanged: apply()
	onStreamsChanged: {
		const ids = {}, now = Date.now();
		for (const n of streams) ids[n.id] = n;
		const had = Object.keys(kept).length;
		for (const about of [kept, lastSet, wrote, seen, fixed]) for (const id in about) if (!ids[id] || ids[id] !== objects[id]) delete about[id];
		for (const n of streams) if (!(n.id in seen)) seen[n.id] = now;
		objects = ids;
		if (Object.keys(kept).length < had) save(); // or a restart would wait for a stream that's gone
		young.restart();
	}
	// A new stream is left a moment first: WirePlumber is still giving it the volume it remembers
	Timer { id: young; interval: 350; onTriggered: { root.apply(); if (root.streams.some(n => !(n.id in root.fixed))) restart(); } }
	// Past that moment, the volume a stream has as its own: what it started with, or its app's own volume
	// when that was one it had been lowered to. NaN: not yet
	function settled(n: var): real {
		if (n.id in fixed) return n.audio.volume;
		if (Date.now() - (seen[n.id] ?? 0) < 300) return NaN;
		fixed[n.id] = true;
		const own = appOwn[app(n)], v = n.audio.volume, l = left[app(n)];
		if (own !== undefined && Math.abs(v - own) < 0.006) return own; // it, but for rounding
		if (own === undefined || aloneNode(n) || v >= own) return v;
		return v < own * Math.max(quiet, 0.2) + 0.01 || l !== undefined && Math.abs(v - l) < 0.03 ? own : v;
	}
	// You (or the app) changed a volume while nothing was lowered: that's the app's own from then on
	Instantiator {
		model: root.streams
		delegate: Connections {
			required property var modelData
			target: modelData.audio
			function onVolumesChanged() { noteLater.restart(); }
		}
	}
	Timer {
		id: noteLater
		interval: 800 // past the volumes set here
		onTriggered: {
			if (root.depth > 0 || root.restoring) return;
			for (const n of root.streams) {
				const a = root.app(n);
				if (!a || !root.known(n) || !(n.id in root.fixed) || Math.abs((root.appOwn[a] ?? -1) - n.audio.volume) < 0.006) continue;
				root.appOwn[a] = n.audio.volume;
				delete root.left[a];
				root.keepApps();
			}
		}
	}
	function apply(): void {
		if (restoring) return; // the volumes from before a restart come first
		const factor = 1 - depth * (1 - quiet);
		let changed = false;
		for (const n of streams) {
			if (!known(n)) continue;
			const id = n.id;
			if (!(id in kept)) {
				const own = settled(n);
				if (isNaN(own)) continue;
				if (depth <= 0 || keeps(n) || free(n)) { put(n, own); continue; }
				kept[id] = own;
				if (app(n) && appOwn[app(n)] !== own) { appOwn[app(n)] = own; keepApps(); }
				changed = true;
			} else if (depth <= 0 || keeps(n) || free(n)) {
				put(n, kept[id]);
				delete kept[id];
				delete lastSet[id];
				delete left[app(n)];
				changed = true;
				continue;
			} else if (id in lastSet && Date.now() - (wrote[id] ?? 0) > 700 && Math.abs(n.audio.volume - lastSet[id]) > 0.02) {
				choose(n, n.audio.volume); // changed by hand meanwhile
				continue;
			}
			const to = kept[id] * factor;
			if (Math.abs((lastSet[id] ?? -1) - to) > 0.0005) { put(n, to); lastSet[id] = to; left[app(n)] = to; }
		}
		lowered = Object.keys(kept).length;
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
				if (was.serial === root.serial(n) && typeof was.volume === "number") { root.fixed[n.id] = true; root.put(n, was.volume); }
				delete root.toRestore[String(n.id)];
			}
			if (!Object.keys(root.toRestore).length || ++tries > 10) { stop(); root.restoring = false; root.toRestore = {}; root.apply(); root.save(); }
		}
	}
	Component.onDestruction: { // leaving: everything back up
		for (const n of streams) if (known(n) && n.id in kept) n.audio.volume = kept[n.id];
	}
}
