import QtQuick

// Upright solid battery, like the Wi-Fi fan: the whole of it faint, and full up to its real level.
Item {
	id: root
	property string kind: "battery"
	property real level: 1
	property real size: 20
	readonly property color tone: kind === "low" ? Theme.danger : kind === "charging" ? Theme.good : Theme.text
	readonly property color body: kind === "low" ? Theme.danger : Theme.text
	implicitWidth: size
	implicitHeight: size

	Rectangle { // the cap: lit once it is full
		anchors { horizontalCenter: parent.horizontalCenter; top: parent.top }
		width: 5
		height: 2.6
		radius: 1.3
		color: root.level >= 0.98 ? root.tone : Qt.alpha(root.body, 0.3)
	}
	Rectangle {
		id: shell
		anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
		width: 12
		height: root.size - 3.4
		radius: 3.5
		color: Qt.alpha(root.body, 0.3)
		Item {
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
			height: Math.max(2, parent.height * root.level)
			clip: true
			Behavior on height { NumberAnimation { duration: Theme.ms(400) } }
			Rectangle {
				anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
				height: shell.height
				radius: shell.radius
				color: root.tone
			}
		}
	}
	// Outlined in the dock's own dark so the bolt stays readable on the fill.
	Icon {
		anchors.centerIn: shell
		size: 16
		visible: root.kind === "charging" || root.kind === "plugged"
		name: "bolt"
		color: Theme.inverse
		fill: Theme.text
		stroke: 1.6
	}
}
