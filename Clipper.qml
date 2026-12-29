pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick

// Clipper: what it is doing, for the bar at the top of the border, the recording pill at the top
// right and the picker over the screen. The work is done by scripts/clipper.py.
Singleton {
	id: root

	// ---- the bar
	// Print holds the screen still, then opens the bar on a picture of a box, already drawing:
	// drag a box (or click a window) and it is taken at once. Screen takes the whole screen with Capture.
	property string screen: ""       // the screen whose border shows the bar; "" = closed
	property string kind: "picture"  // picture or video
	property string area: "box"      // screen, box or window
	readonly property bool open: screen !== ""
	property int opening: 0          // counts openings, so a late answer for a closed one is dropped
	function toggle(on: string): void {
		if (recording) { stop("Print, or Clipper opened, while recording"); return; } // Print while recording stops it
		if (open || holding) { close(); return; }
		kind = "picture";
		area = "box";
		holding = true;
		freezeOn = on;
		freezeSoon.restart(); // a frame later: the mic and camera dots leave the screen first
		ask("status", {}, m => root.tools = m.tools ?? {});
	}
	property string freezeOn: ""
	Timer {
		id: freezeSoon
		interval: 60
		onTriggered: {
			const on = root.freezeOn;
			const mine = ++root.opening;
			root.ask("freeze", { output: on }, m => {
				if (mine !== root.opening || !root.holding) return;
				root.holding = false;
				root.still = m.error ? "" : "file://" + m.path + "?" + Date.now();
				root.screen = on;
			});
		}
	}
	// A picture or recording is being taken of the screen: the mic and camera dots stay out of it
	// (PrivacyDots.qml). The replay buffer, always on if it's turned on, doesn't count.
	property bool shooting: false
	readonly property bool capturing: holding || shooting || recording
	// Started as an app (app search, the dock): the start menu closes first, so the still picture
	// is taken of the screen without it.
	function fromApp(): void {
		if (open || recording) return;
		Ui.closeMenu();
		appWait.start();
	}
	Timer { id: appWait; interval: Theme.ms(450) + 60; onTriggered: root.toggle(Hyprland.focusedMonitor?.name ?? Quickshell.screens[0].name) }
	property bool holding: false     // the still picture is being taken
	function close(): void { screen = ""; holding = false; }

	// ---- picking a box or window: while the bar is open on Box or Window
	readonly property string picking: open && area !== "screen" ? screen : ""
	property string still: ""        // the screen as it was when Print was pressed (pictures are cut from it)
	property var monitor: Hyprland.monitors.values.find(m => m.name === (screen || Hyprland.focusedMonitor?.name))
	readonly property real monitorScale: monitor?.lastIpcObject?.scale ?? 1
	readonly property int screenHeight: monitor?.height ?? 1080

	// ---- recording
	property bool recording: false
	property bool paused: false
	function pause(): void { ask("pause", {}, a => root.paused = !!a.paused); }
	property string recName: ""
	property real seconds: 0
	property real size: 0
	property bool discord: false
	property real limitMB: 20
	readonly property bool overLimit: discord && size > limitMB * 1000 * 1000
	property string busy: ""         // "Making it fit Discord", while the recording is finished
	property real busyPart: 0
	property bool replayOn: false
	property var tools: ({})
	property string message: ""
	function say(text: string): void { message = text; quiet.restart(); }
	Timer { id: quiet; interval: 4000; onTriggered: root.message = "" }

	// Capture: the whole screen (Box and Window take theirs as soon as they are picked)
	function capture(): void { take({}, ""); }
	// A box or window (in the screen's own coordinates), or {} for the whole screen
	function take(where: var, onScreen: string): void {
		const on = onScreen || screen || Hyprland.focusedMonitor?.name || "";
		const m = Hyprland.monitors.values.find(x => x.name === on);
		const req = Object.assign({ output: on, area: where.w ? area : "screen", scale: m?.lastIpcObject?.scale ?? 1, ox: m?.x ?? 0, oy: m?.y ?? 0 }, where);
		const frozen = kind === "picture" && still !== "";
		if (frozen) req.from = still.replace("file://", "").split("?")[0];
		req.kind = kind;
		close();
		pending = req;
		if (frozen) go(); else wait.start(); // the bar and the picker leave the screen first
	}
	property var pending: null
	property string audioFrom: "" // a PipeWire source to record the sound from instead (the Record tab's mixer)
	// A recording started in Clipper's app (its Record tab) opens there when it's done, not in the review window
	property bool fromApp: false
	property string lastPath: "" // the last recording made from the app, once it's done
	property string lastError: "" // or why it came to nothing
	// From the Record tab: a box of a screen (its own coordinates; w 0 = all of it), recorded at once
	function recordArea(on: string, x: real, y: real, w: real, h: real, audio: string): void {
		if (recording) return;
		kind = "video";
		area = w > 0 ? "box" : "screen";
		still = "";
		audioFrom = audio;
		fromApp = true;
		lastError = "";
		take(w > 0 ? { x: x, y: y, w: w, h: h } : {}, on);
	}
	Timer { id: wait; interval: Theme.ms(420) + 80; onTriggered: root.go() }
	function go(): void {
		const req = pending;
		pending = null;
		if (!req) return;
		if (req.kind === "picture") {
			shooting = !req.from; // cut from the still picture, nothing new is taken of the screen
			ask("shot", req, a => { root.shooting = false; if (a.error) root.say(a.error); else root.review(a.path); });
			return;
		}
		req.mic = ClipSettings.get("mic");
		req.sound = ClipSettings.get("sound");
		if (req.audio === undefined && audioFrom) req.audio = audioFrom; // Clipper's sound mixer (Record tab)
		audioFrom = ""; // only for this one
		ask("start", req, a => {
			if (a.error) { root.say(a.error); if (root.fromApp) root.lastError = a.error; root.fromApp = false; return; }
			root.recording = true;
			root.recName = a.name.replace(/\.mp4$/, "");
			root.seconds = 0;
			root.size = 0;
			root.discord = a.discord;
			root.limitMB = a.limit;
			root.pillOpen = true;
			fold.restart();
		});
	}
	function stop(why: string): void {
		console.log("Clipper: stop asked:", why || "(no reason given)");
		console.trace();
		ask("stop", { why: why || "" }, () => {});
	}
	function clip(): void {
		close();
		ask("clip", {}, a => { if (a.error) root.say(a.error); else root.busy = "Saving the last " + ClipSettings.get("replaySeconds") + " seconds"; });
	}

	// The recording pill: open for a moment, then just the dot (a click opens it again)
	property bool pillOpen: true
	Timer { id: fold; interval: 2200; onTriggered: root.pillOpen = false }
	function showPill(): void { pillOpen = true; fold.restart(); }

	// A picture or recording to look over: Clipper's review window
	function review(path: string): void {
		Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("ClipperReview.qml")], environment: { AWL_CLIP: path, PIPEWIRE_PROPS: '{ application.name = "Clipper" node.name = "awl-clipper" application.icon-name = "awl-clipper" }' } });
	}

	// Keeping the last seconds ready follows the setting (and restarts when what it records changes)
	readonly property string replayWish: JSON.stringify([ClipSettings.get("replay") && !Mode.replayOff, ClipSettings.get("replaySeconds"), ClipSettings.get("replayFps"),
		ClipSettings.get("kbps"), ClipSettings.get("mic"), ClipSettings.get("replayMic"), ClipSettings.get("sound"), ClipSettings.get("cursor"), Hyprland.focusedMonitor?.name ?? ""])
	onReplayWishChanged: replayTimer.restart()
	Timer {
		id: replayTimer
		interval: 1500
		onTriggered: if (engine.ready) root.ask(ClipSettings.get("replay") && !Mode.replayOff ? "replay-on" : "replay-off", { output: Hyprland.focusedMonitor?.name ?? "" }, m => root.replayOn = !!m.on)
	}

	// ---- talking to scripts/clipper.py
	property int next: 1
	property var waiting: ({})
	function ask(cmd: string, args: var, answer: var): void {
		const req = Object.assign({ cmd: cmd, id: next++ }, args ?? {});
		if (answer) waiting[req.id] = answer;
		engine.write(JSON.stringify(req) + "\n");
	}
	Process {
		id: engine
		property bool ready: false
		command: ["python3", Quickshell.shellPath("scripts/clipper.py"), "serve"]
		running: true
		stdinEnabled: true
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (m.t === "ready") { engine.ready = true; replayTimer.restart(); }
				else if (m.t === "rec") { root.seconds = m.seconds; root.size = m.size; root.paused = m.paused; }
				else if (m.t === "stopped") { root.recording = false; root.paused = false; root.busy = root.discord ? "Finishing" : ""; }
				else if (m.t === "busy") { root.busy = m.words; root.busyPart = m.part; }
				else if (m.t === "done") {
					root.busy = "";
					if (m.error) { root.say(m.error); if (root.fromApp) root.lastError = m.error; }
					else if (root.fromApp) root.lastPath = m.path;
					else root.review(m.path);
					root.fromApp = false;
				}
				else if (m.id !== undefined && root.waiting[m.id]) {
					const answer = root.waiting[m.id];
					delete root.waiting[m.id];
					answer(m);
				}
			}
		}
		onExited: { ready = false; root.recording = false; restart.start(); }
		property Timer restart: Timer { interval: 2000; onTriggered: engine.running = true }
	}
}
