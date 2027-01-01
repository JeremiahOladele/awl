import Quickshell
import QtQuick

// The status menu: dragged up out of the bottom right corner of the border (a click alone doesn't
// open it). Kept small, for quick things: workspaces, the clean mic's voice, the recording while
// there is one, and a grid of quick toggles (keep awake, autosave, gaming, clean mic, record).
// `glass` is the shape the border grows to hold it, out of the bottom and right edges.
Item {
	id: root
	required property string screenName
	readonly property bool open: Ui.statusScreen === screenName
	signal closed

	property real reach: open ? 1 : 0
	Behavior on reach { NumberAnimation { duration: Theme.ms(360); easing.type: root.open ? Easing.OutQuint : Easing.InOutCubic } }
	readonly property rect glass: reach <= 0 ? Qt.rect(0, 0, 0, 0)
		: Qt.rect(x, y, parent.width - x + Theme.rounding, parent.height - y + Theme.rounding)
	readonly property Region region: Region { item: root.reach > 0 ? root : null }

	width: 380
	height: (body.height + 32) * reach
	x: parent.width - Theme.sides.r - width
	y: parent.height - Theme.sides.b - height
	clip: true
	visible: reach > 0

	Rectangle { anchors.fill: parent; topLeftRadius: Theme.rounding; color: Theme.shade }
	MouseArea { anchors.fill: parent } // clicks on it don't close it

	// typing a workspace's name: the frame gives this menu the keyboard
	readonly property bool wantsKeys: naming
	property bool naming: false
	onWantsKeysChanged: if (wantsKeys) Qt.callLater(() => wsName.take())
	onOpenChanged: if (!open) { naming = false; voicesOpen = false; } else Workspaces.refresh()

	component RoundButton: Rectangle {
		id: rb
		property string icon
		property color tone: Qt.alpha(Theme.text, 0.1)
		property color iconColor: Theme.text
		signal clicked
		width: 44; height: 34; radius: 17
		color: rbHit.containsMouse ? Qt.lighter(tone, 1.25) : tone
		Icon { visible: rb.icon !== "clipper"; anchors.centerIn: parent; name: rb.icon; size: 16; color: rb.iconColor }
		ClipperMark { visible: rb.icon === "clipper"; anchors.centerIn: parent; size: 20; color: rb.iconColor }
		MouseArea { id: rbHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: rb.clicked() }
	}

	Column {
		id: body
		x: 16
		y: 16
		width: parent.width - 32
		spacing: 8

		// ---- Workspaces: save what is open under a name; opened again from here or the start menu.
		// With autosave on, the times it can go back to are here too.
		Rectangle {
			width: parent.width
			height: wsCol.height + 24
			radius: 18
			color: Qt.alpha(Theme.text, 0.065)
			Column {
				id: wsCol
				x: 12; y: 12
				width: parent.width - 24
				spacing: 10
				Item {
					width: parent.width
					height: 36
					Rectangle {
						id: wsRound
						anchors.verticalCenter: parent.verticalCenter
						width: 36; height: 36; radius: 18
						color: Qt.alpha(Theme.text, 0.12)
						Icon { anchors.centerIn: parent; name: "grid"; size: 18 }
					}
					Column {
						anchors { left: wsRound.right; leftMargin: 12; right: wsSave.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
						spacing: 1
						Text { text: "Workspaces"; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
						Text {
							width: parent.width
							elide: Text.ElideRight
							text: Workspaces.busy || (Workspaces.saved.length ? "Also in the start menu" : "Save every open app and where it is")
							color: Theme.textDim
							font.pixelSize: 11
						}
					}
					PillButton {
						id: wsSave
						anchors { right: parent.right; verticalCenter: parent.verticalCenter }
						height: 30
						text: root.naming ? "Cancel" : "Save"
						icon: root.naming ? "" : "plus"
						onClicked: root.naming = !root.naming
					}
				}
				Field {
					id: wsName
					visible: root.naming
					width: parent.width
					height: 36
					hint: "Name it (like “Big project”) and press Enter"
					icon: "edit"
					onAccepted: { Workspaces.save(text); text = ""; root.naming = false; }
				}
				Flow {
					visible: Workspaces.saved.length > 0
					width: parent.width
					spacing: 6
					Repeater {
						model: Workspaces.saved.slice(0, 6)
						MenuChip {
							required property var modelData
							text: modelData.name
							tip: modelData.windows + (modelData.windows === 1 ? " window" : " windows") + " · " + modelData.apps.join(", ") + " · saved " + Workspaces.when(modelData.time)
							forgettable: true
							onClicked: { root.closed(); Workspaces.open(modelData.name, modelData.file); }
							onForget: Workspaces.remove(modelData.name)
						}
					}
				}
				// autosave: the starting point and the latest few
				Row {
					visible: Workspaces.autosaveOn && Workspaces.auto.length > 0
					width: parent.width
					spacing: 8
					Icon { id: backIcon; anchors.verticalCenter: parent.verticalCenter; name: "history"; size: 15; color: Theme.textDim }
					Flow {
						width: parent.width - backIcon.width - 8
						spacing: 6
						Repeater {
							model: {
								const all = Workspaces.auto, start = all.filter(a => a.start), rest = all.filter(a => !a.start).slice(0, start.length ? 3 : 4);
								return start.concat(rest);
							}
							MenuChip {
								required property var modelData
								height: 28
								text: (modelData.start ? "Start · " : "") + Workspaces.when(modelData.time)
								tip: "Go back to " + modelData.windows + (modelData.windows === 1 ? " window" : " windows") + ": " + modelData.apps.join(", ")
								onClicked: { root.closed(); Workspaces.open("", modelData.file); }
							}
						}
					}
				}
			}
		}

		// ---- The clean mic's voice: a drop-down that pops out over the menu (VoicePop)
		Rectangle {
			id: voiceRow
			width: parent.width
			height: 56
			radius: 18
			color: Qt.alpha(Theme.text, 0.065)
			Rectangle {
				id: micRound
				x: 12
				anchors.verticalCenter: parent.verticalCenter
				width: 36; height: 36; radius: 18
				color: Qt.alpha(Theme.text, 0.12)
				Icon { anchors.centerIn: parent; name: Settings.cleanMic ? "mic" : "micoff"; size: 18; solid: true }
			}
			Column {
				anchors { left: micRound.right; leftMargin: 12; right: voiceBox.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
				spacing: 1
				Text { text: "Voice"; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
				Text {
					width: parent.width
					elide: Text.ElideRight
					text: !Settings.cleanMic ? "Clean mic is off"
						: Voice.restarting ? "Starting…"
						: !Voice.rnnoise && !Voice.echoCancel ? "Needs RNNoise: see Settings › Voice"
						: Settings.cleanMicEverywhere ? "Clean mic, for every app" : "Clean mic"
					color: Theme.textDim
					font.pixelSize: 11
				}
			}
			Rectangle {
				id: voiceBox
				anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
				width: Math.min(voiceName.implicitWidth + 46, 170)
				height: 36
				radius: 18
				color: voiceHit.containsMouse || root.voicesOpen ? Qt.alpha(Theme.text, 0.14) : Qt.alpha(Theme.text, 0.08)
				Text {
					id: voiceName
					x: 14
					anchors.verticalCenter: parent.verticalCenter
					width: parent.width - 42
					elide: Text.ElideRight
					text: LabVoices.current || "Your own tuning"
					color: Theme.text
					font { pixelSize: 13; weight: Font.DemiBold }
				}
				Icon {
					anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
					name: "down"; size: 15; color: Theme.textDim
					rotation: root.voicesOpen ? 180 : 0
					Behavior on rotation { NumberAnimation { duration: Theme.ms(180) } }
				}
				MouseArea { id: voiceHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.voicesOpen = !root.voicesOpen }
			}
		}

		// ---- Recording: only while there is one (the Record tile below starts it)
		Rectangle {
			id: rec
			visible: Clipper.recording || Clipper.busy !== ""
			width: parent.width
			height: visible ? recCol.height + 24 : 0
			radius: 18
			color: Qt.alpha(Theme.text, 0.065)
			readonly property color tone: Clipper.overLimit ? Theme.warning : "#e5484d"
			Column {
				id: recCol
				x: 12; y: 12
				width: parent.width - 24
				spacing: 10
				Item {
					width: parent.width
					height: 36
					Rectangle {
						id: recRound
						anchors.verticalCenter: parent.verticalCenter
						width: 36; height: 36; radius: 18
						color: Qt.alpha("#e5484d", 0.2)
						ClipperMark {
							anchors.centerIn: parent
							size: 22
							color: rec.tone
							breathing: Clipper.recording && !Clipper.paused && root.open
							Behavior on color { ColorAnimation { duration: Theme.ms(300) } }
						}
					}
					Column {
						anchors { left: recRound.right; leftMargin: 12; right: recButtons.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
						spacing: 1
						Text {
							width: parent.width
							elide: Text.ElideMiddle
							text: Clipper.recording ? Clipper.recName : "Clipper"
							color: Theme.text
							font { pixelSize: 14; weight: Font.DemiBold }
						}
						Text {
							width: parent.width
							elide: Text.ElideRight
							text: {
								if (!Clipper.recording) return Clipper.busy + "…";
								const t = Math.floor(Clipper.seconds), mm = Math.floor(t / 60), ss = String(t % 60).padStart(2, "0");
								const mb = (Clipper.size / 1e6).toFixed(Clipper.size < 1e7 ? 1 : 0) + (Clipper.discord ? ` of ${Clipper.limitMB} MB` : " MB");
								return (Clipper.paused ? "Paused at " : "") + mm + ":" + ss + " · " + mb;
							}
							color: Theme.textDim
							font.pixelSize: 11
						}
					}
					Row {
						id: recButtons
						visible: Clipper.recording
						anchors { right: parent.right; verticalCenter: parent.verticalCenter }
						spacing: 6
						HelpDot {
							anchors.verticalCenter: parent.verticalCenter
							text: "Pause leaves the paused part out of the recording." + (Clipper.discord ? ` With the Discord preset, a recording over ${Clipper.limitMB} MB is made small enough to send when you stop; the dot turns yellow once it's over.` : "")
						}
						RoundButton { icon: Clipper.paused ? "play" : "pause"; onClicked: Clipper.pause() }
						RoundButton { icon: "clipper"; tone: Qt.alpha("#e5484d", 0.2); iconColor: "#ff5c62"; onClicked: Clipper.stop("the stop button in the status menu") } // stop
					}
				}
				// Discord: how much of the size it takes is used
				Rectangle {
					visible: Clipper.recording && Clipper.discord
					width: parent.width
					height: 5
					radius: 2.5
					color: Qt.alpha(Theme.text, 0.12)
					Rectangle {
						width: parent.width * Math.min(1, Clipper.size / (Clipper.limitMB * 1e6))
						height: parent.height
						radius: 2.5
						color: Theme.slider
						Behavior on width { NumberAnimation { duration: 400 } }
					}
				}
			}
		}

		// ---- Quick toggles: a click switches each
		Grid {
			id: tiles
			width: parent.width
			columns: 6
			spacing: 6
			readonly property real tileW: (width - spacing * (columns - 1)) / columns
			QuickTile {
				width: tiles.tileW
				icon: "coffee"; label: "Awake"
				on: Mode.awake
				tip: Mode.awake ? "Keep awake is on: the computer doesn't dim or sleep for being left alone. Closing the lid still sleeps." : "Keep awake: the computer doesn't dim or sleep for being left alone, until you turn it off. Closing the lid still sleeps."
				onClicked: Mode.setAwake(!Mode.awake)
			}
			QuickTile {
				width: tiles.tileW
				icon: "history"; label: "Autosave"
				on: Workspaces.autosaveOn
				tip: Workspaces.autosaveOn ? "Autosave is on since " + Workspaces.when(Workspaces.since) + (Workspaces.last ? ", saved " + Workspaces.when(Workspaces.last) : "") + ". Go back to a time from the Workspaces card." : "Autosave: every open app and where it is gets saved every 5 minutes, so you can go back if something goes wrong. The last hour is kept."
				onClicked: Workspaces.setAutosave(!Workspaces.autosaveOn)
			}
			QuickTile {
				width: tiles.tileW
				icon: "gamepad"; label: "Gaming"
				on: Mode.mode === "gaming"
				tip: "Gaming mode: awl keeps out of a game's way and rests what would slow it down. Pick what in Config › Gaming. Your other settings aren't changed. Super+G switches it too."
				onClicked: Mode.setMode(Mode.mode === "gaming" ? "regular" : "gaming")
			}
			QuickTile {
				width: tiles.tileW
				icon: "mic"; label: "Clean mic"
				on: Settings.cleanMic
				tip: "Clean mic: background noise and this computer's own sound are taken out of your mic. Lex and Notes listen through it, and other apps can pick “awl clean mic”. Pick how it makes you sound under Voice."
				onClicked: Settings.set("cleanMic", !Settings.cleanMic)
			}
			QuickTile {
				width: tiles.tileW
				icon: "soundoff"; label: "Block PC"
				on: Settings.cleanMicEcho
				tip: (Settings.cleanMicEcho ? "On: only your mic goes through to people. What this computer plays is taken out of your clean mic, and isn't sent with a screen share. "
						+ (Voice.shareBlocked.length ? "Silenced now: " + Voice.shareBlocked.join(", ") + ". " : "")
						: "Off: people on a call can hear what this computer plays, like a song, through your speakers or with a screen share. ")
					+ (!Voice.echoCancel ? "Taking it out of your mic needs PipeWire's echo canceller (pipewire-audio)." : "Switching it doesn't interrupt a call.")
				onClicked: Settings.set("cleanMicEcho", !Settings.cleanMicEcho)
			}
			QuickTile {
				width: tiles.tileW
				clipperMark: true; label: Clipper.recording ? "Stop" : "Record"
				on: Clipper.recording
				lit: Clipper.overLimit ? Theme.warning : "#e5484d"
				breathing: Clipper.recording && !Clipper.paused && root.open
				tip: Clipper.recording ? "Stop the recording" : "Record the screen: pick what to record in Clipper's bar." + (Clipper.replayOn ? ` The last ${ClipSettings.get("replaySeconds")} s are kept ready too.` : "")
				onClicked: {
					if (Clipper.recording) { Clipper.stop("the record tile in the status menu"); return; }
					root.closed();
					Clipper.toggle(root.screenName);
					Clipper.kind = "video";
				}
			}
		}
	}

	// ---- the voice list, popped out over the menu; a click anywhere else closes it
	property bool voicesOpen: false
	MouseArea {
		anchors.fill: parent
		z: 19
		visible: root.voicesOpen
		onClicked: root.voicesOpen = false
	}
	VoicePop {
		id: voicePop
		z: 20
		visible: root.voicesOpen
		x: body.x + 8
		width: body.width - 16
		// under the voice box if there's room, else moved up so it stays inside the menu
		readonly property real below: body.y + voiceRow.y + voiceRow.height + 4
		most: root.height - 24
		y: Math.max(12, Math.min(below, root.height - 12 - height))
		onChose: root.voicesOpen = false
		onLeave: root.closed()
	}
}
