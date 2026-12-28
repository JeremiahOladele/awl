import QtQuick

// The battery as a tank of water: it pours in when shown, sloshes, and settles at the real level.
Rectangle {
	id: root
	property bool full: false // let the water in
	readonly property var battery: SystemState.battery ?? { kind: "battery", level: 0, title: "", detail: "" }
	radius: 20
	color: Qt.alpha(Theme.text, 0.065)

	property real level: full ? battery.level : 0
	Behavior on level { NumberAnimation { id: pour; duration: Theme.ms(1900); easing.type: Easing.OutBack; easing.overshoot: 0.5 } }
	// Waves are high while the water is moving, then calm down.
	property real swell: pour.running ? 9 : 2.6
	Behavior on swell { NumberAnimation { duration: Theme.ms(pour.running ? 250 : 2600); easing.type: Easing.OutQuad } }

	ShaderEffect {
		anchors.fill: parent
		fragmentShader: Qt.resolvedUrl("shaders/water.frag.qsb")
		property real level: Math.max(0, Math.min(1, root.level))
		property real swell: root.swell
		property real radius: root.radius
		property vector2d size: Qt.vector2d(width, height)
		property color tint: root.battery.kind === "low" ? Theme.danger : Theme.slider
		Behavior on tint { ColorAnimation { duration: Theme.ms(400) } }
		// Round numbers, so the waves join up when it starts over
		property real time: 0
		NumberAnimation on time { from: 0; to: 20 * Math.PI; duration: 62832; loops: Animation.Infinite; running: root.visible }
	}

	// Dark writing once the water is behind it
	component Wet: Text {
		id: wet
		textFormat: Text.PlainText
		color: under(wet) ? Theme.ink : Theme.text
		Behavior on color { ColorAnimation { duration: Theme.ms(200) } }
	}
	function under(item: Item): bool { return item.parent.y + item.y + item.height / 2 > height * (1 - level); }

	BatteryIcon {
		id: picture
		x: 14
		y: 14
		size: 24
		level: root.battery.level * Math.min(1, root.level / Math.max(0.01, root.battery.level))
		visible: !root.under(title)
	}
	Icon { x: 12; y: 14; size: 24; visible: root.under(title); name: "battery"; color: Theme.ink }
	Item {
		id: title
		x: 14
		y: 46
		width: parent.width - 28
		height: 20
		Wet { text: "Battery"; font { pixelSize: 15; weight: Font.DemiBold } }
	}
	Column {
		anchors { right: parent.right; left: parent.left; bottom: parent.bottom; margins: 14 }
		Wet {
			width: parent.width
			horizontalAlignment: Text.AlignRight
			wrapMode: Text.Wrap
			text: root.battery.detail
			font.pixelSize: 12
		}
		Wet {
			width: parent.width
			horizontalAlignment: Text.AlignRight
			text: Math.round(Math.max(0, Math.min(1, root.level)) * 100) + "%"
			font { pixelSize: 32; weight: Font.Bold }
		}
	}
}
