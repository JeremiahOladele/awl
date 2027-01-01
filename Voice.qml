pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Voice: Lex (voice/lex.py) and the clean mic (voice/clean-mic.py), as Config › Voice sets them.
//  - Lex runs while it's on: hold Super+Space and speak (shell.qml, Key "lex"), or say its name when
//    the wake word is on. What it hears and does shows in the island (Island.qml).
//  - The clean mic is your mic with this computer's own sound taken out (echo cancelling) and RNNoise
//    taking the noise out, an input of its own ("awl clean mic"), run as a program of its own
//    (voice/clean-mic.py, which runs pipewire -c) while it's on. Lex and Notes listen to it; "for
//    every app" makes it the default input too, and puts back the one before when it's off.
Singleton {
	id: root
	property string state: "idle"     // idle | listening | thinking
	property real level: 0            // how loud, while listening
	property string heard: ""         // the last words heard
	property string reply: ""         // what Lex said back
	property bool understood: true
	property string problem: ""       // something missing (a package, a model)
	property var ready: ({})
	signal said()                     // something new to show: the island shows Lex

	// gaming mode turns Lex off (his models free their memory and the processor), and back on after
	readonly property bool lexOn: Settings.voiceOn && !Mode.lexOff
	readonly property string lexDir: Quickshell.shellPath("voice")

	// ---- the clean mic ----
	property bool rnnoise: false      // the noise-suppression-for-voice package is there
	property bool echoCancel: false   // PipeWire's WebRTC echo canceller is there (pipewire-audio)
	readonly property bool cleanOn: Settings.cleanMic && (rnnoise || echoCancel) && !restarting
	property bool cleanUp: false      // its input exists
	Process {
		id: haveRnnoise
		command: ["sh", "-c", "r=no; e=no; [ -e /usr/lib/ladspa/librnnoise_ladspa.so ] && r=yes; [ -e /usr/lib/spa-0.2/aec/libspa-aec-webrtc.so ] && e=yes; echo $r $e"]
		running: true
		stdout: StdioCollector { onStreamFinished: { const a = text.trim().split(" "); root.rnnoise = a[0] === "yes"; root.echoCancel = a[1] === "yes"; } }
	}
	Timer { interval: 30000; repeat: true; running: Settings.cleanMic && !root.rnnoise; onTriggered: haveRnnoise.running = true }
	// started again, a moment off, when the echo setting changes
	property bool restarting: false
	Timer { id: restartClean; interval: 400; onTriggered: root.restarting = false }
	// "Start it fresh" (Audio Labs): this clean mic stopped, every other copy of it ended (one left
	// behind by a crash, say), then started again from nothing. Apps listening to it lose it for a
	// moment; most pick it up again, some (a call already going) need their mic picked again.
	function freshCleanMic(): void {
		if (!Settings.cleanMic || stopOthers.running) return;
		root.restarting = true;
		stopOthers.running = true;
	}
	Process {
		id: stopOthers
		command: ["python3", Quickshell.shellPath("voice/clean-mic.py"), "--stop-others"]
		onRunningChanged: if (!running) restartClean.restart()
	}
	Process {
		id: clean
		command: ["python3", Quickshell.shellPath("voice/clean-mic.py")].concat(Settings.cleanMicEcho ? [] : ["--no-echo"]).concat(root.before ? ["--mic", root.before] : [])
		running: root.cleanOn
		onRunningChanged: { if (running) { cleanCheck.tries = 0; cleanCheck.restart(); } else { root.cleanUp = false; root.putDefaultBack(); } }
	}
	// its input shows up a moment after it starts
	Timer { id: cleanCheck; interval: 800; property int tries: 0; onTriggered: findClean.running = true }
	Process {
		id: findClean
		command: ["pactl", "list", "short", "sources"]
		stdout: StdioCollector {
			onStreamFinished: {
				root.cleanUp = /\bawl_clean_mic\b/.test(text);
				if (!root.cleanUp && clean.running && cleanCheck.tries++ < 10) cleanCheck.restart();
				else root.applyDefault();
			}
		}
	}
	property string before: ""        // the default input before the clean mic took over
	function applyDefault(): void {
		if (cleanUp && Settings.cleanMicEverywhere) {
			getDefault.running = true;
		} else putDefaultBack();
	}
	Process {
		id: getDefault
		command: ["pactl", "get-default-source"]
		stdout: StdioCollector {
			onStreamFinished: {
				const now = text.trim();
				if (now !== "awl_clean_mic") root.before = now;
				Quickshell.execDetached(["pactl", "set-default-source", "awl_clean_mic"]);
			}
		}
	}
	function putDefaultBack(): void {
		if (before === "") return;
		Quickshell.execDetached(["pactl", "set-default-source", before]);
		before = "";
	}
	Connections {
		target: Settings
		function onCleanMicEverywhereChanged() { root.applyDefault(); }
		// the computer's sound taken out or let through: clean-mic.py follows the setting itself, live,
		// without a restart (that would take the mic from a call going on)
	}
	// Your voice coming back out of the other person's speakers on a call, taken out of what you hear:
	// it waits for a call, and puts everything back when it's switched off (voice/call-echo.py)
	Process {
		command: ["python3", Quickshell.shellPath("voice/call-echo.py")]
		running: Settings.callEcho
	}
	// Block PC's other half: a screen share can send what this computer plays by itself, next to the
	// mic (Discord, a browser). While it's on, those recordings are silenced (voice/share-sound.py)
	property var shareBlocked: []     // the apps silenced right now
	Process {
		command: ["python3", Quickshell.shellPath("voice/share-sound.py")]
		running: Settings.cleanMicEcho
		stdout: SplitParser { onRead: line => { try { root.shareBlocked = JSON.parse(line).blocked ?? []; } catch (e) {} } }
		onRunningChanged: if (!running) root.shareBlocked = []
	}
	readonly property string mic: cleanUp ? "awl_clean_mic" : ""

	// ---- Lex ----
	Process {
		id: lex
		command: ["python3", root.lexDir + "/lex.py"]
		running: root.lexOn
		stdinEnabled: true
		stdout: SplitParser { onRead: line => root.got(line) }
		onRunningChanged: if (running) root.configure(); else { root.state = "idle"; root.level = 0; root.freeBrain(""); }
	}
	// Ollama keeps the brain's model loaded (about 2.5 GB) for 2 hours after it was last asked;
	// with Lex or its brain off, nothing will ask, so it is let go at once
	Process { id: unloadBrain }
	function freeBrain(keep: string): void {
		unloadBrain.command = ["python3", root.lexDir + "/brain.py", "unload"].concat(keep ? ["--keep", keep] : []);
		unloadBrain.running = true;
	}
	function send(m: var): void { if (lex.running) lex.write(JSON.stringify(m) + "\n"); }
	function configure(): void {
		send({ config: { wake: Settings.voiceWake, name: (Settings.voiceName || "Lex").trim().toLowerCase(), mic: root.mic, replies: Settings.voiceReplies, mine: Settings.voiceMine, brain: Settings.voiceBrain, brainModel: Settings.voiceBrainModel || "qwen2.5:3b", learn: Settings.voiceLearn, brainAuto: !Settings.voiceBrainSwitched, brainOnline: Settings.voiceBrainWhere === "online" ? (Settings.voiceBrainOnlineModel || "claude-haiku-5-5") : "" } });
	}
	// settings changing: told at once, but the name only once typing has stopped
	Timer { id: reconfigure; interval: 600; onTriggered: root.configure() }
	Connections {
		target: Settings
		function onVoiceWakeChanged() { root.configure(); }
		function onVoiceRepliesChanged() { root.configure(); }
		function onVoiceMineChanged() { root.configure(); }
		function onVoiceLearnChanged() { root.configure(); }
		function onVoiceBrainSwitchedChanged() { root.configure(); }
		function onVoiceBrainOnlineModelChanged() { root.configure(); }
		function onVoiceBrainWhereChanged() { root.configure(); if (Settings.voiceBrainWhere === "online") root.freeBrain(""); } // online: the model here isn't needed
		function onVoiceBrainChanged() { root.configure(); if (!Settings.voiceBrain) root.freeBrain(""); }
		function onVoiceBrainModelChanged() { root.configure(); if (Settings.voiceBrain && root.lexOn) root.freeBrain(Settings.voiceBrainModel || "qwen2.5:3b"); }
		function onVoiceNameChanged() { reconfigure.restart(); }
	}
	onMicChanged: configure()

	// the key: held is listening, at most 20 s
	property bool holding: false
	function press(): void {
		if (Settings.voiceOn && Mode.lexOff && !holding) { Clipper.say("Lex is off in gaming mode"); return; }
		if (!lex.running || holding) return;
		holding = true;
		holdCap.restart();
		listen();
	}
	function release(): void {
		if (!holding) return;
		holding = false;
		holdCap.stop();
		stop();
	}
	Timer { id: holdCap; interval: 20000; onTriggered: root.release() }
	function listen(): void { send({ listen: true }); }
	function stop(): void { send({ stop: true }); }
	function cancel(): void { send({ cancel: true }); }
	function doText(words: string): void { send({ text: words }); }

	// A command takes at most 15 s (lex.py's LIMIT): past that and a little, whatever happened, the island
	// stops showing "thinking" and says so, rather than leaving you waiting
	Timer {
		running: root.state === "thinking"
		interval: 17000
		onTriggered: root.got(JSON.stringify({ unknown: "", reply: "That was taking too long, so I stopped. Try again, or say it another way.", state: "idle" }))
	}
	function got(line: string): void {
		let m;
		try { m = JSON.parse(line); } catch (e) { return; }
		if (m.state !== undefined) { state = m.state; if (state !== "listening") level = 0; if (state === "listening") { heard = ""; reply = ""; said(); } }
		if (m.level !== undefined) level = m.level;
		if (m.heard !== undefined) heard = m.heard;
		if (m.did !== undefined) { understood = true; reply = m.reply ?? ""; said(); }
		if (m.unknown !== undefined) { understood = false; reply = m.reply ?? ""; if (reply) said(); }
		if (m.error !== undefined) { problem = m.error; reply = m.error; understood = false; said(); }
		if (m.brainSlow !== undefined) { // the brain here took too long, twice in a row (lex.py's too_slow)
			if (m.brainSlow.have && !Settings.voiceBrainSwitched) {
				Settings.set("voiceBrainSwitched", true); // once: picking the better one again keeps it
				Settings.set("voiceBrainModel", m.brainSlow.faster);
				Clipper.say((Settings.voiceName || "Lex") + " switched to its faster brain: the better one was too slow on this computer");
			} else if (!m.brainSlow.have && !Settings.voiceBrainSlow) {
				Settings.set("voiceBrainSlow", true);
				Clipper.say((Settings.voiceName || "Lex") + "'s brain is too slow on this computer: a faster one is in Config › Voice");
			}
		}
		if (m.ready !== undefined) { ready = m.ready; if (!Settings.voiceWake || m.ready.wake) problem = ""; }
	}
}
