pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import QtQuick

// linux-wallpaperengine, the separate program that plays Wallpaper Engine's moving scenes.
Singleton {
	id: root
	property bool available: false
	property string trouble: "" // path of the wallpaper it could not show

	// Its sound: a stream like any app's, kept at the wallpaper volume (Settings.sound). So is the
	// sound of a video wallpaper, which plays in the shell itself (VideoWallpaper.qml). The shell's
	// own streams are known by its process once tracked, so every app's playback stream is (before it
	// is tracked, a stream's properties are empty: only that it's a playback stream is known).
	readonly property var streams: Pipewire.nodes.values.filter(n => n.isStream && n.isSink)
	PwObjectTracker { objects: root.streams }
	function wallpaperSound(n: var): bool {
		return n.name === "linux-wallpaperengine" || pidOf(n) === Quickshell.processId;
	}
	// A stream's process. Qt's own PipeWire sound (a video wallpaper's, played in the shell) puts none on
	// the stream, only on its connection (client): that one is looked up once (pw-dump), then kept.
	// Without it the video's stream went unrecognised and kept whatever volume PipeWire remembered for
	// "quickshell", which could be 0.
	property var clientPids: ({}) // PipeWire client id -> its process
	property var asking: []
	function pidOf(n: var): int {
		const own = Number(n.properties["application.process.id"] || 0);
		if (own) return own;
		const c = String(n.properties["client.id"] || "");
		if (!c) return 0;
		if (c in clientPids) return clientPids[c];
		if (!asking.includes(c)) { asking = asking.concat([c]); Qt.callLater(askClient.next); }
		return 0;
	}
	Process {
		id: askClient
		property string asked: ""
		// the command set as each one starts (one changed while it runs isn't picked up)
		function next(): void {
			if (running || !root.asking.length) return;
			asked = root.asking[0];
			command = ["pw-dump", asked];
			running = true;
		}
		stdout: StdioCollector {
			onStreamFinished: {
				let pid = 0;
				try {
					const o = JSON.parse(text).find(x => String(x.id) === askClient.asked);
					const p = o?.info?.props ?? {};
					pid = Number(p["application.process.id"] || p["pipewire.sec.pid"] || 0);
				} catch (e) {}
				const m = Object.assign({}, root.clientPids);
				m[askClient.asked] = pid;
				root.clientPids = m;
				root.asking = root.asking.filter(x => x !== askClient.asked);
				Qt.callLater(askClient.next);
				root.tune();
			}
		}
	}
	function tune(): void {
		for (const n of streams) {
			if (!n.ready || !n.audio || !n.audio.volumes.length || !wallpaperSound(n)) continue;
			if (n.id in Duck.kept) continue; // lowered for a moment while another app plays (Duck.qml)
			if (Math.abs(n.audio.volume - Settings.sound) > 0.001) n.audio.volume = Settings.sound;
			if (n.audio.muted !== (Settings.sound <= 0)) n.audio.muted = Settings.sound <= 0;
		}
	}
	onStreamsChanged: tune()
	Connections { target: Settings; function onSoundChanged() { root.said(); root.tune(); } }

	// The mixer's wallpaper slider (Controls.qml). While other sounds have the wallpaper lowered (Duck.qml)
	// it shows how loud it really is, and moving it counts as your own say, as with any app's: the
	// wallpaper goes to that volume and stays there.
	function isLowered(n: var): bool {
		return n.id in Duck.kept && !!n.audio && (n.name === "linux-wallpaperengine"
			|| Number(n.properties["application.process.id"] || 0) === Quickshell.processId
			|| clientPids[String(n.properties["client.id"] ?? "")] === Quickshell.processId);
	}
	readonly property real level: {
		Duck.lowered; // kept has no signal of its own
		const n = streams.find(n => isLowered(n));
		return n ? n.audio.volume : Settings.sound;
	}
	function setLevel(v: real): void {
		Settings.set("sound", v);
		said(); // also when the saved volume was that already
	}
	function said(): void {
		for (const n of streams) if (isLowered(n)) { n.audio.volume = Settings.sound; Duck.byHand(n, Settings.sound); }
	}
	Instantiator {
		model: root.streams
		delegate: Connections {
			required property var modelData
			target: modelData
			function onReadyChanged() { root.tune(); }
		}
	}
	Instantiator { // set from elsewhere (PipeWire putting back a remembered volume): back to the wallpaper's
		model: root.streams
		delegate: Connections {
			required property var modelData
			target: modelData.audio
			function onVolumesChanged() { root.tune(); }
			function onMutedChanged() { root.tune(); }
		}
	}

	// Newer builds draw on whichever layer of the screen they are told (--layer): awl puts them on the
	// background one, under its desktop lyrics. Older ones always draw on the layer above, over them.
	property bool layers: false
	// Builds that can pause only for a full screen window in front (left alone, any full screen
	// window pauses it, even one minimised away, so scenes stood still), and not mute themselves
	// while another app plays (awl's ducking, Duck.qml, lowers it then instead)
	property bool pauseInFront: false
	property bool keepSound: false
	function check(): void { look.running = true; }
	Process {
		id: look
		running: true
		command: ["sh", "-c", "command -v linux-wallpaperengine >/dev/null || exit 1; h=$(linux-wallpaperengine --help 2>&1); "
			+ "echo \"$h\" | grep -q -e --layer && echo layers; echo \"$h\" | grep -q -e --fullscreen-pause-only-active && echo front; "
			+ "echo \"$h\" | grep -q -e --noautomute && echo sound; exit 0"]
		stdout: SplitParser { onRead: line => { if (line === "layers") root.layers = true; if (line === "front") root.pauseInFront = true; if (line === "sound") root.keepSound = true; } }
		onExited: code => root.available = code === 0
	}
	// Notices it soon after being installed.
	Timer {
		interval: 5000
		repeat: true
		running: !root.available && ["scene", "web"].includes(Wallpapers.current?.kind ?? "")
		onTriggered: root.check()
	}

	// Installing it builds it on this computer from its makers' source. Runs in awl's terminal, where
	// you see what it is going to do, agree to it, and give your password.
	function setUp(): void {
		Quickshell.execDetached({
			command: ["qs", "-p", Quickshell.shellPath("Terminal.qml")],
			environment: { AWL_RUN: "paru -S --needed linux-wallpaperengine-git" }
		});
	}
}
