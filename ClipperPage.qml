import Quickshell
import Quickshell.Hyprland
import QtQuick

// Config › Clipper: how recordings are made, the last seconds kept ready, Discord's size, and your
// own presets (a name, how sharp, how smooth, how many megabits a second).
Column {
	id: root
	width: parent.width
	spacing: 12
	readonly property int screenHeight: Hyprland.focusedMonitor?.height ?? 1080

	component Card: Rectangle {
		default property alias content: inner.data
		property string title
		property string about
		width: root.width
		height: inner.height + 36
		radius: 20
		color: Qt.alpha(Theme.text, 0.065)
		Column {
			id: inner
			x: 22; y: 18
			width: parent.width - 44
			spacing: 10
			Text { text: parent.parent.title; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			Text { visible: text !== ""; width: parent.width; wrapMode: Text.Wrap; text: parent.parent.about; color: Theme.textDim; font.pixelSize: 12 }
		}
	}
	// A row of choices: [[value, label], …]
	component Chips: Flow {
		id: chips
		property var items: []
		property var value
		signal picked(var v)
		width: parent.width
		spacing: 6
		Repeater {
			model: chips.items
			Rectangle {
				required property var modelData
				readonly property bool on: chips.value === modelData[0]
				width: chipText.width + 26; height: 32; radius: 16
				color: on ? Theme.slider : Qt.alpha(Theme.text, chipHit.containsMouse ? 0.14 : 0.07)
				Text { id: chipText; anchors.centerIn: parent; text: modelData[1]; color: parent.on ? Theme.ink : Theme.text; font.pixelSize: 12 }
				MouseArea { id: chipHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: chips.picked(modelData[0]) }
			}
		}
	}
	component Line: Item { // words on the left, a switch on the right
		property string text
		property bool on
		signal toggled(bool on)
		width: parent.width
		height: 32
		Text { anchors.verticalCenter: parent.verticalCenter; text: parent.text; color: Theme.text; font.pixelSize: 13 }
		Toggle { anchors { right: parent.right; verticalCenter: parent.verticalCenter } on: parent.on; onToggled: on => parent.toggled(on) }
	}
	readonly property var rates: [[0, "Let it pick"], [2500, "2.5 Mb/s"], [5000, "5"], [8000, "8"], [12000, "12"], [20000, "20"], [40000, "40"]]

	Card {
		title: "Recordings"
		about: "How smooth and how many megabits a second. More is sharper in fast motion, and bigger. \"Let it pick\" keeps a very high quality and lets the size follow."
		Text { text: "Frames a second"; color: Theme.textDim; font.pixelSize: 12 }
		Chips { items: [[30, "30"], [60, "60"], [120, "120"]]; value: ClipSettings.get("fps"); onPicked: v => ClipSettings.set("fps", v) }
		Text { text: "Bitrate"; color: Theme.textDim; font.pixelSize: 12 }
		Chips { items: root.rates; value: ClipSettings.get("kbps"); onPicked: v => ClipSettings.set("kbps", v) }
		Line { text: "Show the cursor"; on: ClipSettings.get("cursor"); onToggled: on => ClipSettings.set("cursor", on) }
		Line { text: "Record the computer's sound"; on: ClipSettings.get("sound"); onToggled: on => ClipSettings.set("sound", on) }
		Line { text: "Record the microphone"; on: ClipSettings.get("mic"); onToggled: on => ClipSettings.set("mic", on) }
	}

	Card {
		title: "The last seconds"
		about: "Keeps what was just on screen, so \"Last 30 s\" (or Shift+Print) can save it after it happened. It records quietly on the graphics chip all the time and keeps it in memory, never on disk until you save."
		Line { text: "Keep the last seconds ready"; on: ClipSettings.get("replay"); onToggled: on => ClipSettings.set("replay", on) }
		// apart from recordings' mic: this one listens all the time, so the mic dot would always be on
		Line { text: "Include the microphone (always listening while this is on)"; on: ClipSettings.get("replayMic"); onToggled: on => ClipSettings.set("replayMic", on) }
		Chips { items: [[15, "15 s"], [30, "30 s"], [60, "1 min"], [120, "2 min"], [300, "5 min"]]; value: ClipSettings.get("replaySeconds"); onPicked: v => ClipSettings.set("replaySeconds", v) }
		// it records all the time: 60 frames a second keeps the graphics chip about twice as busy
		Chips { items: [[30, "30 fps"], [60, "60 fps (uses more graphics)"]]; value: ClipSettings.get("replayFps"); onPicked: v => ClipSettings.set("replayFps", v) }
	}

	Card {
		title: "Discord"
		about: "The Discord preset keeps a recording small enough to send: after it stops, a recording that came out bigger is made to fit, as sharp as that size allows. While recording, the size turns yellow once it passes this."
		Chips { items: [[10, "10 MB"], [20, "20 MB"], [25, "25 MB"], [50, "50 MB"], [500, "500 MB (Nitro)"]]; value: ClipSettings.get("discordMB"); onPicked: v => ClipSettings.set("discordMB", v) }
	}

	Card {
		title: "Pictures"
		about: "PNG keeps every pixel; JPG is smaller."
		Chips { items: [["png", "PNG"], ["jpg", "JPG"]]; value: ClipSettings.get("format"); onPicked: v => ClipSettings.set("format", v) }
		Text { width: parent.width; wrapMode: Text.Wrap; text: `Pictures go to ${ClipSettings.get("pictures")} and recordings to ${ClipSettings.get("videos")}, tagged Clipper in Files Plus.`; color: Theme.textDim; font.pixelSize: 12 }
	}

	Card {
		title: "Your presets"
		about: "They show in Clipper's quality list next to the sizes and Discord."
		Repeater {
			model: ClipSettings.get("presets")
			Rectangle {
				required property var modelData
				width: parent.width; height: 42; radius: 12
				color: Qt.alpha(Theme.text, 0.06)
				Text { x: 14; anchors.verticalCenter: parent.verticalCenter; text: modelData.name; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
				Text {
					x: 200; anchors.verticalCenter: parent.verticalCenter
					text: (modelData.height ? modelData.height + "p" : "Screen") + " · " + modelData.fps + " fps · " + (modelData.kbps ? (modelData.kbps / 1000) + " Mb/s" : "picked by it")
					color: Theme.textDim; font.pixelSize: 12
				}
				PillButton {
					anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
					height: 30; text: "Remove"; icon: "trash"
					onClicked: {
						ClipSettings.set("presets", ClipSettings.get("presets").filter(p => p.id !== modelData.id));
						if (ClipSettings.get("quality") === "preset:" + modelData.id) ClipSettings.set("quality", "native");
					}
				}
			}
		}
		// A new one
		Rectangle {
			id: maker
			width: parent.width
			height: makeCol.height + 28
			radius: 14
			color: Qt.alpha(Theme.text, 0.04)
			border { width: 1; color: Qt.alpha(Theme.text, 0.1) }
			property int height2: 720
			property int fps: 60
			property int kbps: 8000
			Column {
				id: makeCol
				x: 14; y: 14
				width: parent.width - 28
				spacing: 8
				Field { id: presetName; width: Math.min(320, parent.width); height: 36; hint: "Name (like “Game clips”)"; icon: "edit" }
				Text { text: "Lines"; color: Theme.textDim; font.pixelSize: 12 }
				Chips {
					items: ClipSettings.heights(root.screenHeight).map(h => [h, h + "p"]).concat([[0, "Screen (" + root.screenHeight + "p)"]])
					value: maker.height2
					onPicked: v => maker.height2 = v
				}
				Text { text: "Frames a second"; color: Theme.textDim; font.pixelSize: 12 }
				Chips { items: [[24, "24"], [30, "30"], [60, "60"], [120, "120"]]; value: maker.fps; onPicked: v => maker.fps = v }
				Text { text: "Bitrate"; color: Theme.textDim; font.pixelSize: 12 }
				Chips { items: root.rates; value: maker.kbps; onPicked: v => maker.kbps = v }
				PillButton {
					height: 32
					text: "Add the preset"
					icon: "plus"
					strong: true
					enabled: presetName.text.trim() !== ""
					onClicked: {
						const p = { id: String(Date.now()), name: presetName.text.trim(), height: maker.height2, fps: maker.fps, kbps: maker.kbps };
						ClipSettings.set("presets", ClipSettings.get("presets").concat([p]));
						presetName.text = "";
					}
				}
			}
		}
	}
	Item { width: 1; height: 8 }
}
