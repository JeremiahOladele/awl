import QtQuick

Item {
	id: root
	property string kind: "on"
	property real size: 20
	implicitWidth: size
	implicitHeight: size

	Icon {
		anchors.centerIn: parent
		size: root.size
		name: "bluetooth"
		solid: true
		opacity: root.kind === "off" ? 0.35 : 1
		SequentialAnimation on opacity {
			running: root.kind === "connecting" && root.visible
			loops: Animation.Infinite
			alwaysRunToEnd: true
			NumberAnimation { to: 0.3; duration: Theme.ms(500) }
			NumberAnimation { to: 1; duration: Theme.ms(500) }
		}
	}
	Icon { anchors.centerIn: parent; size: root.size; visible: root.kind === "off"; name: "slash" }
	Icon { anchors.centerIn: parent; size: root.size; visible: root.kind === "connected"; name: "dots"; stroke: 2.4 }
}
