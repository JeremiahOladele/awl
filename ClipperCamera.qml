import Quickshell
import QtQuick
import QtMultimedia

// Clipper's Camera tab: the camera live, a photo, or a recording with your voice. Made only while the
// tab is open (ClipperAppView.qml), so the camera is on only then, and the green camera dot shows.
// Photos go to the pictures folder and recordings to the videos folder, tagged Clipper › Camera in
// Files Plus. The view is mirrored like a mirror; what is saved is the right way round.
Item {
	id: root
	required property string pictures
	required property string videos
	signal saved(path: string)
	signal failed(why: string)

	property bool mirror: true
	property bool voice: true // record the mic with the camera
	readonly property bool recording: rec.recorderState !== MediaRecorder.StoppedState
	readonly property bool paused: rec.recorderState === MediaRecorder.PausedState

	// ---- which camera: an IR camera (the grey one for face unlock) only if it is all there is
	MediaDevices { id: devices }
	readonly property var cameras: {
		const all = devices.videoInputs;
		const usual = all.filter(c => !/\bIR\b|infrared/i.test(c.description));
		return usual.length ? usual : all;
	}
	property int which: 0
	readonly property var device: cameras.length ? cameras[Math.min(which, cameras.length - 1)] : null
	// The sharpest picture that still moves smoothly
	function bestFormat(dev: var): var {
		let best = null, score = -1;
		for (const f of dev?.videoFormats ?? []) {
			const px = f.resolution.width * f.resolution.height;
			const s = px * (f.maxFrameRate >= 24 ? 4 : 1);
			if (s > score) { score = s; best = f; }
		}
		return best;
	}

	function stamp(): string {
		const d = new Date(), two = n => String(n).padStart(2, "0");
		return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())} ${two(d.getHours())}-${two(d.getMinutes())}-${two(d.getSeconds())}`;
	}
	function tag(path: string): void {
		Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "tag", path, "-t", "Clipper/Camera", "--app", "Clipper"]);
	}
	Component.onCompleted: Quickshell.execDetached(["mkdir", "-p", pictures, videos])

	function photo(): void {
		if (!cam.active || !shot.readyForCapture) return;
		flash.restart();
		shot.captureToFile(pictures + "/Camera " + stamp() + ".jpg");
	}
	function record(): void {
		if (recording) { rec.stop(); return; }
		rec.outputLocation = "file://" + videos.split("/").map(encodeURIComponent).join("/") + "/" + encodeURIComponent("Camera " + stamp() + ".mp4");
		rec.record();
	}

	CaptureSession {
		camera: Camera {
			id: cam
			active: root.device !== null
			cameraDevice: root.device ?? devices.defaultVideoInput
			function fit(): void { const f = root.bestFormat(root.device); if (f) cameraFormat = f; }
			onCameraDeviceChanged: fit()
			Component.onCompleted: fit()
			onErrorOccurred: (error, text) => root.failed("The camera: " + (text || "it couldn't be opened"))
		}
		imageCapture: ImageCapture {
			id: shot
			onImageSaved: (id, path) => { root.tag(path); root.saved(path); }
			onErrorOccurred: (id, error, text) => root.failed("The photo wasn't saved: " + text)
		}
		recorder: MediaRecorder {
			id: rec
			quality: MediaRecorder.HighQuality
			mediaFormat {
				fileFormat: MediaFormat.MPEG4
				videoCodec: MediaFormat.VideoCodec.H264
				audioCodec: MediaFormat.AudioCodec.AAC
			}
			onRecorderStateChanged: if (recorderState === MediaRecorder.StoppedState && actualLocation.toString()) {
				const path = decodeURIComponent(actualLocation.toString().replace(/^file:\/\//, ""));
				root.tag(path);
				root.saved(path);
			}
			onErrorOccurred: (error, text) => root.failed("The recording stopped: " + text)
		}
		audioInput: root.voice ? mic : null
		videoOutput: view
	}
	AudioInput { id: mic }

	// ---- the picture
	Rectangle {
		id: screen
		anchors { left: parent.left; right: parent.right; top: parent.top; bottom: controls.top; bottomMargin: 14 }
		radius: 18
		color: "#08070c"
		clip: true
		VideoOutput {
			id: view
			anchors.fill: parent
			fillMode: VideoOutput.PreserveAspectFit
			transform: Scale { origin.x: view.width / 2; xScale: root.mirror ? -1 : 1 }
		}
		Column {
			anchors.centerIn: parent
			spacing: 10
			visible: root.device === null
			Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "camera"; size: 40; color: Theme.textDim }
			Text { anchors.horizontalCenter: parent.horizontalCenter; text: "No camera found"; color: Theme.textDim; font.pixelSize: 15 }
		}
		Rectangle { // the shutter: a white blink when a photo is taken
			id: blink
			anchors.fill: parent
			color: "white"
			opacity: 0
			SequentialAnimation on opacity {
				id: flash
				running: false
				NumberAnimation { to: 0.7; duration: 40 }
				NumberAnimation { to: 0; duration: Theme.ms(260) }
			}
		}
		Rectangle { // the time while recording
			visible: root.recording
			anchors { top: parent.top; horizontalCenter: parent.horizontalCenter; topMargin: 14 }
			width: timeText.implicitWidth + 36
			height: 32
			radius: 16
			color: Qt.alpha("#000000", 0.55)
			Rectangle { x: 12; anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: root.paused ? Theme.textDim : "#ff4d5e" }
			Text {
				id: timeText
				x: 28
				anchors.verticalCenter: parent.verticalCenter
				readonly property int secs: Math.floor(rec.duration / 1000)
				text: (root.paused ? "Paused · " : "") + Math.floor(secs / 60) + ":" + String(secs % 60).padStart(2, "0")
				color: "white"
				font { pixelSize: 13; features: { "tnum": 1 } }
			}
		}
	}

	// ---- the buttons
	Item {
		id: controls
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
		height: 76
		Row { // left: which camera, mirror
			anchors { left: parent.left; verticalCenter: parent.verticalCenter }
			spacing: 8
			PillButton {
				visible: root.cameras.length > 1
				height: 38
				text: root.device ? root.device.description : "Camera"
				icon: "camera"
				onClicked: if (!root.recording) root.which = (root.which + 1) % root.cameras.length
			}
			PillButton { height: 38; text: root.mirror ? "Mirrored" : "Not mirrored"; icon: "convert"; onClicked: root.mirror = !root.mirror }
		}
		Row { // middle: photo and record
			anchors.centerIn: parent
			spacing: 22
			Round { // photo
				enabled: root.device !== null && !root.recording
				opacity: enabled ? 1 : 0.4
				Rectangle { anchors.centerIn: parent; width: 44; height: 44; radius: 22; color: Theme.text }
				onClicked: root.photo()
				tip: "Take a photo"
			}
			Round { // record, or stop
				enabled: root.device !== null
				opacity: enabled ? 1 : 0.4
				Rectangle {
					anchors.centerIn: parent
					width: root.recording ? 24 : 44
					height: width
					radius: root.recording ? 6 : 22
					color: "#ff4d5e"
					Behavior on width { NumberAnimation { duration: Theme.ms(160) } }
				}
				onClicked: root.record()
				tip: root.recording ? "Stop and save" : "Record"
			}
		}
		Row { // right: pause, voice
			anchors { right: parent.right; verticalCenter: parent.verticalCenter }
			spacing: 8
			PillButton {
				visible: root.recording
				height: 38
				text: root.paused ? "Carry on" : "Pause"
				icon: root.paused ? "play" : "pause"
				onClicked: root.paused ? rec.record() : rec.pause()
			}
			PillButton {
				height: 38
				text: root.voice ? "With my voice" : "No sound"
				icon: root.voice ? "mic" : "micoff"
				onClicked: if (!root.recording) root.voice = !root.voice
			}
		}
	}

	Shortcut { sequence: "Space"; onActivated: root.photo() }
	Shortcut { sequence: "R"; onActivated: root.record() }

	component Round: Rectangle {
		id: round
		property string tip
		signal clicked
		width: 64
		height: 64
		radius: 32
		color: "transparent"
		border { width: 3; color: Qt.alpha(Theme.text, press.containsMouse ? 0.95 : 0.7) }
		MouseArea { id: press; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: round.clicked() }
	}
}
