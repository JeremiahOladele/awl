import Quickshell
import Quickshell.Io
import QtQuick
import QtMultimedia

AwlWindow {
	id: root
	title: "Clipper"
	solid: true
	movable: true // dragged aside, e.g. away from the compressor beside the start menu
	focus: true
	Keys.onEscapePressed: finish()
	Keys.onSpacePressed: if (video) player.playbackState === MediaPlayer.PlayingState ? player.pause() : player.play()

	property string path: Quickshell.env("AWL_CLIP") ?? ""
	readonly property string name: path.slice(path.lastIndexOf("/") + 1)
	readonly property bool video: /\.(mp4|mkv|webm|mov)$/i.test(path)
	readonly property string url: "file://" + path.split("/").map(encodeURIComponent).join("/")
	property var info: ({}) // seconds, w, h, sound
	property real bytes: 0
	property bool sound: true // keep the recording's sound
	property bool soundTaken: false
	property string note: ""
	property bool working: false
	function say(text: string): void { note = text; quiet.restart(); }
	Timer { id: quiet; interval: 3500; onTriggered: root.note = "" }
	readonly property real limitMB: ClipSettings.get("discordMB")
	readonly property bool fromDiscord: ClipSettings.get("quality") === "discord"

	// What it is
	Process {
		id: probe
		command: ["python3", Quickshell.shellPath("scripts/clipper.py"), "probe", root.path]
		running: root.path !== ""
		stdout: StdioCollector { onStreamFinished: { try { root.info = JSON.parse(text); } catch (e) {} } }
	}
	Process {
		id: sizer
		command: ["stat", "-c", "%s", root.path]
		running: root.path !== ""
		stdout: StdioCollector { onStreamFinished: root.bytes = Number(text.trim()) || 0 }
	}

	// Things done in order: the sound comes out first (when it is turned off), then the action
	property var then: null
	function withSound(action: var): void {
		if (!video || sound || soundTaken || !(info.sound ?? false)) { action(); return; }
		working = true;
		then = action;
		player.stop();
		muter.running = true;
	}
	Process {
		id: muter
		command: ["python3", Quickshell.shellPath("scripts/clipper.py"), "mute", root.path]
		onExited: code => {
			root.working = false;
			if (code === 0) { root.soundTaken = true; sizer.running = true; } else root.say("The sound couldn't be taken out.");
			const next = root.then; root.then = null;
			if (next) next();
		}
	}

	function copy(): void {
		withSound(() => {
			if (video) Quickshell.execDetached(["wl-copy", "-t", "text/uri-list", url]);
			else Quickshell.execDetached(["sh", "-c", 'wl-copy -t "$1" < "$2"', "sh", path.endsWith(".png") ? "image/png" : "image/jpeg", path]);
			say(video ? "Copied: paste it into a chat or another app" : "Picture copied");
		});
	}
	// Save as: Files Plus's own save box, then a copy goes there (the original stays in Clipper's folder)
	property string answerFile: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-clipper-save-" + Date.now() + ".json"
	function saveAs(): void {
		withSound(() => {
			const req = { mode: "save", title: "Save " + (video ? "the recording" : "the picture"), app: "Clipper", name: name,
				folder: Quickshell.env("HOME") + (video ? "/Videos" : "/Pictures"), out: answerFile, filters: [], multiple: false };
			saver.environment = { AWL_PICK: JSON.stringify(req) };
			saver.running = true;
		});
	}
	Process {
		id: saver
		command: ["qs", "-p", Quickshell.shellPath("FilePicker.qml")]
		onExited: answer.reload()
	}
	FileView {
		id: answer
		path: root.answerFile
		printErrors: false
		onLoaded: {
			let a; try { a = JSON.parse(text()); } catch (e) { return; }
			if (a.response !== 0 || !a.paths?.length) return;
			const dest = a.paths[0].replace(/^file:\/\//, "");
			Quickshell.execDetached(["cp", "-f", root.path, decodeURIComponent(dest)]);
			root.say("Saved to " + decodeURIComponent(dest).replace(Quickshell.env("HOME"), "~"));
		}
	}
	// Into the compressor (the start menu grows into it), to pick a strength there before it starts
	function compress(): void {
		withSound(() => {
			player.pause();
			Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("shell.qml"), "ipc", "call", "compress", "open", path]);
			say("Pick a strength in the start menu");
		});
	}
	// Into the converter (the start menu grows into it), to pick what it becomes
	function convert(): void {
		withSound(() => {
			player.pause();
			Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("shell.qml"), "ipc", "call", "convert", "open", path]);
			say("Pick a type in the start menu");
		});
	}
	function show(): void { Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "show", path]); }
	function toBin(): void {
		player.stop();
		duck(false);
		Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "bin", path]);
		Qt.quit();
	}
	function finish(): void { withSound(() => { if (heard) duck(false); Qt.quit(); }); }

	// While its sound plays, everything else (music in Flare…) plays quietly (Duck.qml, in the shell)
	readonly property bool heard: video && sound && (info.sound ?? true) && player.playbackState === MediaPlayer.PlayingState
	onHeardChanged: duck(heard)
	function duck(on: bool): void {
		Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("shell.qml"), "ipc", "call", "mixer", "duck", String(Quickshell.processId), String(on)]);
	}
	Component.onDestruction: if (heard) duck(false)

	// ---------------------------------------------------------------- the picture or recording
	Item {
		id: stage
		anchors { left: parent.left; right: parent.right; top: parent.top; bottom: bar.top; margins: 18; topMargin: 56 }
		Rectangle { anchors.fill: parent; radius: 16; color: Qt.alpha("#000000", 0.35) }
		Image {
			anchors { fill: parent; margins: 6 }
			visible: !root.video
			source: root.video ? "" : root.url
			fillMode: Image.PreserveAspectFit
			cache: false
			smooth: true
			mipmap: true
		}
		MediaPlayer {
			id: player
			source: root.video ? root.url : ""
			videoOutput: screen
			audioOutput: AudioOutput { muted: !root.sound; volume: 0.9 }
			Component.onCompleted: if (root.video) play()
		}
		VideoOutput { id: screen; anchors { fill: parent; margins: 6; bottomMargin: root.video ? 52 : 6 } visible: root.video }
		TapHandler { enabled: root.video; onTapped: player.playbackState === MediaPlayer.PlayingState ? player.pause() : player.play() }
		// Play, and where it is
		Row {
			visible: root.video
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 12 }
			height: 32
			spacing: 12
			Rectangle {
				width: 32; height: 32; radius: 16
				color: Qt.alpha(Theme.text, playHit.containsMouse ? 0.18 : 0.1)
				Icon { anchors.centerIn: parent; name: player.playbackState === MediaPlayer.PlayingState ? "pause" : "play"; size: 16 }
				MouseArea { id: playHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: player.playbackState === MediaPlayer.PlayingState ? player.pause() : player.play() }
			}
			Item {
				width: parent.width - 32 - timeText.width - 24
				height: 32
				Rectangle { id: track; anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 6; radius: 3; color: Qt.alpha(Theme.text, 0.16) }
				Rectangle { anchors.verticalCenter: parent.verticalCenter; width: track.width * (player.duration ? player.position / player.duration : 0); height: 6; radius: 3; color: Theme.slider }
				MouseArea {
					anchors.fill: parent
					cursorShape: Qt.PointingHandCursor
					function seek(x: real): void { if (player.duration) player.position = Math.max(0, Math.min(1, x / width)) * player.duration; }
					onPressed: mouse => seek(mouse.x)
					onPositionChanged: mouse => { if (pressed) seek(mouse.x); }
				}
			}
			Text {
				id: timeText
				anchors.verticalCenter: parent.verticalCenter
				readonly property var t: s => Math.floor(s / 60) + ":" + String(Math.floor(s % 60)).padStart(2, "0")
				text: t(player.position / 1000) + " / " + t(player.duration / 1000)
				color: Theme.text
				font.pixelSize: 12
			}
		}
	}

	// Its name and what it is
	Column {
		x: 24
		y: 12
		Text { text: root.name; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
		Text {
			textFormat: Text.StyledText
			text: {
				const i = root.info, mb = (root.bytes / 1e6).toFixed(root.bytes < 1e7 ? 1 : 0);
				const parts = [root.video ? "Recording" : "Picture"];
				if (i.w) parts.push(i.w + " × " + i.h);
				if (root.video && i.seconds) parts.push(Math.floor(i.seconds / 60) + ":" + String(Math.floor(i.seconds % 60)).padStart(2, "0"));
				parts.push(mb + " MB");
				if (root.video && root.fromDiscord) parts.push(root.bytes <= root.limitMB * 1e6 ? `<font color="${Theme.good}">fits Discord (${root.limitMB} MB)</font>` : `<font color="${Theme.warning}">over Discord's ${root.limitMB} MB</font>`);
				return parts.join("  ·  ");
			}
			color: Theme.textDim
			font.pixelSize: 12
		}
	}

	// ---------------------------------------------------------------- what to do with it
	Item {
		id: bar
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
		height: 68
		Row {
			x: 24
			anchors.verticalCenter: parent.verticalCenter
			spacing: 10
			// The recording's sound: off takes it out before it is copied or saved
			Rectangle {
				visible: root.video && (root.info.sound ?? false) && !root.soundTaken
				width: soundText.width + 52; height: 36; radius: 18
				color: root.sound ? Qt.alpha(Theme.text, soundHit.containsMouse ? 0.16 : 0.08) : Qt.alpha(Theme.warning, 0.3)
				Icon { x: 14; anchors.verticalCenter: parent.verticalCenter; name: root.sound ? "sound" : "soundoff"; size: 17 }
				Text { id: soundText; x: 38; anchors.verticalCenter: parent.verticalCenter; text: root.sound ? "Sound on" : "Sound off: it goes when you copy, save or close"; color: Theme.text; font.pixelSize: 13 }
				MouseArea { id: soundHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.sound = !root.sound }
			}
			Text { visible: root.soundTaken || (root.video && root.info.sound === false); anchors.verticalCenter: parent.verticalCenter; text: "No sound"; color: Theme.textDim; font.pixelSize: 13 }
			Text { visible: root.note !== "" || root.working; anchors.verticalCenter: parent.verticalCenter; text: root.working ? "Taking the sound out…" : root.note; color: Theme.text; font.pixelSize: 13 }
		}
		Row {
			anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
			spacing: 8
			PillButton { height: 36; text: root.width < 1200 ? "Show" : "Show in Files Plus"; icon: "folder"; onClicked: root.show() }
			PillButton { height: 36; text: "Delete"; icon: "trash"; onClicked: root.toBin() }
			PillButton { height: 36; text: "Compress"; icon: "compress"; onClicked: root.compress() }
			PillButton { height: 36; text: "Convert"; icon: "convert"; onClicked: root.convert() }
			PillButton { height: 36; text: "Save as…"; icon: "download"; onClicked: root.saveAs() }
			PillButton { height: 36; text: "Copy"; icon: "copy"; onClicked: root.copy() }
			PillButton { height: 36; text: "Done"; icon: "check"; strong: true; onClicked: root.finish() }
		}
	}
}
