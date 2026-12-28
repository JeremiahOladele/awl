import QtQuick

// One tag as a small pill in its color. `removable` shows an x; `smart` draws it dashed.
Rectangle {
	id: root
	property string name
	property color tone: "#8ec5ff"
	property bool removable: false
	property bool smart: false
	property real size: 22
	signal clicked
	signal removed
	implicitWidth: label.implicitWidth + (removable ? 30 : 18)
	implicitHeight: size
	radius: height / 2
	color: Qt.alpha(tone, press.containsMouse ? 0.32 : 0.2)
	border { width: smart ? 1 : 0; color: tone }
	Text {
		id: label
		x: 9
		anchors.verticalCenter: parent.verticalCenter
		text: root.name
		color: root.tone
		font.pixelSize: root.size * 0.52
	}
	MouseArea {
		id: press
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onClicked: root.clicked()
	}
	Icon {
		visible: root.removable
		anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
		name: "close"
		size: 13
		stroke: 2.2
		color: root.tone
		opacity: drop.containsMouse ? 1 : 0.7
		MouseArea { id: drop; anchors { fill: parent; margins: -4 } hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.removed() }
	}
}
