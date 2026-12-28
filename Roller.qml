import QtQuick

// One line of text that rolls upwards like a carousel when it changes.
Item {
	id: root
	property string text
	property alias font: now.font
	property color color: Theme.text

	property string current
	property string previous
	property real turn: 1

	implicitWidth: Math.max(now.implicitWidth, turn < 1 ? before.implicitWidth : 0)
	implicitHeight: now.implicitHeight
	clip: true

	onTextChanged: {
		previous = current;
		current = text;
		if (previous !== "") roll.restart();
	}

	NumberAnimation {
		id: roll
		target: root
		property: "turn"
		from: 0
		to: 1
		duration: Theme.ms(520)
		easing.type: Easing.InOutCubic
	}

	component Face: Text {
		// -1 = rolled out over the top, 0 = facing you, 1 = waiting below
		required property real at
		anchors.horizontalCenter: parent.horizontalCenter
		y: at * height
		opacity: 1 - Math.abs(at)
		visible: opacity > 0
		color: root.color
		transform: Rotation {
			origin.y: root.height / 2
			axis { x: 1; y: 0; z: 0 }
			angle: -at * 70
		}
	}
	Face { id: before; at: -root.turn; text: root.previous; font: now.font }
	Face { id: now; at: 1 - root.turn; text: root.current }
}
