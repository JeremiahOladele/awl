import QtQuick

// Flat bar that fills from the left as `value` goes from 0 to 1.
Item {
	id: root
	property real value: 0
	property color color: Theme.text
	implicitHeight: 7
	Rectangle {
		anchors.fill: parent
		radius: height / 2
		color: Qt.alpha(Theme.text, 0.13)
	}
	Rectangle {
		width: Math.max(height, parent.width * Math.min(1, root.value))
		height: parent.height
		radius: height / 2
		color: root.color
	}
}
