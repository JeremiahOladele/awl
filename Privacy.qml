pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick

// What is using the mic and the camera right now (privacy/watch.py), for PrivacyDots.qml. Always on:
// there is deliberately no setting, IPC call or key that turns it off. If the watch stops (killed,
// crashed), it is started again at once, and the dots say it was stopped, so stopping it shows.
Singleton {
	id: root
	property var mic: []        // [{name, pid, how}]
	property var camera: []
	property string brief: ""   // "mic" | "camera": opened and closed again in a moment, just now
	property bool watching: false
	property int stops: 0       // times the watch stopped since the shell started
	property bool stoppedLately: false
	// While the screen is recorded or shared (Clipper, or any app: Discord, OBS, a browser call, as
	// Hyprland's "screencast" event says), the dots stay out of the picture; but anything that starts
	// using the mic or camera during it, other than the recorder, brings them back.
	property bool sharing: false
	Connections {
		target: Hyprland
		function onRawEvent(event) {
			// (a window shared alone has no dots in it; awl itself reads windows so: BackdropEye.qml)
			const [on, what] = String(event.data).split(",");
			if (event.name === "screencast" && what !== "window") root.sharing = on === "1";
		}
	}
	readonly property bool filmed: Clipper.recording || sharing
	property var atRecordStart: []
	readonly property bool newcomer: {
		if (!filmed) return false;
		for (const u of mic.concat(camera))
			if (!atRecordStart.includes(u.name) && !/gpu-screen-rec|^gsr/i.test(u.name)) return true;
		return false;
	}
	readonly property bool hidden: (Clipper.capturing || sharing) && (!newcomer || Clipper.recording && ClipSettings.get("hideMicPopup"))
	onFilmedChanged: atRecordStart = filmed ? mic.concat(camera).map(u => u.name) : []
	readonly property bool micOn: mic.length > 0
	readonly property bool cameraOn: camera.length > 0

	function names(list: var): string {
		const seen = [];
		for (const u of list) if (!seen.includes(u.name)) seen.push(u.name);
		return seen.join(", ");
	}

	Process {
		id: watch
		command: ["python3", Quickshell.shellPath("privacy/watch.py")]
		running: true
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				root.watching = true;
				// shown for 4 s; another one meanwhile doesn't make it last longer
				if (m.brief) { if (root.brief !== m.brief) { root.brief = m.brief; briefGone.restart(); } return; }
				root.mic = m.mic ?? [];
				root.camera = m.camera ?? [];
			}
		}
		onExited: (code, status) => {
			root.watching = false;
			root.stops++;
			root.stoppedLately = true;
			stoppedGone.restart();
			again.start();
		}
	}
	// started again at once: a second later, and then every 5 s if it keeps failing
	Timer { id: again; interval: root.stops > 3 ? 5000 : 1000; onTriggered: watch.running = true }
	Timer { id: briefGone; interval: 4000; onTriggered: root.brief = "" }
	Timer { id: stoppedGone; interval: 15000; onTriggered: root.stoppedLately = false }
}
