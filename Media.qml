pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import QtQuick

// What is playing, for the island (Island.qml) and the top panel's Media tab (MediaPage.qml):
// apps' media players (MPRIS; Flare has one for its music and one for each tab that plays), but never a wallpaper's (Wallpaper Engine and the like:
// scripts/media.py looks at who runs each player). The one that started playing last wins; a
// paused one stays a minute (on the island five seconds), or while the island is hovered. A triple click on the island's
// picture hides it for that track; another track, or the same one started over, brings it back.
Singleton {
	id: root
	property var known: ({})    // dbus name → { pid, pids, wallpaper }, once looked up
	property var playedAt: ({}) // dbus name → when it last started playing
	property var pausedAt: ({}) // dbus name → when it last stopped playing
	property string held: ""    // the player the hovered island shows: it stays while paused
	readonly property int linger: 60000
	readonly property int islandLinger: 5000
	// How long it has been paused. (Just now, when it isn't written down yet)
	function pausedFor(p: var): real {
		const at = pausedAt[p.dbusName] ?? 0;
		return at < (playedAt[p.dbusName] ?? 0) ? 0 : Date.now() - at;
	}

	readonly property var players: Mpris.players.values.filter(p => {
		const k = root.known[p.dbusName];
		return k && !k.wallpaper && !root.looksLikeWallpaper(p);
	})
	function looksLikeWallpaper(p: var): bool {
		return /wallpaper|mpvpaper|hidamari|komorebi/i.test([p.identity, p.desktopEntry, p.dbusName].join(" "));
	}

	property int tick: 0 // a paused player's minute, or its time on the island, is up
	readonly property var current: {
		tick;
		const playing = players.filter(p => p.isPlaying);
		const latest = (a, b) => (playedAt[b.dbusName] ?? 0) - (playedAt[a.dbusName] ?? 0);
		if (playing.length > 0) return playing.sort(latest)[0];
		const paused = players.filter(p => p.playbackState === MprisPlaybackState.Paused
			&& (p.dbusName === held || pausedFor(p) < linger));
		return paused.sort(latest)[0] ?? null;
	}

	// Hidden for one track
	property string hiddenKey: ""
	function keyOf(p: var): string {
		return p ? [p.dbusName, p.trackTitle, p.trackArtist, p.trackAlbum, p.metadata?.["mpris:trackid"] ?? ""].join("\n") : "";
	}
	readonly property string currentKey: keyOf(current)
	onCurrentKeyChanged: if (currentKey !== "" && currentKey !== hiddenKey) hiddenKey = ""
	// What the island shows: paused, only for a few seconds, or until a moment after the pointer leaves it
	readonly property var shown: {
		tick;
		if (!current || currentKey === hiddenKey) return null;
		return current.isPlaying || current.dbusName === keeps || pausedFor(current) < islandLinger ? current : null;
	}
	property string keeps: "" // `held`, and a moment longer
	Timer { id: letGo; interval: 1500; onTriggered: root.keeps = root.held }
	function hide(p: var): void { hiddenKey = keyOf(p); }

	// ---- The top panel's Media tab: the player picked there, else the one the island would
	// show, else any. Picking "" goes back to that. "builtin:sp" and "builtin:yt": the built-in
	// Spotify and YouTube Music (SpotifyView, YouTubeView); those are remembered (Settings.mediaSource). ----
	property string chosen: "" // this session's pick; "auto" for the newest
	readonly property string picked: chosen === "auto" ? "" : chosen !== "" ? chosen : Settings.mediaSource
	function pick(value: string): void {
		chosen = value === "" ? "auto" : value;
		Settings.set("mediaSource", value.startsWith("builtin:") ? value : "");
	}
	readonly property var panel: players.find(p => p.dbusName === picked) ?? current ?? players[0] ?? null

	// Where a player is in its song, in seconds. MPRIS players say where they were and when, and are
	// counted on from there; one that starts its song over by itself (on repeat) without saying so
	// would seem to run on past the end: then it is counted from the start again.
	function placeOf(p: var): real {
		if (!p?.positionSupported) return 0;
		const at = Math.max(0, p.position), length = p.length || 0;
		if (length <= 0) return at;
		if (at <= length + 1) return Math.min(at, length);
		return p.loopState === MprisLoopState.Track ? at % length : length;
	}
	// The app's name and icon, as its desktop file has them
	function entryOf(p: var): var { return p?.desktopEntry ? Apps.find(p.desktopEntry) : null; }
	function appName(p: var): string {
		if (!p) return "";
		if (p.desktopEntry === "awl-flare" && p.identity) return p.identity; // "Flare Music", or "Flare" for a tab
		return entryOf(p)?.name || p.identity || p.desktopEntry || p.dbusName.replace(/^org\.mpris\.MediaPlayer2\./, "").split(".")[0];
	}
	function appIcon(p: var): string {
		const entry = entryOf(p);
		if (entry && Apps.own[entry.id]) return Apps.iconOf(entry.id); // your own icon for it
		return entry?.icon ? Apps.icon(entry.icon) : p?.desktopEntry ? Apps.icon(p.desktopEntry) : "";
	}
	// Its sound streams in PipeWire: those of its processes, or named after it (a sandboxed app
	// reports other process ids, but names itself)
	function streamsOf(p: var): var {
		if (!p) return [];
		const k = known[p.dbusName];
		const pids = k?.pids ?? [];
		const names = [p.desktopEntry, p.identity, k?.name].filter(n => n).map(n => String(n).toLowerCase());
		return Pipewire.nodes.values.filter(n => {
			if (!n.isStream || !n.isSink) return false; // playback (properties are empty until tracked)
			const q = n.properties;
			if (pids.includes(Number(q["application.process.id"]))) return true;
			return [q["pipewire.access.portal.app_id"], q["application.id"], q["application.process.binary"], q["application.name"]]
				.some(v => v && names.includes(String(v).toLowerCase()));
		});
	}

	// ---- Who each player is ----
	function lookUp(p: var): void {
		const name = p.dbusName;
		if (!name || known[name] || asking[name]) return;
		asking[name] = true;
		whoJob.createObject(root, { name: name }).running = true;
	}
	property var asking: ({})
	Component {
		id: whoJob
		Process {
			id: job
			property string name
			command: ["python3", Quickshell.shellPath("scripts/media.py"), "who", name]
			property var answer: ({ pid: 0, pids: [], wallpaper: false })
			stdout: SplitParser { onRead: line => { try { job.answer = JSON.parse(line); } catch (e) {} } }
			onExited: {
				const k = Object.assign({}, root.known);
				k[job.name] = job.answer;
				root.known = k;
				delete root.asking[job.name];
				job.destroy();
			}
		}
	}

	function stamp(p: var): void {
		const t = Object.assign({}, p.isPlaying ? playedAt : pausedAt);
		t[p.dbusName] = Date.now();
		if (p.isPlaying) playedAt = t; else pausedAt = t;
		if (!p.isPlaying) { minute.restart(); few.restart(); }
	}
	Timer { id: minute; interval: root.linger + 100; onTriggered: root.tick++ }
	Timer { id: few; interval: root.islandLinger + 50; onTriggered: root.tick++ }
	onHeldChanged: {
		if (held !== "") { letGo.stop(); keeps = held; }
		else { letGo.restart(); minute.restart(); }
	}

	Instantiator {
		model: Mpris.players
		delegate: Connections {
			required property var modelData
			target: modelData
			property int was: modelData.playbackState
			Component.onCompleted: { root.lookUp(modelData); root.stamp(modelData); }
			function onPlaybackStateChanged() {
				// played again from the start: a track hidden by a triple click comes back
				if (was === MprisPlaybackState.Stopped && modelData.playbackState === MprisPlaybackState.Playing
					&& root.keyOf(modelData) === root.hiddenKey) root.hiddenKey = "";
				was = modelData.playbackState;
			}
			function onIsPlayingChanged() { root.stamp(modelData); }
		}
	}

	// ---- The windows it plays in: those of the player's own process, or of what started it (a
	// browser's helper); failing that, the app's by name ----
	function windowsOf(p: var): var {
		if (!p) return [];
		const k = known[p.dbusName];
		const windows = Hyprland.toplevels.values;
		const pids = k?.pids ?? [];
		const mine = windows.filter(t => pids.includes(t.lastIpcObject?.pid));
		if (mine.length > 0) return mine;
		const names = [p.desktopEntry, p.identity, k?.name].filter(n => n).map(n => String(n).toLowerCase());
		return windows.filter(t => {
			const cls = String(t.lastIpcObject?.class ?? t.wayland?.appId ?? "").toLowerCase();
			return cls !== "" && names.some(n => cls === n || cls.includes(n) || n.includes(cls));
		});
	}
	// Whether it plays in this window (the island stays away while that one is in front)
	function playsIn(p: var, window: var): bool { return window !== null && window !== undefined && windowsOf(p).includes(window); }

	// ---- The island's click on the picture: to the app it plays in ----
	function raise(p: var): void {
		if (!p) return;
		Hyprland.refreshToplevels();
		const found = windowsOf(p)[0];
		if (found?.wayland) {
			Windows.focus(found.wayland, false);
			if (/^awl-(flare$|web-)/.test(p.desktopEntry) && p.canRaise) p.raise(); // Flare also goes to the tab that plays
			return;
		}
		if (p.canRaise) return p.raise();
		const entry = p.desktopEntry ? DesktopEntries.byId(p.desktopEntry) : null;
		if (entry) entry.execute();
	}
}
