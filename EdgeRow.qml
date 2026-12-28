import QtQuick

// What the rim of liquid glass bends (Settings.edge), and for a moving wallpaper which of its
// frames it bends.
SettingCard {
	id: root
	title: "Glass edge"
	about: !Theme.liquid ? "Only liquid glass bends light at its edge."
		: "The edge of liquid glass bends what is behind it. Moving wallpapers can't be read from directly, so choose how."
	enabled: Theme.liquid
	opacity: enabled ? 1 : 0.4

	readonly property var choices: [
		{ id: "frame", name: "Picked frame", about: "Bends a picture of your wallpaper. If it moves, pick the frame below; the edge stays on that frame." },
		{ id: "plain", name: "Basic", about: "Bends still pictures. On moving wallpapers the edge stays clear, showing the real wallpaper blurred." },
		{ id: "live", name: "Live", about: "Bends whatever is really next to the edge, as it changes. Looks the most real; uses more power, as awl watches the screen." }
	]
	readonly property var choice: choices.find(c => c.id === Settings.edge) ?? choices[1]

	readonly property var wallpaper: Wallpapers.current
	readonly property bool scene: Wallpapers.scene(wallpaper)
	readonly property bool picking: Settings.edge === "frame" && Wallpapers.moving(wallpaper)
	onPickingChanged: if (picking) Wallpapers.countFrames(wallpaper.id)
	Component.onCompleted: if (picking) Wallpapers.countFrames(wallpaper.id)

	Column {
		width: parent.width
		spacing: 14
		Row {
			spacing: 10
			Repeater {
				model: root.choices
				PillButton {
					required property var modelData
					text: modelData.name
					strong: Settings.edge === modelData.id
					onClicked: Settings.set("edge", modelData.id)
				}
			}
		}
		Text {
			width: parent.width
			wrapMode: Text.Wrap
			text: root.choice.about
			color: Theme.textDim
			font.pixelSize: 13
		}

		// Which frame, for a moving wallpaper
		Row {
			id: picker
			visible: root.picking
			width: parent.width
			spacing: 16
			// Scenes have no end to count to: up to 20 seconds in, at the 30 frames a second they play at.
			readonly property int last: root.scene ? 600 : Math.max(0, (root.wallpaper?.frames ?? 1) - 1)
			readonly property bool known: root.scene || (root.wallpaper?.frames ?? 0) > 0
			property int value: Wallpapers.frameOf(root.wallpaper)
			Connections {
				target: root
				function onWallpaperChanged() { if (!touch.pressed) picker.value = Wallpapers.frameOf(root.wallpaper); }
			}
			function pick(x: real): void {
				const n = Math.round(last * Math.max(0, Math.min(1, (x - knob.width / 2) / (track.width - knob.width))));
				if (n === value) return;
				value = n;
				if (!root.scene) Wallpapers.pickFrame(root.wallpaper.id, n); // quick enough to follow the drag
			}
			function done(): void {
				if (value !== Wallpapers.frameOf(root.wallpaper)) Wallpapers.pickFrame(root.wallpaper.id, value);
			}

			RoundedImage {
				width: 176
				height: 99
				radius: 12
				source: !root.wallpaper ? "" : "file://" + (root.wallpaper.picture || root.wallpaper.still)
			}
			Column {
				width: parent.width - 176 - 16
				anchors.verticalCenter: parent.verticalCenter
				spacing: 10
				Item {
					width: parent.width
					height: label.height
					Text {
						id: label
						text: !picker.known ? "Counting its frames…"
							: root.scene ? `${(picker.value / 30).toFixed(1)} s in`
							: `Frame ${picker.value + 1} of ${picker.last + 1}`
						color: Theme.text
						font { pixelSize: 15; weight: Font.DemiBold }
					}
				}
				Rectangle {
					id: track
					width: parent.width
					height: 26
					radius: 13
					enabled: picker.known
					color: Qt.alpha(Theme.text, 0.10)
					Rectangle {
						width: knob.x + knob.width
						height: parent.height
						radius: 13
						color: Theme.slider
					}
					Rectangle {
						id: knob
						x: picker.value / Math.max(1, picker.last) * (track.width - width)
						width: 26
						height: 26
						radius: 13
						color: Theme.text
						scale: touch.pressed ? 1.12 : 1
						Behavior on scale { NumberAnimation { duration: Theme.ms(120) } }
					}
					// Only the knob moves it, dragged; a click elsewhere or the wheel over it does nothing
					// (the wheel scrolls the page)
					MouseArea {
						id: touch
						anchors { fill: parent; margins: -5 }
						hoverEnabled: true
						readonly property bool overKnob: containsMouse && mouseX - 5 >= knob.x - 3 && mouseX - 5 <= knob.x + knob.width + 3
						cursorShape: overKnob || pressed ? Qt.PointingHandCursor : Qt.ArrowCursor
						property real grip: 0 // where on the knob it was grabbed, from its middle
						onPressed: m => {
							const inside = m.x - 5 - knob.x;
							if (inside < -3 || inside > knob.width + 3) { m.accepted = false; return; }
							grip = inside - knob.width / 2;
						}
						onPositionChanged: m => { if (pressed) picker.pick(m.x - 5 - grip); }
						onReleased: picker.done()
					}
				}
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					visible: root.scene
					text: "The wallpaper starts again from the beginning to take it."
					color: Theme.textDim
					font.pixelSize: 12
				}
			}
		}
	}
}
