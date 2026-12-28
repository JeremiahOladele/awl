import QtQuick
import QtMultimedia

// A voice memo in a note: it plays, shows how loud it was along the way, and can be turned into
// words, which can then be fixed by hand or put into the note under it. While it is being recorded
// it shows the microphone's level instead.
Rectangle {
	id: card
	required property var doc
	required property int index
	required property var block // its row in doc.blocks
	property var app // NotesView: the levels while recording
	property bool marked: false
	property real zoom: 1
	readonly property bool recording: block.type === "recording"
	readonly property bool working: block.state === "working"
	readonly property var peaks: recording ? (app?.levels ?? []) : (() => { try { return JSON.parse(block.peaks || "[]"); } catch (e) { return []; } })()
	readonly property real seconds: recording ? (app?.recordSeconds ?? 0) : player.duration > 0 ? player.duration / 1000 : block.seconds
	readonly property real played: player.duration > 0 ? player.position / player.duration : 0
	readonly property bool playing: player.playbackState === MediaPlayer.PlayingState

	function clock(s: real): string {
		const t = Math.max(0, Math.round(s));
		return Math.floor(t / 60) + ":" + String(t % 60).padStart(2, "0");
	}

	height: column.height + 28
	radius: 18
	color: AppLook.surface
	border { width: marked ? 2 : 1; color: marked ? AppLook.accent : AppLook.line }

	MediaPlayer {
		id: player
		property bool started: false
		source: started && !card.recording ? "file://" + card.doc.folder + "/" + card.block.file : ""
		audioOutput: AudioOutput {}
	}
	function toggle(): void {
		if (recording) return;
		player.started = true;
		if (playing) player.pause(); else player.play();
	}

	Column {
		id: column
		x: 16
		y: 14
		width: parent.width - 32
		spacing: 12

		Row {
			id: top
			width: parent.width
			height: 44
			spacing: 14

			// play, or the red dot while recording
			Rectangle {
				width: 44
				height: 44
				radius: 22
				anchors.verticalCenter: parent.verticalCenter
				color: card.recording ? Qt.alpha(Theme.danger, 0.18) : playHit.containsMouse ? Qt.lighter(AppLook.accent, 1.1) : AppLook.accent
				Rectangle {
					visible: card.recording
					anchors.centerIn: parent
					width: 14
					height: 14
					radius: 7
					color: Theme.danger
					SequentialAnimation on opacity {
						running: card.recording
						loops: Animation.Infinite
						NumberAnimation { to: 0.3; duration: 600 }
						NumberAnimation { to: 1; duration: 600 }
					}
				}
				Icon { visible: !card.recording; anchors.centerIn: parent; name: card.playing ? "pause" : "play"; size: 18; color: Theme.ink }
				MouseArea { id: playHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: card.toggle() }
			}

			// how loud it is along the way; a click plays from there
			Item {
				id: wave
				width: top.width - 44 - 14 - time.width - 14 - tools.width - 14
				height: 44
				anchors.verticalCenter: parent.verticalCenter
				readonly property int bars: Math.max(12, Math.floor(width / 7))
				Row {
					anchors.verticalCenter: parent.verticalCenter
					spacing: 3
					Repeater {
						model: wave.bars
						Rectangle {
							required property int index
							// recording: the newest levels at the right
							readonly property real level: {
								const p = card.peaks;
								if (!p.length) return 0;
								if (card.recording) { const k = p.length - wave.bars + index; return k >= 0 ? p[k] : 0; }
								return p[Math.min(p.length - 1, Math.floor(index * p.length / wave.bars))];
							}
							width: 4
							height: 4 + level * 34
							radius: 2
							anchors.verticalCenter: parent.verticalCenter
							color: card.recording ? Theme.danger : index / wave.bars < card.played ? AppLook.accent : Qt.alpha(Theme.text, 0.3)
							Behavior on height { enabled: card.recording; NumberAnimation { duration: 80 } }
						}
					}
				}
				MouseArea {
					anchors.fill: parent
					enabled: !card.recording
					cursorShape: Qt.PointingHandCursor
					onClicked: mouse => {
						player.started = true;
						const to = mouse.x / width;
						if (!card.playing) player.play();
						Qt.callLater(() => { if (player.duration > 0) player.position = to * player.duration; });
					}
				}
			}

			Text {
				id: time
				anchors.verticalCenter: parent.verticalCenter
				text: card.recording ? card.clock(card.seconds) : card.playing || player.position > 0 ? card.clock(player.position / 1000) + " / " + card.clock(card.seconds) : card.clock(card.seconds)
				color: card.recording ? Theme.danger : Theme.textDim
				font { pixelSize: 13; features: { "tnum": 1 } }
			}

			Row {
				id: tools
				anchors.verticalCenter: parent.verticalCenter
				spacing: 4
				NoteButton {
					visible: card.recording
					icon: "stop"
					text: "Stop"
					tone: Theme.danger
					onClicked: card.app.stopRecording()
				}
				NoteButton {
					visible: !card.recording && card.block.transcript === ""
					icon: "edit"
					text: card.working ? "Listening…" : "Words"
					tip: "Turn what's said into words"
					enabled: !card.working
					onClicked: card.doc.transcribe(card.index)
				}
				NoteButton {
					visible: !card.recording
					icon: "trash"
					tip: "Take this memo out"
					onClicked: card.doc.removeBlock(card.index)
				}
			}
		}

		// while recording: the words made out so far, greyed, and the keys
		Column {
			visible: card.recording
			width: parent.width
			spacing: 6
			Text {
				visible: card.block.transcript !== ""
				width: parent.width
				text: card.block.transcript
				wrapMode: Text.Wrap
				color: Qt.alpha(Theme.text, 0.45)
				font.pixelSize: 15 * card.zoom
			}
			Text {
				width: parent.width
				text: card.app?.recordEnding ? "Finishing…" : "Enter finishes · " + (card.app?.speechReady ? "Backspace takes back a word · " : "") + "Esc throws it away"
				wrapMode: Text.Wrap
				color: Theme.textDim
				font.pixelSize: 13
			}
		}

		// what was said
		Item {
			visible: !card.recording && (card.block.transcript !== "" || card.working)
			width: parent.width
			height: visible ? Math.max(words.implicitHeight, 22) + (card.block.transcript !== "" ? 40 : 0) : 0
			Text {
				visible: card.working && card.block.transcript === ""
				text: "Turning it into words…"
				color: Theme.textDim
				font { pixelSize: 14 * card.zoom; italic: true }
			}
			TextEdit {
				id: words
				visible: card.block.transcript !== ""
				width: parent.width
				text: card.block.transcript
				wrapMode: TextEdit.Wrap
				textFormat: TextEdit.PlainText
				selectByMouse: true
				color: Theme.text
				selectionColor: Qt.alpha(AppLook.accent, 0.45)
				selectedTextColor: Theme.text
				font.pixelSize: 15 * card.zoom
				onTextChanged: if (text !== card.block.transcript) card.doc.setTranscript(card.index, text)
			}
			Row {
				visible: card.block.transcript !== ""
				anchors { top: words.bottom; topMargin: 8; left: parent.left; leftMargin: -8 }
				spacing: 4
				NoteButton { icon: "down"; text: "Put in the note"; tip: "Add these words to the note, under the memo"; onClicked: card.doc.wordsBelow(card.index) }
				NoteButton { icon: "undo"; text: "Again"; tip: "Turn it into words again"; enabled: !card.working; onClicked: { card.doc.setTranscript(card.index, ""); card.doc.transcribe(card.index); } }
			}
		}
	}
}
