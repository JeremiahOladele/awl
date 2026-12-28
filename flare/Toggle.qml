import QtQuick

// An on/off switch.
Rectangle {
	id: root
	property bool on: false
	signal toggled
	width: 44; height: 26; radius: 13
	color: on ? Fl.accent : "#3a3648"
	Rectangle { x: root.on ? 21 : 3; y: 3; width: 20; height: 20; radius: 10; color: "white"; Behavior on x { NumberAnimation { duration: 120 } } }
	MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggled() }
}
