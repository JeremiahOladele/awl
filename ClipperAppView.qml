import Quickshell
import Quickshell.Io
import QtQuick

// Clipper's app window (ClipperApp.qml): Projects, Record and Camera.
//   Projects: what Clipper has made, recordings and screenshots apart, and a way to start something
//   new (ClipperLibrary.qml); a click opens one in Clipper's review window. Where editing will go.
//   Record: the advanced recorder (ClipperRecorder.qml): the screen, a window or a box live, your
//   camera on top, a timeline and each app's sound while it records. Screenshots, and saving the last
//   seconds, are on Projects; they're the shell's own Clipper (Clipper.qml), as the quick bar Print
//   opens, and this window steps out of the way while it works and comes back when it is done.
//   Camera: ClipperCamera.qml, made only while that tab is open, so the camera is on only then.
//   The app search's Camera (clipper.py app camera) opens it on the Camera tab.
AppWindow {
	id: root
	title: "Clipper"
	barHeight: 62
	focus: true

	// 0 Projects, 1 Record, 2 Camera; AWL_CLIPPER_TAB from clipper.py app TAB
	property int tab: Math.max(0, Math.min(2, parseInt(Quickshell.env("AWL_CLIPPER_TAB") || "0") || 0))
	property bool away: false // the window is hidden while the shell takes the screen
	onAwayChanged: if (!away) library.refresh() // back from taking something: show it in Projects
	readonly property string home: Quickshell.env("HOME")
	function folder(key: string): string { return String(ClipSettings.get(key)).replace(/^~(?=\/|$)/, home); }

	bar: Tabs {
		width: parent.width
		height: root.barHeight
		tabs: [{ name: "Projects", icon: "grid" }, { name: "Record", icon: "record" }, { name: "Camera", icon: "camera" }]
		current: root.tab
		onCurrentChanged: root.tab = current
	}

	// ---- asking the shell's Clipper
	// what: shot, record (the whole screen), pick (a box or window; kind picture or video), clip
	property string waitingFor: ""
	property bool seenBusy: false
	function shell(what: string, kind: string): void {
		if (away) return;
		away = true;
		seenBusy = false;
		waitingFor = what;
		ask.command = ["qs", "-c", "awl", "ipc", "call", "clipper", what].concat(kind ? [kind] : []);
		stepAside.restart(); // the window is gone from the screen first
	}
	Timer { id: stepAside; interval: 380; onTriggered: ask.running = true }
	Process {
		id: ask
		onExited: code => {
			if (code !== 0) { root.away = false; root.note = "Clipper in the shell didn't answer. Is awl running?"; return; }
			watch.start();
		}
	}
	// Back once the shell's Clipper is idle again: the picture taken, the recording stopped
	Timer {
		id: watch
		interval: 500
		repeat: true
		property int ticks: 0
		onRunningChanged: if (running) ticks = 0
		onTriggered: { ticks++; if (!stateAsk.running) stateAsk.running = true; }
	}
	Process {
		id: stateAsk
		command: ["qs", "-c", "awl", "ipc", "call", "clipper", "state"]
		stdout: StdioCollector {
			onStreamFinished: {
				const s = text.trim();
				if (s !== "idle") root.seenBusy = true;
				// a whole-screen picture can be done before the first look
				if (s === "idle" && (root.seenBusy || watch.ticks >= 3)) { watch.stop(); root.away = false; root.waitingFor = ""; }
				else if (s === "recording") root.note = "Recording. Press Print, or the red dot at the top right, to stop.";
			}
		}
	}
	property string note: ""
	onNoteChanged: if (note) noteGone.restart()
	Timer { id: noteGone; interval: 6000; onTriggered: root.note = "" }

	// ---- the pages
	Item {
		id: pages
		anchors { fill: parent; margins: 18; topMargin: 8 }

		// Record: the advanced recorder (ClipperRecorder.qml), made once it's first opened
		Loader {
			id: recorder
			anchors.fill: parent
			property bool opened: false // kept once opened, so a recording goes on on other tabs
			active: opened || root.tab === 1
			onLoaded: opened = true
			visible: root.tab === 1
			sourceComponent: ClipperRecorder {
				hidden: root.away
				shown: root.tab === 1
				onAway: on => root.away = on
				onFinished: path => library.refresh()
			}
		}

		// Camera: made only while its tab is open and the window is showing
		Loader {
			anchors.fill: parent
			active: root.tab === 2 && !root.away
			visible: active
			sourceComponent: ClipperCamera {
				pictures: root.folder("pictures")
				videos: root.folder("videos")
				onSaved: path => { root.note = "Saved " + path.slice(path.lastIndexOf("/") + 1); library.refresh(); }
				onFailed: why => root.note = why
			}
		}

		// Projects
		ClipperLibrary {
			id: library
			anchors.fill: parent
			visible: root.tab === 0
			pictures: root.folder("pictures")
			videos: root.folder("videos")
			replay: ClipSettings.get("replay")
			onStartNew: kind => kind === "picture" ? root.shell("pick", "picture") : kind === "clip" ? root.shell("clip", "") : root.tab = kind === "camera" ? 2 : 1
		}
	}

	// A line at the bottom for a moment: saved, or what went wrong
	Rectangle {
		visible: root.note !== ""
		anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 18 }
		width: noteText.implicitWidth + 32
		height: 38
		radius: 19
		color: AppLook.raised
		border { width: 1; color: AppLook.edge }
		Text { id: noteText; anchors.centerIn: parent; text: root.note; color: Theme.text; font.pixelSize: 13 }
	}

	IpcHandler {
		target: "clipperapp"
		// clipper.py app: a second start brings this one forward instead
		function show(): void { root.away = false; }
		function look(): string { return JSON.stringify({ tab: root.tab, away: root.away, waitingFor: root.waitingFor }); }
		function page(n: int): void { root.tab = n; }
	}

	component Section: Rectangle {
		id: section
		property string title
		property string about
		property string icon
		default property alias content: inner.data
		width: parent.width
		height: inner.y + inner.height + 18
		radius: 18
		color: AppLook.surface
		Icon { x: 18; y: 18; name: section.icon; size: 22 }
		Text { x: 52; y: 18; text: section.title; color: Theme.text; font { pixelSize: 16; weight: Font.DemiBold } }
		Text {
			id: aboutText
			x: 52; y: 42
			width: section.width - 70
			wrapMode: Text.Wrap
			text: section.about
			color: Theme.textDim
			font.pixelSize: 12
		}
		Column { id: inner; x: 52; y: aboutText.y + aboutText.height + 12; width: section.width - 70; spacing: 10 }
	}
	component Switch: Item {
		id: sw
		property string text
		property bool on
		signal toggled(on: bool)
		width: parent.width
		height: 34
		Text { anchors.verticalCenter: parent.verticalCenter; text: sw.text; color: Theme.text; font.pixelSize: 13 }
		Toggle { anchors { right: parent.right; verticalCenter: parent.verticalCenter } on: sw.on; onToggled: on => sw.toggled(on) }
	}
}
