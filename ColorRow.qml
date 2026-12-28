import QtQuick

// The tint, from ready-made colors or mixed by hand.
SettingCard {
	id: root
	title: "Color"
	about: Theme.liquid ? "Liquid glass is clear, so it has no color. Flat and frosted do." : "Tints the glass, and is the color itself for flat."
	enabled: !Theme.liquid
	opacity: enabled ? 1 : 0.4
	readonly property var ready: ["#1a172b", "#0e0f14", "#14263a", "#123330", "#2b1a3d", "#3d1526", "#3a2416", "#7c8aa5", "#c9b8e8", "#f1eef7"]

	// Kept apart from the color itself: black and white have no hue to read back.
	property real hue: 0
	property real strength: 0
	property real shine: 0
	readonly property color mixed: Qt.hsva(hue, strength, shine, 1)
	property bool own: false // the change came from here
	function read(): void {
		const c = Theme.chosen;
		if (c.hsvHue >= 0) hue = c.hsvHue;
		strength = c.hsvSaturation;
		shine = c.hsvValue;
	}
	Component.onCompleted: read()
	Connections {
		target: Theme
		function onChosenChanged() { if (!root.own) root.read(); }
	}
	function apply(): void {
		own = true;
		Settings.set("color", String(mixed));
		own = false;
	}

	Column {
		width: parent.width
		spacing: 14
		Row {
			spacing: 10
			Repeater {
				model: root.ready
				Rectangle {
					required property string modelData
					readonly property bool current: Qt.colorEqual(Theme.chosen, modelData)
					width: 36
					height: 36
					radius: 18
					color: modelData
					border { width: current ? 3 : 1; color: current ? Theme.text : Qt.alpha(Theme.text, 0.35) }
					scale: dot.pressed ? 0.9 : dot.containsMouse ? 1.1 : 1
					Behavior on scale { NumberAnimation { duration: Theme.ms(120) } }
					MouseArea {
						id: dot
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: Settings.set("color", parent.modelData)
					}
				}
			}
		}
		Row {
			width: parent.width
			spacing: 14

			// Across: paler to stronger. Down: brighter to darker.
			Rectangle {
				id: square
				width: parent.width - 60
				height: 120
				radius: 12
				gradient: Gradient {
					orientation: Gradient.Horizontal
					GradientStop { position: 0; color: "white" }
					GradientStop { position: 1; color: Qt.hsva(root.hue, 1, 1, 1) }
				}
				Rectangle {
					anchors.fill: parent
					radius: parent.radius
					gradient: Gradient {
						GradientStop { position: 0; color: "transparent" }
						GradientStop { position: 1; color: "black" }
					}
				}
				Handle { x: root.strength * square.width - width / 2; y: (1 - root.shine) * square.height - height / 2; color: root.mixed }
				MouseArea {
					anchors.fill: parent
					preventStealing: true
					cursorShape: Qt.CrossCursor
					onPressed: m => pick(m)
					onPositionChanged: m => pick(m)
					function pick(m: var): void {
						root.strength = Math.max(0, Math.min(1, m.x / width));
						root.shine = 1 - Math.max(0, Math.min(1, m.y / height));
						root.apply();
					}
				}
			}
			Rectangle { // hue
				id: rainbow
				width: 46
				height: 120
				radius: 12
				gradient: Gradient {
					GradientStop { position: 0; color: "#f00" }
					GradientStop { position: 0.167; color: "#ff0" }
					GradientStop { position: 0.333; color: "#0f0" }
					GradientStop { position: 0.5; color: "#0ff" }
					GradientStop { position: 0.667; color: "#00f" }
					GradientStop { position: 0.833; color: "#f0f" }
					GradientStop { position: 1; color: "#f00" }
				}
				Handle { x: (rainbow.width - width) / 2; y: root.hue * rainbow.height - height / 2; color: Qt.hsva(root.hue, 1, 1, 1) }
				MouseArea {
					anchors.fill: parent
					preventStealing: true
					cursorShape: Qt.PointingHandCursor
					onPressed: m => pick(m)
					onPositionChanged: m => pick(m)
					function pick(m: var): void {
						root.hue = Math.max(0, Math.min(0.999, m.y / height));
						root.apply();
					}
				}
			}
		}
	}
	component Handle: Rectangle {
		width: 20
		height: 20
		radius: 10
		border { width: 3; color: "white" }
	}
}
