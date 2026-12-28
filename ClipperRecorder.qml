import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick
import QtMultimedia
import Quickshell.Widgets

// Clipper's Record tab: a simple OBS. In the middle, the screen live, as it will be recorded: the
// whole screen, a window, or a box drawn on it, with the scene's other sources on top where you put
// them. On the right, the properties of whatever is picked: click a source, a scene, a sound or the
// screen, and change it there. Along the bottom, divided up: the record button and the time, over
// three parts: scenes (each its own set of sources and where they sit; switching while recording
// changes what's shown live), the sources there are on the computer right now (the screen, each
// camera, each open window), each on or off in the scene, and the mixer: every sound, with a meter
// and a fader each (ClipperMixer.qml, scripts/clipper-mix.py).
//
// The recording itself is the shell's Clipper (Clipper.qml through `ipc call clipper recordArea`),
// done by gpu-screen-recorder, which records what is on the screen. So a scene's sources (cameras,
// other windows) are put on the screen itself while recording (windows of their own, over
// everything, that clicks pass through: ClipperCamScreen.qml), and what is kept out of the recording
// (the island, notifications, the mic pop-up) is kept off the screen while it records. This window
// stays open, showing it live; if it's in what's recorded, it's recorded too, so switch away from it.
//
// When a recording made here is done, it opens here (not in the review window the quick bar's
// recordings open in): the sources and the mixer give way to its timeline, with pictures along it,
// and its sound line (ClipperTake.qml). Editing comes later.
Item {
	id: root
	signal away(on: bool)          // this window should leave the screen, or come back
	signal finished(path: string)  // a recording is done, or one was deleted: Projects looks again
	property bool hidden: false    // the window is off the screen (it steps aside while recording)

	// ---- the screen recorded: the one this window is on (else the focused one)
	readonly property var monitor: Hyprland.focusedMonitor ?? Hyprland.monitors.values[0] ?? null
	readonly property var mon: monitor?.lastIpcObject ?? ({})
	readonly property real scale: mon.scale ?? 1
	readonly property real screenW: (mon.width ?? 1920) / scale // in the layout's own units
	readonly property real screenH: (mon.height ?? 1080) / scale
	readonly property var shellScreen: Quickshell.screens.find(s => s.name === monitor?.name) ?? Quickshell.screens[0] ?? null

	// ---- what is recorded: screen, window or box; the box and the window in the screen's units
	readonly property string target: ClipSettings.get("recTarget") ?? "screen"
	onTargetChanged: if (target === "window") Hyprland.refreshToplevels()
	property var box: ClipSettings.get("recBox") ?? ({ x: 0.2, y: 0.2, w: 0.6, h: 0.6 }) // shares of the screen
	property string windowAddress: ""
	readonly property var windows: {
		const ws = mon.activeWorkspace?.id;
		return Hyprland.toplevels.values.map(t => t.lastIpcObject).filter(o => o && o.at && o.size && o.workspace?.id === ws
			&& !o.hidden && o.mapped !== false && o["class"] !== "awl-clipper");
	}
	// Every window on this screen, on any workspace, for the list to pick from: the ones showing first
	readonly property var allWindows: {
		const ws = mon.activeWorkspace?.id;
		return Hyprland.toplevels.values.map(t => t.lastIpcObject).filter(o => o && o.at && o.size && o.mapped !== false
			&& o["class"] && o["class"] !== "awl-clipper" && (mon.id === undefined || o.monitor === undefined || o.monitor === mon.id))
			.sort((a, b) => (a.workspace?.id === ws ? 0 : 1) - (b.workspace?.id === ws ? 0 : 1) || (a.workspace?.id ?? 0) - (b.workspace?.id ?? 0) || (a.focusHistoryID ?? 0) - (b.focusHistoryID ?? 0));
	}
	readonly property var pickedWindow: allWindows.find(w => w.address === windowAddress) ?? null
	readonly property var pickedToplevel: Hyprland.toplevels.values.find(t => t.lastIpcObject?.address === windowAddress)?.wayland ?? null
	function windowName(w: var): string { return Apps.find(w["class"])?.name || Apps.nameOf(w["class"]); }
	// The recorded area, in the screen's units: {x, y, w, h}
	readonly property var area: {
		if (target === "box") return { x: box.x * screenW, y: box.y * screenH, w: Math.max(16, box.w * screenW), h: Math.max(16, box.h * screenH) };
		if (target === "window" && pickedWindow)
			return { x: pickedWindow.at[0] - (mon.x ?? 0), y: pickedWindow.at[1] - (mon.y ?? 0), w: pickedWindow.size[0], h: pickedWindow.size[1] };
		return { x: 0, y: 0, w: screenW, h: screenH };
	}
	readonly property bool ready: target !== "window" || pickedWindow !== null
	// What the preview shows, in the screen's units: a picked window fills it (only what's recorded,
	// black bars if its shape isn't the preview's); else the whole screen, to draw a box on or see it all
	readonly property var view: target === "window" && pickedWindow ? area : ({ x: 0, y: 0, w: screenW, h: screenH })
	Component.onCompleted: Hyprland.refreshToplevels()

	property bool shown: true // the Record tab is open (ClipperAppView)

	// ---- the sources there are right now: the screen (what's recorded), each camera, each open window
	MediaDevices { id: devices }
	readonly property var cameras: {
		const all = devices.videoInputs;
		const usual = all.filter(c => !/\bIR\b|infrared/i.test(c.description)); // the face-unlock one only if it's all there is
		return usual.length ? usual : all;
	}
	readonly property var camDevice: cameras[0] ?? null
	readonly property var openWindows: {
		const seen = {}, out = [];
		for (const t of Hyprland.toplevels.values) {
			const o = t.lastIpcObject;
			if (!o || !o.address || !o["class"] || o["class"] === "awl-clipper" || o.mapped === false || seen[o["class"]]) continue;
			seen[o["class"]] = true;
			out.push(o);
		}
		return out;
	}
	Timer { interval: 3000; repeat: true; running: root.shown && !root.hidden; onTriggered: Hyprland.refreshToplevels() }
	// The first is what's recorded underneath: the screen, or the window or box of it picked in "What to record"
	readonly property var sources: [{ key: "screen", kind: target === "window" && pickedWindow ? "window" : "screen",
			name: target === "window" && pickedWindow ? windowName(pickedWindow) : target === "box" ? "Box of the screen" : "Screen",
			detail: target === "window" && pickedWindow ? "What's recorded" : (monitor?.name ?? "") }]
		.concat(cameras.map(c => ({ key: "cam:" + c.description, kind: "camera", name: c.description || "Camera", detail: "Camera" })))
		.concat(openWindows.filter(w => !(target === "window" && w.address === windowAddress)) // the one recorded is the first row already
			.map(w => ({ key: "win:" + w["class"], kind: "window", name: w.title || w["class"], detail: w["class"],
			address: w.address, aspect: w.size && w.size[1] > 0 ? w.size[0] / w.size[1] : 16 / 9 })))
	function sourceOf(key: string): var { return sources.find(s => s.key === key) ?? null; }
	function iconOf(kind: string): string { return kind === "camera" ? "camera" : kind === "window" ? "window" : "screen"; }

	// ---- scenes: each its own set of sources and where they sit; one is on at a time
	// ("scenes": [{name, items: {key: {on, x, y, size, shape}}}], "scene": which). x and y are the
	// source's middle and size its width, as shares of what's recorded.
	readonly property var scenes: {
		const s = ClipSettings.get("scenes");
		return Array.isArray(s) && s.length ? s : [{ name: "Main", items: firstItems }];
	}
	// Before there were scenes: the one camera, if it was on
	readonly property var firstItems: {
		const o = {};
		if (ClipSettings.get("camOn") && camDevice)
			o["cam:" + camDevice.description] = { on: true, x: ClipSettings.get("camX"), y: ClipSettings.get("camY"), size: ClipSettings.get("camSize"), shape: ClipSettings.get("camShape") };
		return o;
	}
	readonly property int sceneAt: Math.max(0, Math.min(scenes.length - 1, ClipSettings.get("scene") ?? 0))
	readonly property var scene: scenes[sceneAt]
	function editScenes(change: var): void {
		const list = JSON.parse(JSON.stringify(scenes));
		change(list);
		ClipSettings.set("scenes", list);
	}
	function pickScene(i: int): void { ClipSettings.set("scene", i); picked = "scene"; }
	function addScene(): void {
		let n = scenes.length + 1;
		while (scenes.some(s => s.name === "Scene " + n)) n++;
		editScenes(list => list.push({ name: "Scene " + n, items: {} }));
		pickScene(scenes.length - 1);
	}
	function renameScene(i: int, name: string): void { if (name.trim()) editScenes(list => list[i].name = name.trim()); }
	function deleteScene(i: int): void {
		if (scenes.length < 2) return;
		editScenes(list => list.splice(i, 1));
		ClipSettings.set("scene", Math.max(0, Math.min(sceneAt > i ? sceneAt - 1 : sceneAt, scenes.length - 1)));
	}
	function defaultsFor(key: string): var {
		if (key === "screen") return { on: true };
		return key.startsWith("cam:") ? { on: false, x: 0.84, y: 0.8, size: 0.26, shape: "rounded" } : { on: false, x: 0.72, y: 0.3, size: 0.4, shape: "rounded" };
	}
	function itemOf(key: string): var {
		const it = scene?.items?.[key];
		return it ? Object.assign({}, defaultsFor(key), it) : null;
	}
	function setItem(key: string, changes: var): void {
		editScenes(list => {
			const sc = list[sceneAt];
			sc.items = sc.items ?? {};
			sc.items[key] = Object.assign({}, defaultsFor(key), sc.items[key] ?? {}, changes);
		});
	}
	// The scene's sources that are on, and there right now
	readonly property var activeKeys: sources.filter(s => s.key !== "screen" && itemOf(s.key)?.on).map(s => s.key)
	// The screen is a source like the rest: off, the scene is only its other sources, on black. Since
	// what's recorded is the screen, the screen is covered with black while it records then
	// (ClipperBackdrop.qml), under the scene's sources.
	readonly property bool screenOn: itemOf("screen")?.on ?? true
	readonly property bool live: starting || recording
	Loader {
		id: backdrop
		active: !root.screenOn && root.live
		source: active ? "ClipperBackdrop.qml" : ""
		onLoaded: {
			item.screen = Qt.binding(() => root.shellScreen);
			item.rect = Qt.binding(() => root.area);
			root.restack = true; // the sources' windows again, so they're over it
			restackDone.restart();
		}
	}
	property bool restack: false
	Timer { id: restackDone; interval: 60; onTriggered: root.restack = false }

	// A source being dragged or sized on the preview: shown at once, saved when let go
	property var dragging: null // {key, x, y, size}
	function placeOf(key: string): var {
		const it = itemOf(key) ?? defaultsFor(key);
		return dragging && dragging.key === key ? Object.assign({}, it, dragging) : it;
	}
	function aspectOf(key: string, it: var): real {
		if (it.shape === "circle") return 1;
		return key.startsWith("cam:") ? 16 / 9 : (sourceOf(key)?.aspect ?? 16 / 9);
	}
	// A source's box in the area's units
	function rectOf(key: string, a: var): var {
		const it = placeOf(key);
		const w = Math.min(a.w, it.size * a.w), h = Math.min(a.h, w / aspectOf(key, it));
		const cx = it.x * a.w, cy = it.y * a.h;
		return { x: Math.max(0, Math.min(a.w - w, cx - w / 2)), y: Math.max(0, Math.min(a.h - h, cy - h / 2)), w: w, h: h };
	}

	// ---- what is picked, for the properties on the right: "screen", "scene", a source's key, or "audio:" and a sound's key
	property string picked: "screen"
	readonly property string panel: take !== "" ? "take"
		: picked === "scene" ? "scene"
		: picked.startsWith("audio:") ? (mixer.find(picked.slice(6)) ? "audio" : "screen")
		: picked.startsWith("cam:") || picked.startsWith("win:") ? (sourceOf(picked) ? "item" : "screen")
		: "screen"

	// ---- recording
	property bool recording: false
	property bool paused: false
	property real seconds: 0
	property bool finishing: false   // stopped; waiting for the file to be done
	property int finishedAt: 0
	property string pathBefore: ""   // Clipper's last recording from here, before this one
	property string errorBefore: ""  // and the last trouble, so only a new one counts
	property real size: 0
	property string busy: ""
	property bool starting: false
	property var pauses: [] // [seconds] where it was paused, for the timeline
	property string trouble: "" // why the last recording came to nothing, beside the button for a while
	onTroubleChanged: if (trouble) troubleGone.restart()
	Timer { id: troubleGone; interval: 15000; onTriggered: root.trouble = "" }
	function start(): void {
		if (recording || starting || !ready) return;
		starting = true;
		trouble = "";
		if (target === "window" && windowAddress)
			Quickshell.execDetached(["hyprctl", "dispatch", `hl.dsp.focus({ window = "address:${windowAddress}" })`]);
		goSoon.restart();
	}
	Timer {
		id: goSoon
		interval: root.activeKeys.length || !root.screenOn ? 1200 : 500 // the scene's sources on the screen first
		onTriggered: {
			const a = root.area, full = root.target === "screen";
			mixer.prepare();
			ask.command = ["qs", "-c", "awl", "ipc", "call", "clipper", "recordArea", root.monitor?.name ?? "",
				String(full ? 0 : Math.round(a.x)), String(full ? 0 : Math.round(a.y)), String(full ? 0 : Math.round(a.w)), String(full ? 0 : Math.round(a.h)),
				mixer.source];
			ask.running = true;
			look.restart();
		}
	}
	Process { id: ask }
	function stop(): void { tell.command = ["qs", "-c", "awl", "ipc", "call", "clipper", "stop"]; tell.running = true; }
	function pause(): void { tell.command = ["qs", "-c", "awl", "ipc", "call", "clipper", "pause"]; tell.running = true; }
	Process { id: tell }
	// How it is going, twice a second while recording
	Timer {
		id: look
		interval: 500
		repeat: true
		property int ticks: 0
		onRunningChanged: if (running) ticks = 0
		onTriggered: { ticks++; if (!state.running) state.running = true; }
	}
	Process {
		id: state
		command: ["qs", "-c", "awl", "ipc", "call", "clipper", "recording"]
		stdout: StdioCollector {
			onStreamFinished: {
				let s;
				try { s = JSON.parse(text); } catch (e) { return; }
				if (s.recording) {
					if (!root.recording) { root.recording = true; root.starting = false; root.pauses = []; root.pathBefore = s.path ?? ""; root.errorBefore = s.error ?? ""; }
					if (s.paused && !root.paused) root.pauses = root.pauses.concat([s.seconds]);
					root.paused = s.paused;
					root.seconds = s.seconds;
					root.size = s.size;
				} else if (root.recording || root.finishing || (root.starting && (look.ticks > 16 || look.ticks > 2 && s.error))) {
					const was = root.recording || root.finishing;
					if (root.recording) { mixer.done(); root.finishing = true; root.finishedAt = look.ticks; }
					root.recording = false;
					root.starting = false;
					root.paused = false;
					root.busy = s.busy || (root.finishing ? "Finishing" : "");
					if (!was) { look.stop(); root.busy = ""; root.trouble = s.error || "The recording didn't start. Is awl running?"; } // it didn't start
					else if (root.finishing && s.error && s.error !== root.errorBefore) { // it came to nothing
						root.finishing = false; root.busy = ""; look.stop();
						root.trouble = s.error;
						root.finished("");
					}
					else if (s.path && s.path !== root.pathBefore) { // done: it opens here
						root.finishing = false; root.busy = ""; look.stop();
						root.openTake(s.path);
						root.finished(s.path);
					} else if (look.ticks - root.finishedAt > 600) { // five minutes and nothing: let it be
						root.finishing = false; root.busy = ""; look.stop();
						root.finished("");
					}
				}
			}
		}
	}
	function clock(t: real): string { const s = Math.floor(t); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0"); }

	// ---- a finished recording, open here: what plays, and what's shown of it
	property string take: ""
	function openTake(path: string): void { take = path; takeView.open(path); }
	function closeTake(): void { takeView.close(); take = ""; }
	ClipperTake {
		id: takeView
		stage: stage
		lineSpot: lineSpot
		soundSpot: soundSpot
		onDeleted: { root.take = ""; root.finished(""); }
	}

	// A dragged or sized source, saved once it's let go
	function letGo(): void {
		const d = dragging;
		if (!d) return;
		const changes = {};
		for (const k in d) if (k !== "key") changes[k] = d[k];
		setItem(d.key, changes);
		dragging = null;
	}

	// ================= the preview =================
	Item {
		id: stageArea
		anchors { left: parent.left; right: sideLine.left; top: parent.top; bottom: bottom.top; rightMargin: 14; bottomMargin: 14 }
		Rectangle { // black around it, where its shape doesn't fill the room
			anchors.fill: parent
			radius: 12
			color: "black"
		}
		Rectangle {
			id: stage
			readonly property real k: Math.min(stageArea.width / root.view.w, stageArea.height / root.view.h) // preview pixels per screen unit
			width: root.view.w * k
			height: root.view.h * k
			anchors.centerIn: parent
			radius: root.view.w < root.screenW ? 0 : 12
			color: "#0c0b10"
			clip: true
			ScreencopyView {
				id: live
				x: -root.view.x * stage.k
				y: -root.view.y * stage.k
				width: root.screenW * stage.k
				height: root.screenH * stage.k
				captureSource: root.hidden || root.take ? null : root.shellScreen
				live: true
				paintCursor: false
			}
			Text {
				anchors.centerIn: parent
				visible: !live.hasContent
				text: "Your screen shows here"
				color: Theme.textDim
				font.pixelSize: 14
			}
			// The screen off in this scene: black, as it will be recorded
			Rectangle {
				x: (root.area.x - root.view.x) * stage.k; y: (root.area.y - root.view.y) * stage.k
				width: root.area.w * stage.k; height: root.area.h * stage.k
				visible: !root.screenOn && !root.live
				color: "black"
				Text {
					anchors.centerIn: parent
					text: (root.target === "window" && root.pickedWindow ? root.windowName(root.pickedWindow) : "The screen") + " is off in this scene"
					color: Qt.alpha("white", 0.45)
					font.pixelSize: 13
				}
			}
			// A click on the screen itself picks it, for its properties
			MouseArea { anchors.fill: parent; onClicked: root.picked = "screen" }
			// Outside what is recorded: dimmed
			Item {
				id: framed
				x: (root.area.x - root.view.x) * stage.k; y: (root.area.y - root.view.y) * stage.k
				width: root.area.w * stage.k; height: root.area.h * stage.k
				visible: root.target !== "screen" && root.ready
				// A window: that window, live, as it will be recorded (even while it's on another workspace)
				ScreencopyView {
					anchors.fill: parent
					visible: root.target === "window" && root.screenOn // off in this scene: the black under it shows
					captureSource: root.target === "window" && root.screenOn && !root.hidden && root.take === "" ? root.pickedToplevel : null
					live: true
				}
				Rectangle { anchors.fill: parent; color: "transparent"; border { width: 2; color: root.recording ? "#e5484d" : Theme.slider } radius: 3 }
			}
			Repeater { // the dim around it, as four bands
				model: root.target !== "screen" && root.ready ? 4 : 0
				Rectangle {
					required property int index
					color: Qt.alpha("#000000", 0.55)
					x: index === 1 ? framed.x + framed.width : index === 3 ? 0 : framed.x
					y: index === 0 ? 0 : index === 2 ? framed.y + framed.height : framed.y
					width: index === 0 || index === 2 ? framed.width : index === 1 ? stage.width - framed.x - framed.width : framed.x
					height: index === 0 ? framed.y : index === 2 ? stage.height - framed.y - framed.height : framed.height
				}
			}
			// Box: drag on the screen to draw it; drag inside it to move it
			MouseArea {
				anchors.fill: parent
				visible: root.target === "box" && !root.recording
				cursorShape: Qt.CrossCursor
				property point from
				property bool moving: false
				property var was
				onPressed: m => {
					root.picked = "screen";
					from = Qt.point(m.x, m.y);
					moving = m.x >= framed.x && m.x <= framed.x + framed.width && m.y >= framed.y && m.y <= framed.y + framed.height;
					was = root.box;
				}
				onPositionChanged: m => {
					if (!pressed) return;
					const fx = from.x / stage.width, fy = from.y / stage.height;
					const tx = Math.max(0, Math.min(1, m.x / stage.width)), ty = Math.max(0, Math.min(1, m.y / stage.height));
					if (moving) {
						root.box = { x: Math.max(0, Math.min(1 - was.w, was.x + tx - fx)), y: Math.max(0, Math.min(1 - was.h, was.y + ty - fy)), w: was.w, h: was.h };
					} else {
						root.box = { x: Math.min(fx, tx), y: Math.min(fy, ty), w: Math.max(0.03, Math.abs(tx - fx)), h: Math.max(0.03, Math.abs(ty - fy)) };
					}
				}
				onReleased: ClipSettings.set("recBox", root.box)
			}
			// The scene's sources, where they'll be: a click picks one, drag it to move it, pull its
			// corner to size it. While recording they're on the screen itself, and move there too.
			Repeater {
				model: ScriptModel { values: root.activeKeys }
				Item {
					id: piece
					required property string modelData
					readonly property string key: modelData
					readonly property bool isCam: key.startsWith("cam:")
					readonly property var src: root.sourceOf(key)
					readonly property var it: root.placeOf(key)
					readonly property var r: root.rectOf(key, root.area)
					readonly property bool live: root.starting || root.recording // on the screen itself
					readonly property var device: isCam ? (root.cameras.find(c => "cam:" + c.description === key) ?? null) : null
					readonly property var toplevel: isCam || !src ? null : (Hyprland.toplevels.values.find(t => t.lastIpcObject?.address === src.address)?.wayland ?? null)
					readonly property real round: it.shape === "circle" ? Math.min(width, height) / 2 : it.shape === "rounded" ? Math.min(width, height) * 0.12 : 0
					visible: root.ready
					x: (root.area.x - root.view.x + r.x) * stage.k
					y: (root.area.y - root.view.y + r.y) * stage.k
					width: r.w * stage.k
					height: r.h * stage.k

					// A camera: kept open from the preview through the recording; what changes is which
					// view it draws into (opening it again as the recording starts left the screen's one blank)
					ClipperCamView { id: pv; anchors.fill: parent; visible: piece.isCam && !piece.live; shape: piece.it.shape; hasCamera: piece.device !== null }
					Loader {
						active: piece.isCam
						sourceComponent: Item {
							CaptureSession {
								camera: Camera {
									active: piece.device !== null && (root.shown || root.starting || root.recording)
									cameraDevice: piece.device ?? devices.defaultVideoInput
								}
								videoOutput: piece.live && onScreen.item ? onScreen.item.view.output : pv.output
							}
						}
					}
					// A window: its live picture
					ClippingRectangle {
						anchors.fill: parent
						visible: !piece.isCam && !piece.live
						color: "#0c0b10"
						radius: piece.round
						ScreencopyView {
							anchors.fill: parent
							captureSource: root.hidden || root.take !== "" || piece.live ? null : piece.toplevel
							live: true
						}
						Text {
							anchors.centerIn: parent
							visible: piece.toplevel === null
							text: "Window"
							color: Qt.alpha("white", 0.6)
							font.pixelSize: 13
						}
					}
					// On the screen itself while recording (ClipperCamScreen.qml), made only then
					Loader {
						id: onScreen
						active: piece.live && !root.restack
						source: active ? "ClipperCamScreen.qml" : ""
						onLoaded: {
							item.screen = Qt.binding(() => root.shellScreen);
							item.rect = Qt.binding(() => ({ x: root.area.x + piece.r.x, y: root.area.y + piece.r.y, w: piece.r.w, h: piece.r.h }));
							item.shape = Qt.binding(() => piece.it.shape);
							item.toplevel = Qt.binding(() => piece.isCam ? null : piece.toplevel);
						}
					}
					// Its outline: bright when picked or under the cursor
					Rectangle {
						anchors.fill: parent
						readonly property bool lit: root.picked === piece.key || move.containsMouse || move.pressed
						color: "transparent"
						radius: piece.round
						border { width: lit ? 2 : 1; color: lit ? Theme.slider : Qt.alpha("white", 0.5) }
					}
					MouseArea {
						id: move
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
						property point from
						property real fx
						property real fy
						onPressed: m => { root.picked = piece.key; from = mapToItem(stage, m.x, m.y); fx = piece.it.x; fy = piece.it.y; }
						onPositionChanged: m => {
							if (!pressed) return;
							const p = mapToItem(stage, m.x, m.y), aw = root.area.w * stage.k, ah = root.area.h * stage.k;
							const half = piece.width / 2 / aw, halfH = piece.height / 2 / ah;
							root.dragging = { key: piece.key, x: Math.max(half, Math.min(1 - half, fx + (p.x - from.x) / aw)), y: Math.max(halfH, Math.min(1 - halfH, fy + (p.y - from.y) / ah)) };
						}
						onReleased: root.letGo()
					}
					Rectangle { // the corner to size it
						anchors { right: parent.right; bottom: parent.bottom; margins: -5 }
						width: 14; height: 14; radius: 7
						color: Theme.slider
						border { width: 2; color: "white" }
						MouseArea {
							anchors { fill: parent; margins: -4 }
							cursorShape: Qt.SizeFDiagCursor
							preventStealing: true
							property real fromX
							property real was
							onPressed: m => { root.picked = piece.key; fromX = mapToItem(stage, m.x, m.y).x; was = piece.it.size; }
							onPositionChanged: m => { if (pressed) root.dragging = { key: piece.key, size: Math.max(0.08, Math.min(1, was + (mapToItem(stage, m.x, m.y).x - fromX) / (root.area.w * stage.k))) }; }
							onReleased: root.letGo()
						}
					}
				}
			}
			// The recording dot over the preview
			Rectangle {
				visible: root.recording
				anchors { left: parent.left; top: parent.top; margins: 12 }
				width: recWords.width + 30; height: 28; radius: 14
				color: Qt.alpha("#000000", 0.6)
				Rectangle { x: 10; anchors.verticalCenter: parent.verticalCenter; width: 9; height: 9; radius: 5; color: root.paused ? Theme.warning : "#e5484d" }
				Text { id: recWords; x: 24; anchors.verticalCenter: parent.verticalCenter; text: (root.paused ? "Paused  " : "Recording  ") + root.clock(root.seconds); color: "white"; font { pixelSize: 12; weight: Font.DemiBold } }
			}
		}
		Text {
			anchors { horizontalCenter: stage.horizontalCenter; top: stage.bottom; topMargin: 4 }
			visible: root.target === "window" && !root.pickedWindow
			text: "Pick a window in Properties on the right"
			color: Theme.textDim
			font.pixelSize: 12
		}
	}

	// ================= along the bottom: recording, then scenes | sources | the mixer =================
	Rectangle {
		id: bottom
		anchors { left: parent.left; right: sideLine.left; bottom: parent.bottom; rightMargin: 14 }
		height: root.take !== "" ? 240 : 274
		radius: 16
		color: AppLook.surface
		border { width: 1; color: AppLook.edge }

		// The record button and the time, the recording growing along it
		Item {
			id: recBar
			visible: root.take === ""
			anchors { left: parent.left; right: parent.right; top: parent.top }
			height: visible ? 58 : 0
			// The timeline: the record button, the time, and the recording growing along it
			Rectangle {
				anchors.fill: parent
				color: "transparent"
				Row {
					id: recButtons
					anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
					spacing: 8
					PillButton {
						height: 38
						strong: !root.recording
						tone: root.recording ? "#e5484d" : Theme.text
						enabled: root.ready && !root.starting && root.busy === ""
						text: root.recording ? "Stop" : root.starting ? "Starting…" : root.busy ? root.busy + "…" : "Start recording"
						icon: root.recording ? "stop" : "record"
						onClicked: root.recording ? root.stop() : root.start()
					}
					PillButton {
						visible: root.recording
						height: 38
						text: root.paused ? "Carry on" : "Pause"
						icon: root.paused ? "play" : "pause"
						onClicked: root.pause()
					}
				}
				Text {
					id: timeWords
					visible: root.trouble === ""
					anchors { left: recButtons.right; leftMargin: 14; verticalCenter: parent.verticalCenter }
					text: root.clock(root.seconds)
					color: root.recording ? Theme.text : Theme.textDim
					font { pixelSize: 18; weight: Font.DemiBold; features: { "tnum": 1 } }
				}
				// Why the last recording came to nothing, in place of the time and the line
				Text {
					visible: root.trouble !== ""
					anchors { left: recButtons.right; leftMargin: 14; right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
					text: root.trouble
					color: Theme.warning
					wrapMode: Text.Wrap
					maximumLineCount: 2
					elide: Text.ElideRight
					font.pixelSize: 12
				}
				Item {
					id: line
					visible: root.trouble === ""
					anchors { left: timeWords.right; right: parent.right; leftMargin: 16; rightMargin: 16; verticalCenter: parent.verticalCenter }
					height: 30
					// The span shown: at least a minute, growing as the recording does
					readonly property real span: Math.max(60, Math.ceil((root.seconds + 10) / 60) * 60)
					Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 8; radius: 4; color: Qt.alpha(Theme.text, 0.1) }
					Rectangle {
						anchors.verticalCenter: parent.verticalCenter
						width: parent.width * Math.min(1, root.seconds / line.span)
						height: 8; radius: 4
						color: root.paused ? Theme.warning : "#e5484d"
						Behavior on width { NumberAnimation { duration: 480 } }
					}
					Repeater { // a mark each ten seconds
						model: Math.floor(line.span / 10) + 1
						Rectangle {
							required property int index
							x: line.width * index * 10 / line.span
							anchors.bottom: parent.bottom
							width: 1; height: index % 6 === 0 ? 8 : 4
							color: Qt.alpha(Theme.text, 0.3)
						}
					}
					Repeater { // where it was paused
						model: root.pauses
						Rectangle {
							required property var modelData
							x: line.width * modelData / line.span - 1
							anchors.verticalCenter: parent.verticalCenter
							width: 3; height: 16; radius: 1
							color: Theme.warning
						}
					}
					Text {
						anchors { right: parent.right; top: parent.top; topMargin: -6 }
						text: root.recording ? (root.size / 1e6).toFixed(1) + " MB" : root.clock(line.span)
						color: Theme.textDim
						font.pixelSize: 11
					}
				}
			}
		}
		Rectangle { id: barLine; visible: recBar.visible; anchors { left: parent.left; right: parent.right; top: recBar.bottom } height: 1; color: AppLook.line }

		Item {
			id: parts
			anchors { left: parent.left; right: parent.right; top: recBar.visible ? barLine.bottom : parent.top; bottom: parent.bottom }

			// ---- Scenes: one is on; a click switches to it (live, while recording) and shows its properties
			Item {
				id: scenesPart
				width: 178
				height: parent.height
				Text { id: scenesHead; x: 14; y: 10; text: "Scenes"; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
				Rectangle {
					anchors { right: parent.right; rightMargin: 10; verticalCenter: scenesHead.verticalCenter }
					width: 26; height: 26; radius: 9
					color: addHover.containsMouse ? AppLook.raised : "transparent"
					Icon { anchors.centerIn: parent; name: "plus"; size: 14 }
					MouseArea { id: addHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.addScene() }
					Tip { visible: addHover.containsMouse; text: "New scene" }
				}
				ListView {
					id: sceneList
					anchors { left: parent.left; right: parent.right; top: scenesHead.bottom; bottom: parent.bottom; margins: 8; topMargin: 8 }
					clip: true
					spacing: 3
					boundsBehavior: Flickable.StopAtBounds
					model: root.scenes
					delegate: Rectangle {
						id: sceneRow
						required property var modelData
						required property int index
						readonly property bool on: index === root.sceneAt
						width: sceneList.width
						height: 34
						radius: 10
						color: on ? Qt.alpha(Theme.slider, root.picked === "scene" ? 0.3 : 0.16) : sceneHover.containsMouse ? AppLook.raised : "transparent"
						Rectangle { // the one on: red while recording
							x: 11
							anchors.verticalCenter: parent.verticalCenter
							width: 8; height: 8; radius: 4
							color: sceneRow.on ? (root.recording ? "#e5484d" : Theme.slider) : Qt.alpha(Theme.text, 0.22)
						}
						Text {
							anchors { left: parent.left; leftMargin: 27; right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
							text: sceneRow.modelData.name
							elide: Text.ElideRight
							color: Theme.text
							font { pixelSize: 12; weight: sceneRow.on ? Font.DemiBold : Font.Normal }
						}
						MouseArea { id: sceneHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.pickScene(sceneRow.index) }
					}
				}
			}
			Rectangle { id: line1; x: scenesPart.width; width: 1; height: parent.height; color: AppLook.line }

			// ---- Sources: what there is on the computer right now, each on or off in the scene
			Item {
				id: sourcesPart
				visible: root.take === ""
				x: line1.x + 1
				width: 264
				height: parent.height
				Text { id: sourcesHead; x: 14; y: 10; text: "Sources"; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
				Text {
					anchors { left: sourcesHead.right; leftMargin: 8; right: parent.right; rightMargin: 12; baseline: sourcesHead.baseline }
					text: "in " + (root.scene?.name ?? "")
					elide: Text.ElideRight
					color: Theme.textDim
					font.pixelSize: 11
				}
				ListView {
					id: sourceList
					anchors { left: parent.left; right: parent.right; top: sourcesHead.bottom; bottom: parent.bottom; margins: 8; topMargin: 8 }
					clip: true
					spacing: 3
					boundsBehavior: Flickable.StopAtBounds
					model: ScriptModel { values: root.sources; objectProp: "key" }
					delegate: Rectangle {
						id: srcRow
						required property var modelData
						readonly property bool isScreen: modelData.key === "screen"
						readonly property bool on: isScreen ? root.screenOn : (root.itemOf(modelData.key)?.on ?? false)
						readonly property bool picked: isScreen ? root.picked === "screen" : root.picked === modelData.key
						width: sourceList.width
						height: 40
						radius: 10
						color: picked ? Qt.alpha(Theme.slider, 0.18) : srcHover.containsMouse ? AppLook.raised : "transparent"
						MouseArea { id: srcHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.picked = srcRow.isScreen ? "screen" : srcRow.modelData.key }
						Icon { id: srcIcon; x: 10; anchors.verticalCenter: parent.verticalCenter; name: root.iconOf(srcRow.modelData.kind); size: 16; opacity: srcRow.on ? 1 : 0.5 }
						Column {
							anchors { left: srcIcon.right; leftMargin: 9; right: srcSide.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
							Text { width: parent.width; text: srcRow.modelData.name; elide: Text.ElideRight; color: Theme.text; opacity: srcRow.on ? 1 : 0.65; font.pixelSize: 12 }
							Text { width: parent.width; text: srcRow.modelData.detail; elide: Text.ElideRight; color: Theme.textDim; font.pixelSize: 10 }
						}
						Item {
							id: srcSide
							anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
							width: srcSwitch.width
							height: srcSwitch.height
							Toggle {
								id: srcSwitch
								on: srcRow.on
								onToggled: on => { root.setItem(srcRow.modelData.key, { on: on }); root.picked = srcRow.isScreen ? "screen" : srcRow.modelData.key; }
							}
						}
					}
				}
			}
			Rectangle { id: line2; visible: sourcesPart.visible; x: sourcesPart.x + sourcesPart.width; width: 1; height: parent.height; color: AppLook.line }

			// ---- The mixer: every sound, with a meter and a fader each
			ClipperMixer {
				id: mixer
				visible: root.take === ""
				x: line2.x + 1
				width: parent.width - x
				height: parent.height
				recording: root.recording || root.starting
				picked: root.picked.startsWith("audio:") ? root.picked.slice(6) : ""
				onChose: key => root.picked = "audio:" + key
			}

			// ---- A finished recording open here: its timeline and sound line, where the sources and the mixer were (ClipperTake.qml)
			Column {
				visible: root.take !== ""
				x: line1.x + 13
				y: 10
				width: parent.width - x - 12
				spacing: 10
				Item { id: lineSpot; width: parent.width; height: 96 }
				Item { id: soundSpot; width: parent.width; height: 112 }
			}
		}
	}

	// ================= on the right: the properties of what's picked =================
	Rectangle { id: sideLine; anchors { right: side.left; top: parent.top; bottom: parent.bottom; rightMargin: 14 } width: 1; color: AppLook.line }
	Text {
		id: sideHead
		anchors { left: side.left; top: parent.top; topMargin: 2 }
		text: "Properties"
		color: Theme.text
		font { pixelSize: 14; weight: Font.DemiBold }
	}
	Text {
		anchors { left: sideHead.right; leftMargin: 8; right: side.right; baseline: sideHead.baseline }
		text: root.panel === "take" ? "This recording" : root.panel === "scene" ? (root.scene?.name ?? "") : root.panel === "item" ? (root.sourceOf(root.picked)?.name ?? "")
			: root.panel === "audio" ? mixer.nameOf(mixer.find(root.picked.slice(6))) : "Screen"
		elide: Text.ElideRight
		color: Theme.textDim
		font.pixelSize: 12
	}
	Flickable {
		id: side
		anchors { right: parent.right; top: sideHead.bottom; bottom: parent.bottom; topMargin: 12 }
		width: 300
		contentHeight: sideCol.height + 10
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		interactive: contentHeight > height
		Column {
			id: sideCol
			width: parent.width - 8
			spacing: 12

			Card {
				title: "This recording"
				visible: root.panel === "take"
				Text {
					width: parent.width
					text: takeView.name
					elide: Text.ElideMiddle
					color: Theme.text
					font.pixelSize: 13
				}
				Text {
					text: takeView.facts
					color: Theme.textDim
					font.pixelSize: 12
				}
				Flow {
					width: parent.width
					spacing: 6
					PillButton { height: 34; text: "Compress"; icon: "compress"; onClicked: takeView.compress() }
					PillButton { height: 34; text: "Convert"; icon: "convert"; onClicked: takeView.convert() }
					PillButton { height: 34; text: "Show in Files Plus"; icon: "folder"; onClicked: takeView.show() }
					PillButton { height: 34; text: "Copy"; icon: "copy"; onClicked: takeView.copy() }
					PillButton { height: 34; text: "Delete"; icon: "trash"; onClicked: takeView.toBin() }
				}
				Text {
					visible: takeView.said !== ""
					width: parent.width
					wrapMode: Text.Wrap
					text: takeView.said
					color: Theme.textDim
					font.pixelSize: 12
				}
				PillButton { height: 38; strong: true; text: "Record something new"; icon: "record"; onClicked: root.closeTake() }
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: "It's saved with your other recordings on Projects. Editing comes later."
					color: Theme.textDim
					font.pixelSize: 12
				}
			}
			Card {
				title: "In this scene"
				visible: root.panel === "screen"
				Row {
					width: parent.width
					Text { width: parent.width - screenSwitch.width; text: root.target === "window" && root.pickedWindow ? "Show " + root.windowName(root.pickedWindow) : "Show my screen"; elide: Text.ElideRight; color: Theme.text; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
					Toggle { id: screenSwitch; on: root.screenOn; onToggled: on => root.setItem("screen", { on: on }) }
				}
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: root.screenOn ? "Turn it off for a scene that's only your camera (or other sources): they're shown on black."
						: "Off in this scene: " + (root.target === "window" && root.pickedWindow ? root.windowName(root.pickedWindow) : "your screen")
							+ " isn't recorded, only the scene's other sources, on black. While it records, the screen is covered with black under them, so press Print to stop it."
					color: Theme.textDim
					font.pixelSize: 12
				}
			}
			Card {
				title: "What to record"
				visible: root.panel === "screen"
				enabled: !root.recording && !root.starting
				Flow {
					width: parent.width
					spacing: 6
					Repeater {
						model: [{ key: "screen", name: "Screen", icon: "screen" }, { key: "window", name: "Window", icon: "window" }, { key: "box", name: "Box", icon: "boxpick" }]
						PillButton {
							required property var modelData
							height: 34
							strong: root.target === modelData.key
							text: modelData.name
							icon: modelData.icon
							onClicked: ClipSettings.set("recTarget", modelData.key)
						}
					}
				}
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: root.target === "screen" ? "All of it. Clipper stays open: switch to another window or workspace and it isn't recorded."
						: root.target === "window" ? (root.pickedWindow ? "Shown above as it will be recorded. When you start, Clipper brings it up (on its workspace) and records it where it sits: keep it there while you record." : "Pick one of your open windows:")
						: "Drag on the preview to draw it, drag inside it to move it."
					color: Theme.textDim
					font.pixelSize: 12
				}
				// The open windows: a click picks one
				Column {
					visible: root.target === "window"
					width: parent.width
					spacing: 3
					Repeater {
						model: root.target === "window" ? root.allWindows : []
						Rectangle {
							id: winRow
							required property var modelData
							readonly property bool picked: modelData.address === root.windowAddress
							width: parent.width
							height: 44
							radius: 10
							color: picked ? Qt.alpha(Theme.slider, 0.22) : winRowHover.containsMouse ? AppLook.raised : "transparent"
							border { width: picked ? 1 : 0; color: Qt.alpha(Theme.slider, 0.7) }
							Image {
								id: winIcon
								x: 8
								anchors.verticalCenter: parent.verticalCenter
								width: 26; height: 26
								sourceSize: Qt.size(52, 52)
								source: Apps.iconOf(winRow.modelData["class"])
								asynchronous: true
							}
							Column {
								anchors { left: winIcon.right; leftMargin: 9; right: winCheck.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
								Text { width: parent.width; text: root.windowName(winRow.modelData); elide: Text.ElideRight; color: Theme.text; font { pixelSize: 12; weight: Font.DemiBold } }
								Text {
									width: parent.width
									text: (winRow.modelData.title || winRow.modelData["class"]) + (winRow.modelData.workspace?.id !== root.mon.activeWorkspace?.id ? "  ·  workspace " + (winRow.modelData.workspace?.name ?? "") : "")
									elide: Text.ElideRight
									color: Theme.textDim
									font.pixelSize: 11
								}
							}
							Icon { id: winCheck; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } name: "check"; size: 15; visible: winRow.picked }
							MouseArea { id: winRowHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.windowAddress = winRow.modelData.address }
						}
					}
					Text {
						visible: root.allWindows.length === 0
						text: "No other windows are open."
						color: Theme.textDim
						font.pixelSize: 12
					}
				}
			}

			Card {
				title: "Keep out of the recording"
				visible: root.panel === "screen"
				enabled: !root.recording && !root.starting
				Keep { text: "The island at the top"; key: "hideIsland" }
				Keep { text: "Notifications"; key: "hideNotes" }
				Keep { text: "The mic and camera pop-up"; key: "hideMicPopup" }
				Keep { text: "The red recording dot"; key: "hideRecDot" }
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: "They're kept off the screen while it records, and come back after."
					color: Theme.textDim
					font.pixelSize: 12
				}
			}

			// ---- a scene
			Card {
				title: "Scene"
				visible: root.panel === "scene"
				Field {
					id: sceneName
					width: parent.width
					hint: "Its name"
					text: root.scene?.name ?? ""
					onAccepted: root.renameScene(root.sceneAt, text)
				}
				Flow {
					width: parent.width
					spacing: 6
					PillButton { height: 32; text: "Rename"; icon: "edit"; onClicked: root.renameScene(root.sceneAt, sceneName.text) }
					PillButton { height: 32; text: "New scene"; icon: "plus"; onClicked: root.addScene() }
					PillButton { height: 32; visible: root.scenes.length > 1 && !root.recording; text: "Delete"; icon: "trash"; onClicked: root.deleteScene(root.sceneAt) }
				}
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: "Each scene has its own sources and where they sit: turn them on or off for it in Sources, and drag them on the preview. Switch scenes while recording and what's shown changes live."
					color: Theme.textDim
					font.pixelSize: 12
				}
			}

			// ---- a source in the scene: a camera or a window
			Card {
				id: itemCard
				title: root.picked.startsWith("cam:") ? "Camera" : "Window"
				visible: root.panel === "item"
				readonly property var it: root.itemOf(root.picked)
				readonly property bool on: it?.on ?? false
				Row {
					width: parent.width
					Text { width: parent.width - showSwitch.width; text: "Show it in this scene"; color: Theme.text; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
					Toggle { id: showSwitch; on: itemCard.on; onToggled: on => root.setItem(root.picked, { on: on }) }
				}
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: root.sourceOf(root.picked)?.name ?? ""
					color: Theme.textDim
					font.pixelSize: 12
				}
				Flow {
					visible: itemCard.on
					width: parent.width
					spacing: 6
					Repeater {
						model: [{ key: "box", name: "Box" }, { key: "rounded", name: "Rounded" }, { key: "circle", name: "Circle" }]
						PillButton {
							required property var modelData
							height: 32
							strong: (root.itemOf(root.picked)?.shape ?? "rounded") === modelData.key
							text: modelData.name
							onClicked: root.setItem(root.picked, { shape: modelData.key })
						}
					}
				}
				Item {
					visible: itemCard.on
					width: parent.width
					height: 40
					readonly property real size: root.placeOf(root.picked).size ?? 0.3
					Text { text: "Size"; color: Theme.text; font.pixelSize: 13; anchors { left: parent.left; top: parent.top } }
					Text { text: Math.round(parent.size * 100) + "%"; color: Theme.textDim; font.pixelSize: 12; anchors { right: parent.right; top: parent.top } }
					LineSlider {
						anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
						value: (parent.size - 0.08) / (1 - 0.08)
						onMoved: v => root.setItem(root.picked, { size: 0.08 + v * (1 - 0.08) })
					}
				}
				Flow {
					visible: itemCard.on
					width: parent.width
					spacing: 6
					PillButton { height: 30; text: "Back to the middle"; onClicked: root.setItem(root.picked, { x: 0.5, y: 0.5 }) }
					PillButton { height: 30; text: "Fill it all"; onClicked: root.setItem(root.picked, { x: 0.5, y: 0.5, size: 1, shape: "box" }) }
				}
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: root.picked.startsWith("cam:") ? "Drag it on the preview to move it, pull its corner to size it. It's on the screen while recording."
						: "It shows that window live, where you put it. Keep the window open while recording; it's on the screen while recording."
					color: Theme.textDim
					font.pixelSize: 12
				}
			}

			// ---- a sound
			Card {
				id: soundCard
				title: "Sound"
				visible: root.panel === "audio"
				readonly property string key: root.picked.slice(6)
				readonly property var lv: mixer.level(key)
				Row {
					width: parent.width
					Text { width: parent.width - offSwitch.width; text: "In the recording"; color: Theme.text; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
					Toggle { id: offSwitch; on: !soundCard.lv.off; onToggled: on => mixer.put(soundCard.key, soundCard.lv.v, !on) }
				}
				Item {
					width: parent.width
					height: 40
					readonly property var lv: soundCard.lv
					Text { text: "Level"; color: Theme.text; font.pixelSize: 13; anchors { left: parent.left; top: parent.top } }
					Text { text: Math.round(parent.lv.v * 100) + "%" + (Math.abs(parent.lv.v - 1) < 0.01 ? " (as it plays)" : ""); color: Theme.textDim; font.pixelSize: 12; anchors { right: parent.right; top: parent.top } }
					LineSlider {
						anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
						usable: !parent.lv.off
						value: parent.lv.v / 2
						onMoved: v => mixer.put(soundCard.key, v * 2, false)
					}
				}
				PillButton { height: 30; text: "Back to as it plays"; onClicked: mixer.put(soundCard.key, 1, false) }
				Row {
					visible: soundCard.key === "mic"
					width: parent.width
					Text { width: parent.width - micSwitch2.width; text: "Record my mic"; color: Theme.text; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
					Toggle { id: micSwitch2; on: ClipSettings.get("mic"); onToggled: on => ClipSettings.set("mic", on) }
				}
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: soundCard.key === "mic" ? ((mixer.find("mic")?.clean ? "Your clean mic, as Audio Labs makes it." : "Your usual mic.") + " What you hear doesn't change, only what's recorded.")
						: "What you hear doesn't change, only how loud it is in the recording. Changes while recording are recorded as you make them."
					color: Theme.textDim
					font.pixelSize: 12
				}
			}
		}
	}
	FilesScrollBar { flick: side; visible: room > 1; anchors { right: side.right; top: side.top; bottom: side.bottom } }

	component Card: Rectangle {
		id: card
		property string title
		default property alias content: inner.data
		width: parent.width
		height: inner.y + inner.height + 14
		radius: 16
		color: AppLook.surface
		Text { x: 14; y: 12; text: card.title; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
		Column { id: inner; x: 14; y: 38; width: card.width - 28; spacing: 10 }
	}
	component Keep: Row {
		id: keep
		property string text
		property string key
		width: parent.width
		Text { width: parent.width - keepSwitch.width; text: keep.text; color: Theme.text; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
		Toggle { id: keepSwitch; on: ClipSettings.get(keep.key); onToggled: on => ClipSettings.set(keep.key, on) }
	}
}
