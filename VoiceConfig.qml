import Quickshell
import Quickshell.Io
import QtQuick

// Config › Voice: Lex, awl's voice commands (Voice.qml, voice/lex.py), and the clean mic. Config is
// an app of its own, so this page doesn't run Voice: it checks what's installed itself, and passes a
// typed command to the shell's Lex.
Column {
	id: root
	width: parent.width
	spacing: 12
	readonly property string name: (Settings.voiceName || "Lex").trim() || "Lex"
	property var has: ({ whisper: true, vosk: true, rnnoise: true, echo: true, wtype: true, speak: true }) // until checked
	Process {
		id: check
		running: true
		command: ["sh", "-c", "w=no; command -v whisper-cli >/dev/null && ls \"${XDG_DATA_HOME:-$HOME/.local/share}\"/awl/whisper/ggml-*.bin >/dev/null 2>&1 && w=yes; "
			+ "v=no; python3 -c 'import vosk' 2>/dev/null && v=yes; r=no; [ -e /usr/lib/ladspa/librnnoise_ladspa.so ] && r=yes; e=no; [ -e /usr/lib/spa-0.2/aec/libspa-aec-webrtc.so ] && e=yes; t=no; command -v wtype >/dev/null && t=yes; s=no; { command -v espeak-ng || command -v espeak; } >/dev/null && s=yes; echo $w $v $r $e $t $s"]
		stdout: StdioCollector { onStreamFinished: { const a = text.trim().split(" "); root.has = { whisper: a[0] === "yes", vosk: a[1] === "yes", rnnoise: a[2] === "yes", echo: a[3] === "yes", wtype: a[4] === "yes", speak: a[5] === "yes" }; } }
	}
	Timer { interval: 5000; repeat: true; running: root.visible; onTriggered: if (!check.running) check.running = true }
	function tell(words: string): void { Quickshell.execDetached(["qs", "-c", "awl", "ipc", "call", "voice", "say", words]); }

	SettingCard {
		title: "Voice commands"
		about: "Hold Super + Space, say what you want, and let go. " + root.name + " opens apps, projects, folders and websites, searches, controls music and volume, starts a note, locks the screen, and types Discord messages for you to send."
		help: "Things to say: “open Firefox”, “open the Downloads folder”, “open the awl project in IntelliJ”, “search for the weather”, “go to youtube dot com”, “next song”, “volume 40”, “take a note”, “lock the screen”, “message Sam on Discord saying I'm on my way”. Discord messages are typed in and left for you to send: Discord doesn't allow apps to send as you. In gaming mode " + root.name + " is off, and back on when you leave it."
		side: Toggle { on: Settings.voiceOn; onToggled: on => Settings.set("voiceOn", on) }
		Column {
			width: parent.width
			spacing: 8
			visible: Settings.voiceOn
			Row {
				spacing: 10
				Field {
					id: tryIt
					width: 300
					hint: "Or type one to try it"
					icon: "mic"
					onAccepted: { if (text.trim()) root.tell(text); text = ""; }
				}
				PillButton { height: 42; text: "Do it"; enabled: tryIt.text.trim() !== ""; onClicked: tryIt.accepted() }
			}
			Text {
				visible: !root.has.whisper
				width: parent.width
				wrapMode: Text.Wrap
				text: "Speech needs Notes' speech model: open Notes and get one in its settings."
				color: Theme.textDim
				font.pixelSize: 13
			}
			InstallHint {
				visible: !root.has.wtype
				about: "To type Discord messages in for you, " + root.name + " needs wtype."
				tone: Theme.textDim
				command: "sudo pacman -S --needed wtype"
				onCheckAgain: check.running = true
			}
		}
	}

	SettingCard {
		visible: Settings.voiceOn
		title: "Wake word"
		about: Settings.voiceWake ? "Say “" + root.name + "” and what you want, any time. A chime says it heard you. The mic stays on while this is on, listening only for the name, on this computer."
			: "Off: " + root.name + " listens only while you hold Super + Space."
		side: Toggle { on: Settings.voiceWake; onToggled: on => Settings.set("voiceWake", on) }
		Column {
			width: parent.width
			spacing: 8
			Row {
				spacing: 10
				Text { anchors.verticalCenter: parent.verticalCenter; text: "Its name"; color: Theme.textDim; font.pixelSize: 13 }
				Field {
					width: 200
					text: Settings.voiceName
					hint: "Lex"
					onTextChanged: if (text !== Settings.voiceName) Settings.set("voiceName", text)
				}
			}
			Text {
				width: parent.width
				wrapMode: Text.Wrap
				text: "A short name that's an ordinary word works best, said as one word. Used for the wake word, and so “" + root.name + ", open Flare” works too."
				color: Theme.textDim
				font.pixelSize: 12
			}
			InstallHint {
				visible: Settings.voiceWake && !root.has.vosk
				about: "The wake word needs Vosk."
				command: "sudo pacman -S --needed vosk-api python-vosk"
				onCheckAgain: check.running = true
			}
		}
	}

	// ---- only my voice: teaching it your voice (voice/voiceprint.py enroll), and using it
	property var taught: ({ set: false, ready: true, made: null }) // your taught voice, until checked
	property string teaching: "" // "", "on" while recording, "thinking" once recorded
	property real teachLevel: 0
	property real teachLeft: 0
	property string teachSaid: ""
	readonly property string voiceprint: Quickshell.shellPath("voice/voiceprint.py")
	Process {
		id: printCheck
		running: true
		command: ["python3", root.voiceprint, "status"]
		stdout: SplitParser { onRead: line => { try { root.taught = JSON.parse(line); } catch (e) {} } }
	}
	Process {
		id: teach
		// through the clean mic when it's on, as Lex hears you
		command: ["sh", "-c", "d=; pactl list short sources 2>/dev/null | grep -q awl_clean_mic && d=awl_clean_mic; exec python3 \"$0\" enroll --seconds 20 ${d:+--device $d}", root.voiceprint]
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (m.level !== undefined) { root.teachLevel = m.level; root.teachLeft = m.left; if (m.left <= 0) root.teaching = "thinking"; }
				else if (m.done) { root.teachSaid = "Learned your voice from " + Math.round(m.done.seconds) + " seconds of speech."; Settings.set("voiceMine", true); }
				else if (m.error) root.teachSaid = m.error;
			}
		}
		onExited: { root.teaching = ""; root.teachLevel = 0; printCheck.running = true; }
	}

	SettingCard {
		visible: Settings.voiceOn
		title: "Only my voice"
		about: !root.taught.set ? "Teach " + root.name + " your voice, and while you hold Super + Space it hears only you: other people talking around you are cut out first."
			: Settings.voiceMine ? "While you hold Super + Space, " + root.name + " listens only to your voice. Other people talking before, after or between your words are cut out."
			: "Off: " + root.name + " hears everyone while you hold Super + Space."
		help: "It learns what your voice sounds like from about 20 seconds of you reading, kept on this computer only. It can't separate you from someone talking at exactly the same moment as you. If it starts missing your words, teach it again, ideally where you usually talk to it."
		side: Toggle { enabled: root.taught.set; on: Settings.voiceMine && root.taught.set; onToggled: on => Settings.set("voiceMine", on) }
		Column {
			width: parent.width
			spacing: 10
			// reading aloud while it records
			Column {
				visible: root.teaching !== ""
				width: parent.width
				spacing: 8
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: root.teaching === "thinking" ? "Got it, learning your voice…"
						: "Read this aloud, in your normal voice, until the bar runs out (" + Math.ceil(root.teachLeft) + " s):"
					color: Theme.textDim
					font.pixelSize: 13
				}
				Text {
					visible: root.teaching === "on"
					width: parent.width
					wrapMode: Text.Wrap
					text: "“" + root.name + ", open Files Plus. Set the volume to forty, then play the next song. Search for the weather this weekend. Open my Downloads folder. Take a note: pick up bread and call back after lunch. Go to youtube dot com. My voice sounds like this when I'm talking to my computer, slowly or quickly, quietly or a little louder. Lock the screen when I'm done.”"
					color: Theme.text
					font.pixelSize: 15
					lineHeight: 1.25
				}
				Rectangle { // time left, and how loud you are
					width: parent.width
					height: 6
					radius: 3
					color: Qt.alpha(Theme.text, 0.1)
					Rectangle { width: parent.width * root.teachLeft / 20; height: parent.height; radius: 3; color: Qt.alpha(Theme.text, 0.35) }
					Rectangle { width: parent.width * Math.min(1, root.teachLevel * 2.5); height: parent.height; radius: 3; color: Theme.slider; opacity: 0.8 }
				}
			}
			Row {
				spacing: 10
				visible: root.teaching === ""
				PillButton {
					height: 38
					strong: !root.taught.set
					text: root.taught.set ? "Teach it again" : "Teach it my voice"
					icon: "mic"
					enabled: root.taught.ready
					onClicked: { root.teachSaid = ""; root.teachLeft = 20; root.teaching = "on"; teach.running = true; }
				}
				PillButton {
					visible: root.taught.set
					height: 38
					text: "Forget my voice"
					onClicked: { Settings.set("voiceMine", false); Quickshell.execDetached(["python3", root.voiceprint, "forget"]); root.taught = { set: false, ready: root.taught.ready, made: null }; root.teachSaid = ""; }
				}
			}
			PillButton { visible: root.teaching === "on"; height: 34; text: "Stop"; onClicked: teach.signal(15) }
			Text {
				visible: text !== ""
				width: parent.width
				wrapMode: Text.Wrap
				text: root.teachSaid || (!root.taught.ready ? "The voice model is missing from ~/.local/share/awl/voiceprint." : root.taught.set && root.taught.made ? "Taught " + root.taught.made + "." : "")
				color: Theme.textDim
				font.pixelSize: 12
			}
		}
	}

	// ---- the brain: a small model run here (voice/brain.py, through Ollama), for what the rules miss
	property var brain: ({ ollama: true, running: false, models: [], ready: false }) // until checked
	property string brainPull: "" // "", or how far the download is ("12%"), or what went wrong
	readonly property string brainPy: Quickshell.shellPath("voice/brain.py")
	readonly property string brainModel: Settings.voiceBrainModel || "qwen2.5:3b"
	readonly property bool brainHas: (root.brain.models || []).indexOf(root.brainModel) >= 0
	// online: a Claude API key, saved by brain.py (readable only by you)
	readonly property bool online: Settings.voiceBrainWhere === "online"
	property bool keySaved: false
	property string keySay: ""   // what checking the key found
	readonly property bool brainCan: root.online ? root.keySaved : root.brainHas
	Process {
		id: keyHas
		running: true
		command: ["python3", root.brainPy, "key", "has"]
		stdout: StdioCollector { onStreamFinished: root.keySaved = text.trim() === "yes" }
	}
	Process {
		id: keySave
		stdinEnabled: true
		command: ["python3", root.brainPy, "key", "set"]
		stdout: StdioCollector { onStreamFinished: { const t = text.trim(); root.keySay = t === "saved" ? "" : t; } }
		onExited: { keyHas.running = true; if (root.keySay === "") keyTest.running = true; }
	}
	Process {
		id: keyTest
		command: ["python3", root.brainPy, "key", "test"]
		stdout: StdioCollector { onStreamFinished: root.keySay = text.trim() === "ok" ? "The key works." : text.trim() }
	}
	Process { id: keyForget; command: ["python3", root.brainPy, "key", "forget"]; onExited: { keyHas.running = true; root.keySay = ""; } }
	function saveKey(k: string): void {
		if (!k.trim() || keySave.running) return;
		root.keySay = "Checking…";
		keySave.running = true;
		keySave.write(k.trim() + "\n");
		keySave.stdinEnabled = false; // closes it: the key goes no further than brain.py
	}
	Process {
		id: brainCheck
		running: true
		command: ["python3", root.brainPy, "status", root.brainModel]
		stdout: SplitParser { onRead: line => { try { root.brain = JSON.parse(line); } catch (e) {} } }
	}
	Process {
		id: brainGet
		command: ["python3", root.brainPy, "pull", root.brainModel]
		stdout: SplitParser {
			onRead: line => {
				if (line.startsWith("pull ")) root.brainPull = line.slice(5) + "%";
				else if (line === "done") { root.brainPull = ""; Settings.set("voiceBrain", true); }
				else if (line.startsWith("error ")) root.brainPull = "Couldn't download it: " + line.slice(6);
			}
		}
		onExited: brainCheck.running = true
	}

	SettingCard {
		visible: Settings.voiceOn
		title: root.name + "'s brain"
		about: root.online ? (!root.keySaved ? "The online brain works out what you meant with Claude, using your API key. Paste the key below."
				: Settings.voiceBrain ? "When " + root.name + " doesn't understand, Claude works out what you meant, online" + (root.brainHas ? ", or the brain on this computer when there's no internet." : ".")
				: "Off: " + root.name + " only understands its own commands.")
			: !root.brain.ollama ? "Let a small AI model on this computer work out what you meant when " + root.name + " doesn't understand. It needs Ollama first."
			: !root.brainHas ? "Let a small AI model on this computer work out what you meant when " + root.name + " doesn't understand. Download it below."
			: Settings.voiceBrain ? "When " + root.name + " doesn't understand, the brain works out what you meant from everything awl can do, the apps you have and the windows open."
			: "Off: " + root.name + " only understands its own commands."
		help: root.online ? "Online, what you said, the apps you have, the windows open and what's playing are sent to Anthropic, only when " + root.name + "'s own rules don't understand you. It's faster and smarter than the brain on this computer and uses none of its memory; each ask costs a small amount on your Anthropic account. Get a key at console.anthropic.com. It's kept in a file only you can read, and never shown again."
			: "It runs on this computer only: nothing you say is sent anywhere. It's used only when " + root.name + "'s own rules don't understand you, or you ask a question, so everyday commands stay instant; then it takes a few seconds (the first time after it was unloaded, about a minute). It can only choose things awl really has, and it asks you before closing anything or locking the screen. While it's loaded it uses about 2.5 GB of memory, freed 2 hours after it was last needed."
		side: Toggle { enabled: root.brainCan; on: Settings.voiceBrain && root.brainCan; onToggled: on => Settings.set("voiceBrain", on) }
		Column {
			width: parent.width
			spacing: 10
			Row {
				spacing: 10
				Repeater {
					model: [{ id: "here", label: "On this computer", icon: "cpu" }, { id: "online", label: "Online, with an API key", icon: "globe" }]
					PillButton {
						required property var modelData
						height: 34
						strong: (Settings.voiceBrainWhere || "here") === modelData.id
						icon: modelData.icon
						text: modelData.label
						onClicked: Settings.set("voiceBrainWhere", modelData.id)
					}
				}
			}
			// online: the key, and which Claude
			Row {
				visible: root.online
				width: parent.width
				spacing: 10
				Field {
					id: keyField
					width: Math.min(360, parent.width - keyButton.width - 10)
					height: 38
					hidden: true
					icon: "lock"
					hint: root.keySaved ? "Key saved · paste a new one" : "Paste your API key (sk-ant-…)"
					onAccepted: { root.saveKey(text); text = ""; }
				}
				PillButton {
					id: keyButton
					height: 38
					strong: keyField.text !== ""
					text: "Save key"
					onClicked: { root.saveKey(keyField.text); keyField.text = ""; }
				}
			}
			Row {
				visible: root.online && root.keySaved
				spacing: 10
				Repeater {
					model: [{ id: "claude-haiku-5-5", label: "Fast · Haiku" }, { id: "claude-sonnet-5-5", label: "Smarter · Sonnet" }]
					PillButton {
						required property var modelData
						height: 34
						strong: (Settings.voiceBrainOnlineModel || "claude-haiku-5-5") === modelData.id
						text: modelData.label
						onClicked: Settings.set("voiceBrainOnlineModel", modelData.id)
					}
				}
				PillButton { height: 34; text: "Check the key"; icon: "check"; onClicked: { root.keySay = "Checking…"; keyTest.running = true; } }
				PillButton { height: 34; text: "Forget the key"; icon: "trash"; onClicked: keyForget.running = true }
			}
			Text {
				visible: root.online && root.keySay !== ""
				width: parent.width
				wrapMode: Text.Wrap
				text: root.keySay
				color: root.keySay === "The key works." ? Theme.text : Theme.textDim
				font.pixelSize: 12
			}
			Text {
				visible: root.online && root.brainHas
				width: parent.width
				wrapMode: Text.Wrap
				text: "The brain on this computer stays as the backup for when there's no internet."
				color: Theme.textDim
				font.pixelSize: 12
			}
			InstallHint {
				visible: !root.online && !root.brain.ollama
				about: "First, Ollama, which runs the model:"
				command: "sudo pacman -S --needed ollama"
				onCheckAgain: brainCheck.running = true
			}
			Row {
				visible: root.brain.ollama && !root.online
				spacing: 10
				Repeater {
					model: [{ id: "qwen2.5:3b", label: "Better", size: "1.9 GB" }, { id: "qwen2.5:1.5b", label: "Faster", size: "1 GB" }]
					PillButton {
						required property var modelData
						height: 34
						strong: root.brainModel === modelData.id
						text: modelData.label + " · " + modelData.size
						onClicked: Settings.set("voiceBrainModel", modelData.id)
					}
				}
			}
			Text {
				visible: root.brain.ollama && !root.online && (root.brainModel === "qwen2.5:1.5b" ? Settings.voiceBrainSwitched : Settings.voiceBrainSlow && !Settings.voiceBrainSwitched)
				width: parent.width
				wrapMode: Text.Wrap
				text: root.brainModel === "qwen2.5:1.5b"
					? root.name + " switched to Faster on its own: Better took too long on this computer. Pick Better to go back; it won't switch again."
					: "Better was too slow on this computer, so Faster is recommended: pick it, then download it."
				color: Theme.textDim
				font.pixelSize: 12
			}
			PillButton {
				visible: root.brain.ollama && !root.brainHas && !brainGet.running && !root.online
				height: 38
				strong: true
				icon: "download"
				text: "Download the brain (" + (root.brainModel === "qwen2.5:1.5b" ? "1 GB" : "1.9 GB") + ")"
				onClicked: { root.brainPull = "0%"; brainGet.running = true; }
			}
			Text {
				visible: root.brainPull !== "" || brainGet.running
				width: parent.width
				wrapMode: Text.Wrap
				text: brainGet.running ? "Downloading… " + root.brainPull : root.brainPull
				color: Theme.textDim
				font.pixelSize: 12
			}
		}
	}

	// ---- learning as you go (voice/learned.py)
	property var learnedItems: []
	property bool forgetAllSure: false
	readonly property string learnedPy: Quickshell.shellPath("voice/learned.py")
	Process {
		id: learnedList
		running: Settings.voiceOn
		command: ["python3", root.learnedPy, "list"]
		stdout: StdioCollector { onStreamFinished: { try { root.learnedItems = JSON.parse(text); } catch (e) {} } }
	}
	Timer { interval: 6000; repeat: true; running: root.visible && Settings.voiceOn; onTriggered: if (!learnedList.running) learnedList.running = true }
	Process { id: learnedJob; onExited: learnedList.running = true }
	Timer { id: forgetAllUnsure; interval: 4000; onTriggered: root.forgetAllSure = false }
	function forget(args: var): void {
		if (learnedJob.running) return;
		learnedJob.command = ["python3", root.learnedPy].concat(args);
		learnedJob.running = true;
	}
	function howLearned(how: string): string {
		return how === "taught" ? "You taught it" : how === "corrected" ? "You put it right" : "The brain worked it out";
	}

	SettingCard {
		visible: Settings.voiceOn
		title: "Learning"
		about: Settings.voiceLearn
			? root.name + " learns what you mean as you go: when you put it right (“no, I meant open Files Plus”), when you teach it (“when I say movie time, open Netflix”), and what the brain works out. The same words then work at once."
			: "Off: " + root.name + " learns nothing new. What it learned before is kept, but not used."
		help: "Say “that's wrong” right after a mistake and " + root.name + " forgets it and asks what you meant. “Forget that”, “forget what movie time means” and “forget everything” forget by voice; “what have you learned?” tells you. What it learns stays on this computer."
		side: Toggle { on: Settings.voiceLearn; onToggled: on => Settings.set("voiceLearn", on) }
		Column {
			width: parent.width
			spacing: 4
			Text {
				visible: root.learnedItems.length === 0
				width: parent.width
				wrapMode: Text.Wrap
				text: "Nothing learned yet."
				color: Theme.textDim
				font.pixelSize: 12
			}
			Repeater {
				model: root.learnedItems.slice(0, 40)
				Item {
					id: lrow
					required property var modelData
					property bool sure: false
					width: parent.width
					height: 46
					Timer { id: lunsure; interval: 4000; onTriggered: lrow.sure = false }
					Column {
						anchors { left: parent.left; right: lbutton.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
						spacing: 2
						Text {
							width: parent.width
							elide: Text.ElideRight
							text: "“" + lrow.modelData.said + "”  →  " + (lrow.modelData.label || lrow.modelData.what)
							color: Theme.text
							font { pixelSize: 13; weight: Font.DemiBold }
						}
						Text {
							width: parent.width
							elide: Text.ElideRight
							text: root.howLearned(lrow.modelData.how) + (lrow.modelData.times ? " · used " + lrow.modelData.times + (lrow.modelData.times === 1 ? " time" : " times") : "")
							color: Theme.textDim
							font.pixelSize: 11
						}
					}
					PillButton {
						id: lbutton
						anchors { right: parent.right; verticalCenter: parent.verticalCenter }
						height: 32
						text: lrow.sure ? "Sure? Click again" : "Forget"
						icon: lrow.sure ? "check" : "trash"
						tone: lrow.sure ? Theme.danger : Theme.text
						onClicked: {
							if (!lrow.sure) { lrow.sure = true; lunsure.restart(); return; }
							lrow.sure = false;
							root.forget(["forget", lrow.modelData.said]);
						}
					}
				}
			}
			Text {
				visible: root.learnedItems.length > 40
				text: "And " + (root.learnedItems.length - 40) + " more"
				color: Theme.textDim
				font.pixelSize: 12
			}
			PillButton {
				visible: root.learnedItems.length > 1
				height: 34
				text: root.forgetAllSure ? "Sure? Click again" : "Forget everything"
				icon: root.forgetAllSure ? "check" : "trash"
				tone: root.forgetAllSure ? Theme.danger : Theme.text
				onClicked: {
					if (!root.forgetAllSure) { root.forgetAllSure = true; forgetAllUnsure.restart(); return; }
					root.forgetAllSure = false;
					root.forget(["clear"]);
				}
			}
		}
	}

	SettingCard {
		visible: Settings.voiceOn
		title: "Spoken replies"
		about: root.name + " says what it did, out loud, and answers out loud: the time, your Wi-Fi, a sum. Off, it only shows it at the top of the screen."
		side: Toggle { on: Settings.voiceReplies; onToggled: on => Settings.set("voiceReplies", on) }
		InstallHint {
			visible: Settings.voiceReplies && !root.has.speak
			about: root.name + "'s voice needs espeak-ng, which isn't installed, so it can't speak yet."
			command: "sudo pacman -S --needed espeak-ng"
			onCheckAgain: check.running = true
		}
	}

	SettingCard {
		title: "Clean mic"
		about: (root.has.rnnoise || root.has.echo ? "Cleans up your mic: "
				+ (root.has.echo ? "takes out this computer's own sound (music, videos, calls coming through the speakers)" : "")
				+ (root.has.echo && root.has.rnnoise ? ", and " : "")
				+ (root.has.rnnoise ? "takes out background noise (fans, typing, the room)" : "")
				+ ". " + root.name + " and Notes listen through it, and other apps can pick “awl clean mic” as their microphone."
			: "Cleans up your mic. It needs RNNoise.")
		help: "With this computer's own sound taken out, " + root.name + " hears you over music and videos, so “pause” works while a song plays, and a song or video saying “" + root.name + "” doesn't set it off. People on a call also stop hearing themselves back through your mic."
		side: Toggle { on: Settings.cleanMic; onToggled: on => Settings.set("cleanMic", on) }
		Column {
		width: parent.width
		spacing: 10
		InstallHint {
			visible: !root.has.rnnoise
			about: root.has.echo ? "For background noise too, add RNNoise:" : ""
			tone: Theme.textDim
			command: "sudo pacman -S --needed noise-suppression-for-voice"
			onCheckAgain: check.running = true
		}
		Column {
			visible: Settings.cleanMic && (root.has.rnnoise || root.has.echo)
			spacing: 10
			Row {
				visible: root.has.echo
				spacing: 10
				Toggle { on: Settings.cleanMicEcho; onToggled: on => Settings.set("cleanMicEcho", on) }
				Text { anchors.verticalCenter: parent.verticalCenter; text: "Take out this computer's own sound"; color: Theme.textDim; font.pixelSize: 13 }
			}
			Row {
				spacing: 10
				Toggle { on: Settings.cleanMicEverywhere; onToggled: on => Settings.set("cleanMicEverywhere", on) }
				Text { anchors.verticalCenter: parent.verticalCenter; text: "Every app's microphone (makes it the default; turning it off puts yours back)"; color: Theme.textDim; font.pixelSize: 13 }
			}
		}
		PillButton { // pitch, tone, smoothing and the rest are tuned there
			height: 36
			text: "Tune it in Audio Labs"
			icon: "sliders"
			onClicked: Quickshell.execDetached(["python3", Quickshell.shellPath("scripts/audio-labs.py")])
		}
		}
	}

	SettingCard {
		title: "Take my echo out of calls"
		about: "For when you hear yourself come back on a call: the other person's speakers play you into their mic. This takes your voice out of what you hear, on your side."
		help: "It works while an app is on a call (Discord, Flare and other browsers, Zoom and the like) and leaves the sound alone until it hears you come back, which takes it a few seconds. Expect your echo to get much quieter, not to vanish, and to come through more when you both talk at once. It adds about 0.02 seconds to the call. You can switch it during a call."
		side: Toggle { on: Settings.callEcho; onToggled: on => Settings.set("callEcho", on) }
	}

	// ---- space: what was downloaded and installed for this, each with its size; delete to free it
	// (voice/space.py). Models are awl's own files; programs are removed with pacman, in the terminal.
	property var space: ({ items: [], packages: [] })
	property string spaceBusy: ""     // the id being deleted or downloaded
	property string spaceSay: ""      // how far a download is, or what went wrong
	readonly property string spacePy: Quickshell.shellPath("voice/space.py")
	function mb(bytes: real): string { return bytes >= 1e9 ? (bytes / 1e9).toFixed(1) + " GB" : Math.max(1, Math.round(bytes / 1e6)) + " MB"; }
	readonly property real spaceTotal: space.items.reduce((t, i) => t + i.bytes, 0) + space.packages.reduce((t, p) => t + p.bytes, 0)
	Process {
		id: spaceList
		running: true
		command: ["python3", root.spacePy, "list"]
		stdout: StdioCollector { onStreamFinished: { try { root.space = JSON.parse(text); } catch (e) {} } }
	}
	Timer { interval: 8000; repeat: true; running: root.visible && !spaceJob.running; onTriggered: if (!spaceList.running) spaceList.running = true }
	Process {
		id: spaceJob
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (m.progress !== undefined) root.spaceSay = Math.round(m.progress * 100) + "%";
				else if (m.error) root.spaceSay = m.error;
				else root.spaceSay = "";
			}
		}
		onExited: { root.spaceBusy = ""; spaceList.running = true; check.running = true; brainCheck.running = true; }
	}
	function spaceDo(what: string, id: string): void {
		if (spaceJob.running) return;
		spaceBusy = id;
		spaceSay = what === "get" ? "Starting…" : "";
		spaceJob.command = ["python3", spacePy, what, id];
		spaceJob.running = true;
	}

	component SpaceRow: Item {
		id: row
		property string name
		property string about
		property real bytes
		property bool have
		property string doing: ""        // this one is being deleted or downloaded
		property string action: "Delete"
		property bool canGet: true
		signal remove
		signal fetch
		property bool sure: false
		width: parent ? parent.width : 0
		height: 46
		Timer { id: unsure; interval: 4000; onTriggered: row.sure = false }
		Column {
			anchors { left: parent.left; right: rowButton.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
			spacing: 2
			Text { width: parent.width; elide: Text.ElideRight; text: row.name; color: row.have ? Theme.text : Theme.textDim; font { pixelSize: 13; weight: Font.DemiBold } }
			Text {
				width: parent.width
				elide: Text.ElideRight
				text: row.doing ? (row.doing === "get" ? "Downloading… " : "Deleting… ") + root.spaceSay
					: (row.have ? root.mb(row.bytes) + " · " : "Not here · ") + row.about
				color: Theme.textDim
				font.pixelSize: 11
			}
		}
		PillButton {
			id: rowButton
			anchors { right: parent.right; verticalCenter: parent.verticalCenter }
			visible: !row.doing && (row.have || row.canGet)
			height: 32
			text: !row.have ? "Download" : row.sure ? "Sure? Click again" : row.action
			icon: !row.have ? "download" : row.sure ? "check" : "trash"
			tone: row.have && row.sure ? Theme.danger : Theme.text
			onClicked: {
				if (!row.have) { row.fetch(); return; }
				if (!row.sure) { row.sure = true; unsure.restart(); return; }
				row.sure = false;
				row.remove();
			}
		}
	}

	SettingCard {
		title: "Space"
		about: "What's been downloaded and installed for " + root.name + ", Notes' dictation and Files Plus' picture search: "
			+ root.mb(root.spaceTotal) + " in all. Delete what you don't use to free the space; anything can be downloaded again here."
		help: "Deleting a model turns off what needs it until it's downloaded again. Your own voice sample for “Only my voice” is kept. Programs are removed with pacman in the terminal, which asks for your password; installing one again is a click on its Install button."
		Column {
			width: parent.width
			spacing: 4
			Text { text: "Models"; color: Theme.textDim; font { pixelSize: 12; weight: Font.DemiBold } }
			Repeater {
				model: root.space.items
				SpaceRow {
					required property var modelData
					name: modelData.name
					about: modelData.about
					bytes: modelData.bytes
					have: modelData.have
					doing: root.spaceBusy === modelData.id ? spaceJob.command[2] : ""
					// a brain model downloads only with Ollama there
					canGet: modelData.kind !== "brain" || root.brain.ollama
					onRemove: root.spaceDo("delete", modelData.id)
					onFetch: root.spaceDo("get", modelData.id)
				}
			}
			Item { width: 1; height: 8 }
			Text { text: "Programs"; color: Theme.textDim; font { pixelSize: 12; weight: Font.DemiBold } }
			Repeater {
				model: root.space.packages.filter(p => p.have)
				SpaceRow {
					required property var modelData
					name: modelData.real
					about: modelData.about
					bytes: modelData.bytes
					have: true
					action: "Remove"
					onRemove: Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Terminal.qml")], environment: { AWL_RUN: "sudo pacman -Rns " + modelData.real } })
				}
			}
		}
	}
}
