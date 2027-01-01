import Quickshell
import Quickshell.Io
import QtQuick
import QtMultimedia

// Audio Labs' window (AudioLabs.qml): how you sound, worked on the way a sound editor does.
// Record a take of your voice; it's drawn as a long waveform, before and after, and split into the
// six parts a voice is made of (body, tone, clarity, grit, S sounds, air), each with its own lane.
// Pick the whole voice or a part to change it; the take is worked out again at once (labrender.py,
// with the same chain and plugins as the live mic), so a change is heard on the same words, and
// Before / After flips between the two while it plays. The knobs are kept in
// ~/.config/awl/audio-labs.json, which the clean mic (voice/clean-mic.py) follows live.
AppWindow {
	id: root
	title: "Audio Labs"
	barHeight: 58
	focus: true
	Keys.onSpacePressed: root.playPause()

	readonly property string script: Quickshell.shellPath("scripts/audio-labs.py")

	// ---- the knobs (voicechain.py's DEFAULTS)
	readonly property var parts: [
		{ key: "body", name: "Body", range: "below 250 Hz", color: "#e9a77b",
			about: "The low weight of your voice: warmth, chest. Too much sounds boomy or muffled." },
		{ key: "tone", name: "Tone", range: "250 Hz – 1.2 kHz", color: "#d9bf6a",
			about: "The core of your voice. Too much sounds boxy, like talking into a cup." },
		{ key: "clarity", name: "Clarity", range: "1.2 – 3 kHz", color: "#7fe0a4",
			about: "Where words are understood. Up for clearer speech, down if it's honky." },
		{ key: "grit", name: "Grit", range: "3 – 6 kHz", color: "#ff8f6b",
			about: "Rasp, harshness and static ride here. Even it out and turn it down for a smoother voice." },
		{ key: "hiss", name: "S sounds", range: "6 – 10 kHz", color: "#8fc7ff",
			about: "Hissing S, T and SH sounds, and mic hiss. Evening it out tames sharp S sounds." },
		{ key: "air", name: "Air", range: "above 10 kHz", color: "#c9a8ff",
			about: "Breath and shine at the very top. Up for an open, bright voice, down for a softer one." }
	]
	readonly property var defaults: LabVoices.defaults // the knobs as they start, shared with the status menu
	property var c: Object.assign({}, defaults)
	function knob(key: string): real { return c[key] ?? defaults[key]; }
	function put(key: string, value: real): void {
		const next = Object.assign({}, c);
		next[key] = Math.round(value * 1000) / 1000;
		c = next;
		saveSoon.restart();
	}
	function putAll(values: var): void { c = Object.assign({}, defaults, values); saveSoon.restart(); }
	function resetPart(key: string): void {
		const next = Object.assign({}, c);
		next[key + "Level"] = 0;
		next[key + "Even"] = 0;
		c = next;
		saveSoon.restart();
	}
	// "Start it fresh": the shell (Voice.qml) ends every clean mic and starts one again
	property bool freshening: false
	function freshen(): void {
		freshening = true;
		Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("shell.qml"), "ipc", "call", "voice", "freshCleanMic"]);
		freshDone.restart();
	}
	Timer { id: freshDone; interval: 3500; onTriggered: { root.freshening = false; look.running = true; } }
	readonly property string knobsPath: Quickshell.env("HOME") + "/.config/awl/audio-labs.json"
	Timer { id: saveSoon; interval: 60; onTriggered: { file.setText(JSON.stringify(root.c, null, 2) + "\n"); renderSoon.restart(); } }
	FileView {
		id: file
		path: root.knobsPath
		printErrors: false
		watchChanges: true
		onFileChanged: reload()
		onLoaded: {
			try {
				const got = JSON.parse(text());
				const old = { warmth: "bodyLevel", presence: "clarityLevel", air: "airLevel" }; // the first Audio Labs
				for (const k in old) if (typeof got[k] === "number" && got[old[k]] === undefined) got[old[k]] = got[k];
				const next = Object.assign({}, root.defaults);
				for (const k in root.defaults) if (typeof got[k] === "number") next[k] = got[k];
				root.c = next;
			} catch (e) {}
		}
	}

	// ---- ready-made voices
	readonly property var voices: LabVoices.voices // in LabVoices.qml, so the status menu can offer them too
	// ---- your own voices, saved from the knobs: ~/.config/awl/audio-labs-voices.json
	property var mine: []
	readonly property var allVoices: mine.map(v => ({ name: v.name, about: "Your voice", set: v.set, own: true })).concat(voices)
	property bool naming: false
	function saveVoice(name: string): void {
		name = name.trim();
		if (name === "") return;
		const set = {};
		for (const k in defaults) if (Math.abs(knob(k) - defaults[k]) > 0.0005) set[k] = knob(k);
		mine = mine.filter(v => v.name.toLowerCase() !== name.toLowerCase()).concat([{ name: name, set: set }]);
		mineFile.setText(JSON.stringify(mine, null, 2) + "\n");
		naming = false;
	}
	function forgetVoice(name: string): void {
		mine = mine.filter(v => v.name !== name);
		mineFile.setText(JSON.stringify(mine, null, 2) + "\n");
	}
	FileView {
		id: mineFile
		path: Quickshell.env("HOME") + "/.config/awl/audio-labs-voices.json"
		printErrors: false
		watchChanges: true
		onFileChanged: reload()
		onLoaded: {
			try {
				const got = JSON.parse(text());
				if (Array.isArray(got)) root.mine = got.filter(v => v && typeof v.name === "string" && v.set && typeof v.set === "object");
			} catch (e) {}
		}
	}
	function matches(v: var): bool {
		const want = Object.assign({}, defaults, v.set);
		return Object.keys(defaults).every(k => Math.abs(knob(k) - want[k]) < 0.01);
	}

	// ---- what is there: the clean mic running, RNNoise, swh-plugins
	property bool up: false
	property var plugins: []
	readonly property bool rnnoise: plugins.includes("librnnoise_ladspa.so")
	readonly property bool swh: plugins.includes("sc4m_1916.so") && plugins.includes("pitch_scale_1194.so")
	Process {
		id: look
		command: ["sh", "-c", "pactl list short sources | cut -f2; echo ---; ls /usr/lib/ladspa 2>/dev/null"]
		stdout: StdioCollector {
			onStreamFinished: {
				const [srcs, libs] = text.split("---\n");
				root.up = srcs.split("\n").includes("awl_clean_mic");
				root.plugins = (libs ?? "").split("\n").filter(l => l);
			}
		}
	}
	Timer { interval: 3000; running: true; repeat: true; triggeredOnStart: true; onTriggered: if (!look.running) look.running = true }

	// ---- the take: recorded from the mic as it comes in, then worked out with the knobs
	readonly property string labDir: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/awl/audio-labs"
	readonly property string takeFile: labDir + "/take.wav"
	readonly property string outDir: labDir + "/out"
	readonly property real takeSeconds: 12
	property var view: null
	readonly property bool haveTake: view !== null
	property var liveLevels: []
	property real recordStarted: 0
	property real now: 0

	Process {
		id: recorder
		command: ["python3", root.script, "record", root.takeFile, String(root.takeSeconds)]
		stdout: SplitParser {
			onRead: line => {
				if (line.startsWith("lvl ")) { root.liveLevels.push(Number(line.slice(4))); liveWave.requestPaint(); }
			}
		}
		onRunningChanged: if (!running) root.renderNow()
	}
	function record(): void {
		if (recorder.running) { recorder.signal(15); return; }
		stopPlaying();
		liveLevels = [];
		recordStarted = Date.now();
		recorder.running = true;
	}
	Timer { running: recorder.running; repeat: true; interval: 100; onTriggered: root.now = Date.now() }

	// working it out: a worker kept running (loading its maths takes longer than the work), one take
	// at a time; a change while it works is worked out right after
	property bool working: false
	property bool renderAgain: false
	Process {
		id: worker
		running: true
		stdinEnabled: true
		command: ["python3", root.script, "serve"]
		stdout: SplitParser {
			onRead: line => {
				if (line.startsWith("error")) console.warn("Audio Labs:", line);
				if (line === "ok" || line.startsWith("error")) {
					root.working = false;
					if (line === "ok") viewFile.reload(); // a file that wasn't there isn't watched
					if (root.renderAgain) { root.renderAgain = false; root.renderNow(); }
				}
			}
		}
		onRunningChanged: if (!running) { root.working = false; restartWorker.start(); }
	}
	Timer { id: restartWorker; interval: 1000; onTriggered: worker.running = true }
	function renderNow(): void {
		if (working) { renderAgain = true; return; }
		working = true;
		worker.write(takeFile + "\t" + knobsPath + "\t" + outDir + "\n");
	}
	Timer { id: renderSoon; interval: 250; onTriggered: if (root.haveTake && !recorder.running) root.renderNow() }

	FileView {
		id: viewFile
		path: root.outDir + "/view.json"
		printErrors: false
		watchChanges: true
		onFileChanged: reload()
		onLoaded: {
			try { root.view = JSON.parse(text()); } catch (e) { return; }
			root.reloadAfter();
		}
	}

	// ---- listening: before and after play together, one of them heard; Before / After flips at once
	property string hear: "after" // or "before"
	property string solo: ""      // a part playing alone
	readonly property bool playing: afterPlayer.playbackState === MediaPlayer.PlayingState || partPlayer.playbackState === MediaPlayer.PlayingState
	readonly property real position: solo ? partPlayer.position : afterPlayer.position
	readonly property real duration: Math.max(1, (view?.seconds ?? 1) * 1000)
	MediaPlayer {
		id: beforePlayer
		source: root.haveTake ? "file://" + root.takeFile : ""
		audioOutput: AudioOutput { volume: root.hear === "before" ? 1 : 0 }
	}
	MediaPlayer {
		id: afterPlayer
		source: root.haveTake ? "file://" + root.outDir + "/after.wav" : ""
		audioOutput: AudioOutput { volume: root.hear === "after" ? 1 : 0 }
		onPlaybackStateChanged: if (playbackState === MediaPlayer.StoppedState) beforePlayer.stop()
	}
	MediaPlayer { id: partPlayer; audioOutput: AudioOutput { volume: 1 } }
	Timer { // the two kept in step
		running: afterPlayer.playbackState === MediaPlayer.PlayingState
		repeat: true
		interval: 800
		onTriggered: if (Math.abs(beforePlayer.position - afterPlayer.position) > 40) beforePlayer.position = afterPlayer.position
	}
	function reloadAfter(): void { // worked out again: the same moment, the new sound
		const at = afterPlayer.position, was = afterPlayer.playbackState === MediaPlayer.PlayingState;
		afterPlayer.source = "";
		afterPlayer.source = "file://" + outDir + "/after.wav";
		beforePlayer.source = "";
		beforePlayer.source = "file://" + takeFile;
		if (was) { afterPlayer.position = at; beforePlayer.position = at; afterPlayer.play(); beforePlayer.play(); }
		if (solo) { partPlayer.source = ""; partPlayer.source = "file://" + outDir + "/parts/" + solo + ".wav"; }
	}
	function playPause(): void {
		if (!haveTake || recorder.running) return;
		if (solo) { stopPlaying(); return; }
		if (afterPlayer.playbackState === MediaPlayer.PlayingState) { afterPlayer.pause(); beforePlayer.pause(); }
		else { beforePlayer.position = afterPlayer.position; afterPlayer.play(); beforePlayer.play(); }
	}
	function stopPlaying(): void { afterPlayer.stop(); beforePlayer.stop(); partPlayer.stop(); solo = ""; }
	function seek(at: real): void {
		const ms = Math.max(0, Math.min(1, at)) * duration;
		afterPlayer.position = ms;
		beforePlayer.position = ms;
	}
	function playPart(key: string): void {
		if (solo === key) { stopPlaying(); return; }
		afterPlayer.stop(); beforePlayer.stop();
		solo = key;
		partPlayer.source = "file://" + outDir + "/parts/" + key + ".wav";
		partPlayer.play();
	}
	Connections { target: partPlayer; function onPlaybackStateChanged() { if (partPlayer.playbackState === MediaPlayer.StoppedState) root.solo = ""; } }

	// ---- what's picked: "" is the whole voice, else a part
	property string picked: ""
	readonly property var pickedPart: parts.find(p => p.key === picked) ?? null

	IpcHandler {
		target: "audiolabs"
		function show(): void {}
		function knobs(): string { return JSON.stringify(root.c); }
		function voice(name: string): void { const v = root.allVoices.find(x => x.name === name); if (v) root.putAll(v.set); }
		function save(name: string): void { root.saveVoice(name); }
		function forget(name: string): void { root.forgetVoice(name); }
		function pick(part: string): void { root.picked = part; }
		function state(): string { return JSON.stringify({ take: root.haveTake, recording: recorder.running, working: root.working, playing: root.playing }); }
	}

	// ================= left: voices, the take, the parts =================
	Flickable {
		id: mainFlick
		anchors { left: parent.left; right: side.left; top: parent.top; bottom: parent.bottom; topMargin: 6; leftMargin: 18; rightMargin: 16; bottomMargin: 18 }
		contentHeight: mainCol.height + 8
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		Column {
			id: mainCol
			width: parent.width
			spacing: 12

			// voices
			Flow {
				width: parent.width
				spacing: 8
				Repeater {
					model: root.allVoices
					Rectangle {
						id: chip
						required property var modelData
						readonly property bool chosen: root.matches(modelData)
						readonly property bool usable: root.swh || !(modelData.set.pitch)
						readonly property bool own: modelData.own === true
						width: chipWords.width + 26 + (own ? 22 : 0)
						height: 34
						radius: 17
						opacity: usable ? 1 : 0.45
						color: chosen ? Qt.alpha(Theme.slider, 0.3) : chipPress.containsMouse ? AppLook.raised : AppLook.surface
						border { width: chosen ? 1 : 0; color: Theme.slider }
						Text { id: chipWords; x: 13; anchors.verticalCenter: parent.verticalCenter; text: chip.modelData.name; color: Theme.text; font { pixelSize: 13; weight: chip.chosen ? Font.DemiBold : Font.Normal } }
						MouseArea { id: chipPress; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; enabled: chip.usable; onClicked: root.putAll(chip.modelData.set) }
						ToolTipText { shown: chipPress.containsMouse && !forgetPress.containsMouse; text: chip.modelData.about }
						// your own voices can be taken away again
						Icon {
							visible: chip.own
							anchors { right: parent.right; rightMargin: 11; verticalCenter: parent.verticalCenter }
							name: "close"; size: 13
							color: forgetPress.containsMouse ? Theme.danger : Theme.textDim
							MouseArea { id: forgetPress; anchors { fill: parent; margins: -6 } hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.forgetVoice(chip.modelData.name) }
							ToolTipText { shown: forgetPress.containsMouse; text: "Take this voice away" }
						}
					}
				}
				// save the knobs as they are now as a voice of your own
				Rectangle {
					visible: !root.naming
					readonly property bool saved: root.allVoices.some(v => root.matches(v))
					width: saveRow.width + 26
					height: 34
					radius: 17
					color: savePress.containsMouse ? AppLook.raised : "transparent"
					border { width: 1; color: Qt.alpha(Theme.text, 0.22) }
					Row {
						id: saveRow
						anchors.centerIn: parent
						spacing: 6
						Icon { name: "plus"; size: 14; color: Theme.text; anchors.verticalCenter: parent.verticalCenter }
						Text { text: "Save as a voice"; color: Theme.text; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
					}
					MouseArea { id: savePress; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.naming = true; nameField.text = ""; nameField.take(); } }
					ToolTipText { shown: savePress.containsMouse; text: "Keep the knobs as they are now, under a name" }
				}
				Row {
					visible: root.naming
					spacing: 6
					Field {
						id: nameField
						width: 200; height: 34
						hint: "Name your voice"
						onAccepted: root.saveVoice(text)
						Keys.onEscapePressed: root.naming = false
					}
					PillButton { height: 34; strong: true; text: "Save"; icon: "check"; onClicked: root.saveVoice(nameField.text) }
					PillButton { height: 34; text: "Cancel"; onClicked: root.naming = false }
				}
			}

			// the take
			Rectangle {
				id: takeCard
				width: parent.width
				height: 262
				radius: 18
				color: root.picked === "" ? Qt.alpha(Theme.slider, 0.1) : AppLook.surface
				border { width: root.picked === "" ? 1 : 0; color: Qt.alpha(Theme.slider, 0.6) }

				Row {
					id: takeTop
					anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
					spacing: 8
					PillButton {
						height: 36
						strong: !recorder.running
						tone: recorder.running ? Theme.danger : Theme.text
						text: recorder.running ? "Stop · " + Math.max(0, Math.ceil(root.takeSeconds - (root.now - root.recordStarted) / 1000)) + " s"
							: root.haveTake ? "Record again" : "Record your voice"
						icon: recorder.running ? "stop" : "record"
						onClicked: root.record()
					}
					PillButton {
						height: 36
						visible: root.haveTake && !recorder.running
						text: root.playing && !root.solo ? "Pause" : "Play"
						icon: root.playing && !root.solo ? "pause" : "play"
						onClicked: root.playPause()
					}
					// Before / After
					Rectangle {
						visible: root.haveTake && !recorder.running
						width: 172
						height: 36
						radius: 18
						color: AppLook.surface
						Rectangle {
							x: root.hear === "before" ? 3 : parent.width / 2
							y: 3
							width: parent.width / 2 - 3
							height: parent.height - 6
							radius: height / 2
							color: Qt.alpha(Theme.slider, 0.35)
							Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
						}
						Row {
							anchors.fill: parent
							Repeater {
								model: [["before", "Before"], ["after", "After"]]
								Item {
									required property var modelData
									width: 86
									height: 36
									Text { anchors.centerIn: parent; text: parent.modelData[1]; color: Theme.text; font { pixelSize: 13; weight: root.hear === parent.modelData[0] ? Font.DemiBold : Font.Normal } }
									MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.hear = parent.modelData[0]; if (root.solo) root.stopPlaying(); } }
								}
							}
						}
					}
					Text {
						anchors.verticalCenter: parent.verticalCenter
						visible: root.working
						text: "Working…"
						color: Theme.textDim
						font.pixelSize: 12
					}
				}

				// the long waveform
				Item {
					id: waveArea
					anchors { left: parent.left; right: parent.right; top: takeTop.bottom; bottom: takeNumbers.top; margins: 14; topMargin: 10; bottomMargin: 6 }
					Rectangle { anchors.fill: parent; radius: 12; color: Qt.alpha(Theme.text, 0.04) }
					Wave {
						anchors { fill: parent; margins: 6 }
						visible: root.haveTake && !recorder.running
						before: root.view?.before ?? []
						after: root.view?.after ?? []
						tone: Theme.slider
						heard: root.hear
					}
					Canvas { // while recording: the take as it comes in
						id: liveWave
						anchors { fill: parent; margins: 6 }
						visible: recorder.running
						onPaint: {
							const ctx = getContext("2d");
							ctx.reset();
							const n = root.takeSeconds * 25, w = width / n, mid = height / 2;
							ctx.fillStyle = Theme.danger;
							for (let i = 0; i < root.liveLevels.length; i++) {
								const h = Math.max(1, Math.pow(Math.min(1, root.liveLevels[i] * 1.6), 0.6) * (mid - 2));
								ctx.fillRect(i * w, mid - h, Math.max(1, w - 1), h * 2);
							}
						}
					}
					Rectangle { // where it's playing
						visible: root.haveTake && !recorder.running && !root.solo && root.position > 0
						x: 6 + (parent.width - 12) * Math.min(1, root.position / root.duration)
						y: 4
						width: 2
						height: parent.height - 8
						radius: 1
						color: Theme.text
					}
					Column {
						anchors.centerIn: parent
						visible: !root.haveTake && !recorder.running
						spacing: 6
						width: Math.min(parent.width - 40, 460)
						Text { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: root.working ? "Working it out…" : "Record a few seconds of your voice"; color: Theme.text; font { pixelSize: 16; weight: Font.DemiBold } }
						Text {
							width: parent.width
							horizontalAlignment: Text.AlignHCenter
							wrapMode: Text.Wrap
							text: "Talk normally for up to " + root.takeSeconds + " seconds, loud and quiet. Every change you make is then heard on those same words, before and after."
							color: Theme.textDim
							font.pixelSize: 12
						}
					}
					MouseArea {
						anchors.fill: parent
						enabled: root.haveTake && !recorder.running
						cursorShape: Qt.PointingHandCursor
						onClicked: m => { root.picked = ""; root.seek((m.x - 6) / (width - 12)); }
					}
				}

				Row {
					id: takeNumbers
					anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 14; bottomMargin: 12 }
					spacing: 18
					visible: root.haveTake
					readonly property var b: root.view?.numbers?.before ?? {}
					readonly property var a: root.view?.numbers?.after ?? {}
					Stat { label: "Loud vs quiet phrases"; from: (takeNumbers.b.loud ?? NaN) - (takeNumbers.b.quiet ?? NaN); to: (takeNumbers.a.loud ?? NaN) - (takeNumbers.a.quiet ?? NaN); unit: " dB"; lowerBetter: true }
					Stat { label: "Loudness"; from: takeNumbers.b.level ?? NaN; to: takeNumbers.a.level ?? NaN; unit: " dB" }
					Stat { label: "Loudest peak"; from: takeNumbers.b.peak ?? NaN; to: takeNumbers.a.peak ?? NaN; unit: " dB" }
					Stat { label: "Grit"; from: root.view?.parts?.grit?.numbers?.before?.level ?? NaN; to: root.view?.parts?.grit?.numbers?.after?.level ?? NaN; unit: " dB"; lowerBetter: true }
				}
			}

			// the parts
			Row {
				spacing: 8
				Text { text: "The parts of your voice"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
				Text { anchors.baseline: parent.children[0].baseline; text: "pick one to change it"; color: Theme.textDim; font.pixelSize: 12 }
			}
			Repeater {
				model: root.parts
				Rectangle {
					id: lane
					required property var modelData
					readonly property string key: modelData.key
					readonly property bool chosen: root.picked === key
					readonly property var info: root.view?.parts?.[key] ?? null
					readonly property real level: root.knob(key + "Level")
					readonly property real even: root.knob(key + "Even")
					width: mainCol.width
					height: 66
					radius: 14
					color: chosen ? Qt.alpha(modelData.color, 0.14) : lanePress.containsMouse ? AppLook.raised : AppLook.surface
					border { width: chosen ? 1 : 0; color: Qt.alpha(modelData.color, 0.7) }
					MouseArea { id: lanePress; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.picked = lane.chosen ? "" : lane.key }
					Column {
						id: laneWords
						anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
						width: 150
						spacing: 2
						Row {
							spacing: 7
							Rectangle { width: 9; height: 9; radius: 5; color: lane.modelData.color; anchors.verticalCenter: parent.verticalCenter }
							Text { text: lane.modelData.name; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
						}
						Text { text: lane.modelData.range; color: Theme.textDim; font.pixelSize: 11 }
						Text {
							text: [Math.abs(lane.level) >= 0.25 ? (lane.level > 0 ? "+" : "") + lane.level.toFixed(1) + " dB" : "",
								lane.even >= 0.03 ? "even " + Math.round(lane.even * 100) + "%" : ""].filter(t => t).join(" · ") || " "
							color: lane.modelData.color
							font.pixelSize: 11
						}
					}
					Wave {
						anchors { left: laneWords.right; right: soloButton.left; top: parent.top; bottom: parent.bottom; margins: 8; leftMargin: 4 }
						visible: root.haveTake && !recorder.running
						before: lane.info?.before ?? []
						after: lane.info?.after ?? []
						tone: lane.modelData.color
						heard: root.hear
					}
					Rectangle {
						visible: root.haveTake && !recorder.running && root.position > 0 && (!root.solo || root.solo === lane.key)
						x: laneWords.width + 18 + (soloButton.x - laneWords.width - 22) * Math.min(1, root.position / root.duration)
						y: 8
						width: 1.5
						height: parent.height - 16
						color: Qt.alpha(Theme.text, 0.7)
					}
					Item {
						id: soloButton
						anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
						width: 38
						height: 38
						visible: root.haveTake && !recorder.running
						Rectangle { anchors.fill: parent; radius: 19; color: root.solo === lane.key ? Qt.alpha(lane.modelData.color, 0.35) : soloPress.containsMouse ? AppLook.raised : "transparent" }
						Icon { anchors.centerIn: parent; name: root.solo === lane.key ? "stop" : "sound"; size: 18 }
						MouseArea { id: soloPress; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.playPart(lane.key) }
						ToolTipText { shown: soloPress.containsMouse; text: "Hear this part alone" }
					}
				}
			}
		}
	}
	FilesScrollBar { flick: mainFlick; anchors { right: mainFlick.right; top: mainFlick.top; bottom: mainFlick.bottom; rightMargin: -10 } }

	// ================= right: what's picked =================
	Flickable {
		id: side
		anchors { right: parent.right; top: parent.top; bottom: parent.bottom; topMargin: 6; rightMargin: 18; bottomMargin: 18 }
		width: 360
		contentHeight: sideCol.height + 10
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		Column {
			id: sideCol
			width: parent.width - 14
			spacing: 10

			// the clean mic itself
			Rectangle {
				width: parent.width
				height: micCol.height + 24
				radius: 16
				color: AppLook.surface
				Column {
					id: micCol
					x: 14; y: 12
					width: parent.width - 28
					spacing: 8
					Row {
						width: parent.width
						spacing: 10
						Icon { anchors.verticalCenter: parent.verticalCenter; name: Settings.cleanMic ? "mic" : "micoff"; size: 20 }
						Column {
							width: parent.width - 20 - 10 - 56
							anchors.verticalCenter: parent.verticalCenter
							Text { text: "Clean mic"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
							Text { width: parent.width; wrapMode: Text.Wrap; text: !Settings.cleanMic ? "Off: these changes are only heard here" : root.up ? "On: apps that use “awl clean mic” hear this" : "Starting…"; color: Theme.textDim; font.pixelSize: 11 }
						}
						Toggle { anchors.verticalCenter: parent.verticalCenter; on: Settings.cleanMic; onToggled: on => Settings.set("cleanMic", on) }
					}
					Line { text: "For every app"; about: "Makes it the default mic."; on: Settings.cleanMicEverywhere; usable: Settings.cleanMic; onToggled: on => Settings.set("cleanMicEverywhere", on) }
					Line { text: "Take out this computer's sound"; about: "What your speakers play isn't heard back through the mic, or sent with a screen share (that part works without the clean mic too)."; on: Settings.cleanMicEcho; onToggled: on => Settings.set("cleanMicEcho", on) }
					Line { text: "Take my echo out of calls"; about: "When you hear yourself come back from the other person's speakers. Works without the clean mic too."; on: Settings.callEcho; onToggled: on => Settings.set("callEcho", on) }
					// one click instead of off and on: every copy of the clean mic ended, one started from nothing
					PillButton {
						visible: Settings.cleanMic
						height: 32
						text: root.freshening ? "Starting it fresh…" : "Start it fresh"
						icon: "repeat"
						onClicked: root.freshen()
					}
					Text {
						visible: Settings.cleanMic
						width: parent.width; wrapMode: Text.Wrap
						text: "Stops every copy of the clean mic, left-behind ones too, and starts one from scratch. A call already going may need its mic picked again."
						color: Theme.textDim; font.pixelSize: 11
					}
				}
			}

			InstallHint {
				visible: !root.swh && root.plugins.length > 0
				width: parent.width
				about: "Evening out, smoothing, pitch and the gate need swh-plugins (2 MB):"
				command: "sudo pacman -S --needed swh-plugins"
				onCheckAgain: look.running = true
			}
			InstallHint {
				visible: !root.rnnoise && root.plugins.length > 0
				width: parent.width
				about: "Taking out background noise needs RNNoise:"
				command: "sudo pacman -S --needed noise-suppression-for-voice"
				onCheckAgain: look.running = true
			}

			// ---- a part
			Column {
				width: parent.width
				spacing: 10
				visible: root.pickedPart !== null
				Item {
					width: parent.width
					height: 30
					Row {
						anchors.verticalCenter: parent.verticalCenter
						spacing: 8
						Rectangle { width: 12; height: 12; radius: 6; color: root.pickedPart?.color ?? "transparent"; anchors.verticalCenter: parent.verticalCenter }
						Text { text: root.pickedPart?.name ?? ""; color: Theme.text; font { pixelSize: 19; weight: Font.DemiBold } }
						Text { anchors.baseline: parent.children[1].baseline; text: root.pickedPart?.range ?? ""; color: Theme.textDim; font.pixelSize: 12 }
					}
					PillButton { anchors { right: parent.right; verticalCenter: parent.verticalCenter } height: 30; text: "Whole voice"; icon: "left"; onClicked: root.picked = "" }
				}
				Text { width: parent.width; wrapMode: Text.Wrap; text: root.pickedPart?.about ?? ""; color: Theme.textDim; font.pixelSize: 12 }
				PartNumbers { width: parent.width; key: root.picked }
				Knob {
					key: root.picked + "Level"; title: "Level"
					about: "Turn this part of your voice up or down."
					from: -15; to: 15; step: 0.5; format: v => root.db(v)
				}
				Knob {
					key: root.picked + "Even"; title: "Even it out"; usable: root.swh
					about: root.picked === "grit" || root.picked === "hiss" ? "Its loud, sharp moments brought down to the rest, fast enough to catch rasp and static."
						: "Its loud moments brought down to the rest, so it stays steady."
					from: 0; to: 1; step: 0.05; format: v => v < 0.03 ? "Off" : Math.round(v * 100) + "%"
				}
				Row {
					spacing: 8
					PillButton { height: 34; visible: root.haveTake; text: root.solo === root.picked ? "Stop" : "Hear it alone"; icon: root.solo === root.picked ? "stop" : "sound"; onClicked: root.playPart(root.picked) }
					PillButton { height: 34; text: "Reset this part"; icon: "restart"; onClicked: root.resetPart(root.picked) }
				}
			}

			// ---- the whole voice
			Column {
				width: parent.width
				spacing: 10
				visible: root.pickedPart === null
				Text { text: "Whole voice"; color: Theme.text; font { pixelSize: 19; weight: Font.DemiBold } }
				Knob {
					key: "softness"; title: "Softness"; usable: root.swh
					about: "One slider for a softer voice: grit, S sounds and air turned down and evened out, the sharp edge of clarity and a little of the depth taken off. On top of your own settings for each part."
					from: 0; to: 1; step: 0.05; format: v => v < 0.03 ? "Off" : Math.round(v * 100) + "%"
				}
				Heading { text: "Clean up" }
				Knob {
					key: "noise"; title: "Noise removal"; usable: root.rnnoise
					about: "Fans, typing, the room. Higher takes out more, but can clip the ends of quiet words."
					from: 0; to: 95; step: 1; format: v => v < 1 ? "Off" : Math.round(v) + "%"
				}
				Knob {
					key: "natural"; title: "Keep it natural"; usable: root.rnnoise
					about: "Mixes a little of your voice as it was back in, room sound and all: smoothing lifts that between words, which can sound like static. Softens the watery edge strong noise removal can leave."
					from: 0; to: 0.5; step: 0.02; format: v => v < 0.01 ? "Off" : Math.round(v * 200) + "%"
				}
				Knob {
					key: "gate"; title: "Gate"; usable: root.swh
					about: "Below this the mic goes silent: breathing and the room between your words."
					from: -70; to: -20; step: 1; format: v => v <= -70 ? "Off" : Math.round(v) + " dB"
				}
				Knob {
					key: "lowCut"; title: "Low cut"
					about: "Rumble and desk knocks out, below this."
					from: 20; to: 300; step: 5; format: v => v <= 20 ? "Off" : Math.round(v) + " Hz"
				}
				Heading { text: "Smoothing" }
				Knob {
					key: "smooth"; title: "Smooth it out"; usable: root.swh
					about: "Loud and quiet brought together: first whole phrases, then the words in them. At full, a quiet phrase comes out nearly as loud as a loud one. Peaks always stay under clipping."
					from: 0; to: 1; step: 0.05; format: v => v < 0.03 ? "Off" : Math.round(v * 100) + "%"
				}
				Knob {
					key: "soften"; title: "Soften spikes and starts"; usable: root.swh
					about: "Sudden loud moments held down, and no boom when you start talking after a pause: the first word comes in as loud as the rest. Turn it up with lots of smoothing."
					from: 0; to: 1; step: 0.05; format: v => v < 0.03 ? "Off" : Math.round(v * 100) + "%"
				}
				Heading { text: "Voice changer" }
				Knob {
					key: "pitch"; title: "Pitch"; usable: root.swh
					about: "Up to an octave lower or higher, in semitones."
					from: -12; to: 12; step: 0.5; format: v => Math.abs(v) < 0.05 ? "Normal" : (v > 0 ? "+" : "") + v.toFixed(1)
				}
				Text { width: parent.width; wrapMode: Text.Wrap; text: "Each part of your voice (left) has its own level too: turn Body up and Air down for a darker voice, Clarity up for a sharper one."; color: Theme.textDim; font.pixelSize: 11 }
				Heading { text: "Loudness" }
				Knob { key: "volume"; title: "Volume"; about: "How loud the clean mic is, after everything else."; from: -12; to: 12; step: 0.5; format: v => root.db(v) }
				PillButton { height: 36; text: "Back to normal"; icon: "restart"; onClicked: root.putAll({}) }
			}
		}
	}
	FilesScrollBar { flick: side; anchors { right: parent.right; top: side.top; bottom: side.bottom; rightMargin: 4 } }

	function db(v: real): string { return Math.abs(v) < 0.25 ? "0 dB" : (v > 0 ? "+" : "") + v.toFixed(1) + " dB"; }

	// ================= pieces =================
	// A waveform, mirrored around its middle: before faint, after in its colour (or the other way
	// round while Before is heard). Both on one scale, so what changed shows.
	component Wave: Canvas {
		id: wave
		property var before: []
		property var after: []
		property color tone: Theme.slider
		property string heard: "after"
		onBeforeChanged: requestPaint()
		onAfterChanged: requestPaint()
		onHeardChanged: requestPaint()
		onWidthChanged: requestPaint()
		onHeightChanged: requestPaint()
		onPaint: {
			const ctx = getContext("2d");
			ctx.reset();
			const n = Math.max(before.length, after.length);
			if (!n) return;
			let top = 0.002;
			for (let i = 0; i < n; i++) top = Math.max(top, before[i] ?? 0, after[i] ?? 0);
			const mid = height / 2, w = width / n;
			const bar = v => Math.max(0.5, Math.pow(v / top, 0.6) * (mid - 1)); // quiet detail shows
			const draw = (vals, color) => {
				ctx.fillStyle = color;
				for (let i = 0; i < vals.length; i++) {
					const h = bar(vals[i]);
					ctx.fillRect(i * w, mid - h, Math.max(0.6, w * 0.8), h * 2);
				}
			};
			if (heard === "before") { draw(after, Qt.alpha(tone, 0.25)); draw(before, Qt.alpha(Theme.text, 0.75)); }
			else { draw(before, Qt.alpha(Theme.text, 0.16)); draw(after, Qt.alpha(tone, 0.9)); }
		}
	}
	component Stat: Column {
		property string label
		property real from: NaN
		property real to: NaN
		property string unit
		property bool lowerBetter: false
		property bool whole: false
		readonly property bool better: isFinite(from) && isFinite(to) && (lowerBetter ? to < from - 0.5 : false)
		spacing: 1
		Text { text: parent.label; color: Theme.textDim; font.pixelSize: 10 }
		Text {
			text: !isFinite(parent.from) ? "–" : (parent.whole ? Math.round(parent.from) : parent.from.toFixed(1)) + " → " + (parent.whole ? Math.round(parent.to) : parent.to.toFixed(1)) + parent.unit
			color: parent.better ? Theme.good : Theme.text
			font { pixelSize: 13; weight: Font.DemiBold; features: { "tnum": 1 } }
		}
	}
	component PartNumbers: Row {
		property string key
		readonly property var p: root.view?.parts?.[key]?.numbers ?? null
		visible: p !== null
		spacing: 18
		Stat { label: "Loudness"; from: parent.p?.before?.level ?? NaN; to: parent.p?.after?.level ?? NaN; unit: " dB" }
		Stat { label: "Loud vs quiet"; from: (parent.p?.before?.loud ?? NaN) - (parent.p?.before?.quiet ?? NaN); to: (parent.p?.after?.loud ?? NaN) - (parent.p?.after?.quiet ?? NaN); unit: " dB"; lowerBetter: true }
	}
	component ToolTipText: Rectangle {
		property bool shown
		property string text
		visible: shown
		z: 100
		anchors { horizontalCenter: parent.horizontalCenter; top: parent.bottom; topMargin: 6 }
		width: tipWords.width + 16
		height: tipWords.height + 10
		radius: 8
		color: AppLook.base
		border { width: 1; color: AppLook.edge }
		Text { id: tipWords; anchors.centerIn: parent; text: parent.text; color: Theme.text; font.pixelSize: 11 }
	}
	component Heading: Text { topPadding: 6; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
	component Line: Item {
		id: line
		property string text
		property string about
		property bool on
		property bool usable: true
		signal toggled(on: bool)
		width: parent.width
		height: Math.max(lineWords.height, 30)
		opacity: usable ? 1 : 0.45
		Column {
			id: lineWords
			anchors { left: parent.left; right: lineToggle.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
			Text { text: line.text; color: Theme.text; font.pixelSize: 13 }
			Text { width: parent.width; wrapMode: Text.Wrap; text: line.about; color: Theme.textDim; font.pixelSize: 11 }
		}
		Toggle { id: lineToggle; anchors { right: parent.right; verticalCenter: parent.verticalCenter } on: line.on; onToggled: on => { if (line.usable) line.toggled(on); } }
	}
	component Knob: Rectangle {
		id: knob
		property string key
		property string title
		property string about
		property real from: 0
		property real to: 1
		property real step: 0.1
		property bool usable: true
		property var format: v => String(v)
		readonly property real value: root.knob(key)
		width: parent.width
		height: knobWords.height + 54
		radius: 16
		color: AppLook.surface
		opacity: usable ? 1 : 0.45
		Column {
			id: knobWords
			anchors { left: parent.left; right: knobAmount.left; top: parent.top; margins: 14; rightMargin: 12 }
			Text { text: knob.title; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
			Text { width: parent.width; wrapMode: Text.Wrap; text: knob.about; color: Theme.textDim; font.pixelSize: 11 }
		}
		Text {
			id: knobAmount
			anchors { right: knobReset.left; rightMargin: 6; top: parent.top; topMargin: 14 }
			text: knob.format(knob.value)
			color: Theme.text
			font { pixelSize: 15; weight: Font.Bold; features: { "tnum": 1 } }
		}
		Item {
			id: knobReset
			anchors { right: parent.right; top: parent.top; rightMargin: 8; topMargin: 8 }
			width: 30
			height: 30
			opacity: Math.abs(knob.value - (root.defaults[knob.key] ?? 0)) > 0.001 ? (resetPress.containsMouse ? 1 : 0.55) : 0
			Icon { anchors.centerIn: parent; name: "restart"; size: 16 }
			MouseArea { id: resetPress; anchors.fill: parent; enabled: parent.opacity > 0; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.put(knob.key, root.defaults[knob.key] ?? 0) }
		}
		LineSlider {
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 14; bottomMargin: 12 }
			usable: knob.usable
			value: (knob.value - knob.from) / (knob.to - knob.from)
			onMoved: v => { if (knob.usable) root.put(knob.key, Math.round((knob.from + v * (knob.to - knob.from)) / knob.step) * knob.step); }
		}
	}
}
