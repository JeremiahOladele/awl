import Quickshell
import Quickshell.Io
import QtQuick
import QtMultimedia

// A finished recording, open in Clipper's Record tab (ClipperRecorder.qml): it plays in the preview,
// the timeline is the video's own, with pictures along it, and the sound strip is its sound line.
// Click or drag on either to go to a moment. What's shown of it comes from `clipper.py look`.
// (Recordings from the quick bar still open in the review window, ClipperReview.qml.)
Item {
	id: root
	// where it goes: over the preview, and in place of the timeline and the sound strip
	required property Item stage
	required property Item lineSpot
	required property Item soundSpot
	signal deleted()

	property string path: ""
	property var info: null // {seconds, sound, w, h, bytes, frames, peaks}
	property string said: ""
	readonly property string name: path.slice(path.lastIndexOf("/") + 1).replace(/\.mp4$/, "")
	readonly property real length: player.duration > 0 ? player.duration / 1000 : info?.seconds ?? 0
	readonly property real at: player.position / 1000
	readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
	readonly property string facts: !info ? "Looking it over…"
		: clock(info.seconds) + " · " + (info.bytes / 1e6).toFixed(1) + " MB" + (info.w ? " · " + info.w + "×" + info.h : "") + (info.sound ? "" : " · no sound")
	function clock(t: real): string { const s = Math.floor(t); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0"); }

	function open(p: string): void {
		close();
		path = p;
		player.source = "file://" + p;
		looker.command = ["python3", Quickshell.shellPath("scripts/clipper.py"), "look", p,
			(Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/awl/clipper/look/" + name];
		looker.running = true;
	}
	function close(): void {
		player.stop();
		player.source = "";
		path = "";
		info = null;
		said = "";
	}
	function seek(share: real): void {
		if (length <= 0) return;
		player.position = Math.round(Math.max(0, Math.min(1, share)) * length * 1000);
	}
	function toggle(): void { playing ? player.pause() : player.play(); }

	// ---- what to do with it (as the review window does)
	function compress(): void {
		player.pause();
		Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("shell.qml"), "ipc", "call", "compress", "open", path]);
		said = "Pick a strength in the start menu";
	}
	function convert(): void {
		player.pause();
		Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("shell.qml"), "ipc", "call", "convert", "open", path]);
		said = "Pick a type in the start menu";
	}
	function show(): void { Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "show", path]); }
	function copy(): void {
		Quickshell.execDetached(["wl-copy", "-t", "text/uri-list", "file://" + path]);
		said = "Copied: paste it into a chat or another app";
	}
	function toBin(): void {
		const p = path;
		close();
		Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "bin", p]);
		root.deleted();
	}

	// While it plays, other apps' sound is lowered (Duck.qml), as in the review window
	onPlayingChanged: duck(playing)
	function duck(on: bool): void {
		Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("shell.qml"), "ipc", "call", "mixer", "duck", String(Quickshell.processId), String(on)]);
	}
	Component.onDestruction: if (playing) duck(false)

	MediaPlayer {
		id: player
		videoOutput: video
		audioOutput: AudioOutput { volume: 0.9 }
	}
	Process {
		id: looker
		stdout: StdioCollector {
			onStreamFinished: { try { root.info = JSON.parse(text); } catch (e) { root.info = { seconds: 0, sound: false, bytes: 0, frames: [], peaks: [] }; } }
		}
	}

	// ================= over the preview: the video =================
	Rectangle {
		parent: root.stage
		anchors.fill: parent
		z: 50
		visible: root.path !== ""
		color: "#08070b"
		VideoOutput {
			id: video
			anchors.fill: parent
			fillMode: VideoOutput.PreserveAspectFit
		}
		Image { // before it's played: its first picture
			anchors.fill: parent
			visible: !root.playing && player.position === 0 && status === Image.Ready
			source: root.info?.frames?.length ? "file://" + root.info.frames[0] : ""
			fillMode: Image.PreserveAspectFit
			cache: false
		}
		MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggle() }
		Rectangle {
			anchors.centerIn: parent
			visible: !root.playing
			width: 64; height: 64; radius: 32
			color: Qt.alpha("black", 0.55)
			Icon { anchors.centerIn: parent; name: "play"; size: 26; color: "white" }
		}
	}

	// ================= in place of the timeline: the video's own =================
	Rectangle {
		parent: root.lineSpot
		anchors.fill: parent
		radius: 16
		color: AppLook.surface
		Rectangle {
			id: playButton
			anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
			width: 44; height: 44; radius: 22
			color: playHit.containsMouse ? Qt.lighter(Theme.slider, 1.1) : Theme.slider
			Icon { anchors.centerIn: parent; name: root.playing ? "pause" : "play"; size: 18; color: Theme.ink }
			MouseArea { id: playHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.toggle() }
		}
		Column {
			id: times
			anchors { left: playButton.right; leftMargin: 12; verticalCenter: parent.verticalCenter }
			width: 64
			Text { text: root.clock(root.at); color: Theme.text; font { pixelSize: 17; weight: Font.DemiBold; features: { "tnum": 1 } } }
			Text { text: "of " + root.clock(root.length); color: Theme.textDim; font { pixelSize: 12; features: { "tnum": 1 } } }
		}
		Item {
			id: strip
			anchors { left: times.right; right: parent.right; top: parent.top; bottom: parent.bottom; leftMargin: 10; rightMargin: 16; topMargin: 14; bottomMargin: 14 }
			Rectangle { anchors.fill: parent; radius: 8; color: Qt.alpha(Theme.text, 0.06) }
			Row {
				anchors.fill: parent
				clip: true
				Repeater {
					model: root.info?.frames ?? []
					Image {
						required property string modelData
						width: strip.width / Math.max(1, root.info.frames.length)
						height: strip.height
						source: "file://" + modelData
						fillMode: Image.PreserveAspectCrop
						asynchronous: true
						cache: false
					}
				}
			}
			Rectangle { // what's been played, lightly shaded
				width: strip.width * (root.length > 0 ? root.at / root.length : 0)
				height: parent.height
				color: Qt.alpha(Theme.slider, 0.22)
			}
			Text {
				anchors.centerIn: parent
				visible: !root.info
				text: "Getting the pictures…"
				color: Theme.textDim
				font.pixelSize: 12
			}
			Rectangle { // where it's at
				x: strip.width * (root.length > 0 ? root.at / root.length : 0) - 1
				y: -5
				width: 3; height: parent.height + 10; radius: 1.5
				color: "white"
			}
			MouseArea {
				anchors.fill: parent
				cursorShape: Qt.PointingHandCursor
				onPressed: mouse => root.seek(mouse.x / width)
				onPositionChanged: mouse => { if (pressed) root.seek(mouse.x / width); }
			}
		}
	}

	// ================= in place of the sound strip: its sound line =================
	Rectangle {
		parent: root.soundSpot
		anchors.fill: parent
		radius: 16
		color: AppLook.surface
		Row {
			id: soundHead
			x: 14; y: 12
			spacing: 8
			Icon { name: "sound"; size: 16; anchors.verticalCenter: parent.verticalCenter }
			Text { text: "Sound"; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } anchors.verticalCenter: parent.verticalCenter }
			Text { text: "Everything recorded, as one line"; color: Theme.textDim; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
		}
		Canvas {
			id: wave
			anchors { left: parent.left; right: parent.right; top: soundHead.bottom; bottom: parent.bottom; leftMargin: 14; rightMargin: 14; topMargin: 8; bottomMargin: 10 }
			readonly property var peaks: root.info?.peaks ?? []
			readonly property real share: root.length > 0 ? root.at / root.length : 0
			onPeaksChanged: requestPaint()
			onShareChanged: requestPaint()
			onWidthChanged: requestPaint()
			onHeightChanged: requestPaint()
			onPaint: {
				const g = getContext("2d");
				g.reset();
				const n = peaks.length;
				if (!n) return;
				const bars = Math.max(1, Math.floor(width / 3)); // a bar every 3 px
				const mid = height / 2, played = share * width;
				for (let b = 0; b < bars; b++) {
					const from = Math.floor(b * n / bars), to = Math.max(from + 1, Math.floor((b + 1) * n / bars));
					let v = 0;
					for (let i = from; i < to && i < n; i++) v = Math.max(v, peaks[i]);
					const x = b * width / bars, h = Math.max(2, v * (height - 4));
					g.fillStyle = x < played ? String(Theme.slider) : String(Qt.alpha(Theme.text, 0.35));
					g.fillRect(x, mid - h / 2, 2, h);
				}
				g.fillStyle = "white";
				g.fillRect(Math.max(0, played - 1), 0, 2, height);
			}
			Text {
				anchors.centerIn: parent
				visible: !!root.info && wave.peaks.length === 0
				text: root.info?.sound ? "Quiet the whole way" : "No sound in this recording"
				color: Theme.textDim
				font.pixelSize: 12
			}
			Text {
				anchors.centerIn: parent
				visible: !root.info
				text: "Getting the sound…"
				color: Theme.textDim
				font.pixelSize: 12
			}
			MouseArea {
				anchors.fill: parent
				cursorShape: Qt.PointingHandCursor
				onPressed: mouse => root.seek(mouse.x / width)
				onPositionChanged: mouse => { if (pressed) root.seek(mouse.x / width); }
			}
		}
	}
}
