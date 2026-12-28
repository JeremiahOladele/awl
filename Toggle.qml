import QtQuick

// An on/off switch.
Rectangle {
	id: root
	property bool on: false
	signal toggled(on: bool)
	implicitWidth: 50
	implicitHeight: 28
	radius: height / 2
	opacity: enabled ? 1 : 0.45
	color: on ? Theme.slider : Qt.alpha(Theme.text, press.containsMouse ? 0.22 : 0.15)
	Behavior on color { ColorAnimation { duration: Theme.ms(160) } }
	Rectangle {
		width: parent.height - 6
		height: width
		radius: width / 2
		y: 3
		x: root.on ? root.width - width - 3 : 3
		color: root.on ? Theme.ink : Theme.text
		Behavior on x { NumberAnimation { duration: Theme.ms(200); easing.type: Easing.OutCubic } }
		Behavior on color { ColorAnimation { duration: Theme.ms(160) } }
	}
	MouseArea {
		id: press
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onClicked: root.toggled(!root.on)
	}
}
