import QtQuick

// Brightness as a glow, like the Wi-Fi fan: the whole of it faint, and a solid middle that grows
// with the light.
Item {
	id: root
	property real level: 0
	property color color: Theme.inverse
	width: 20
	height: 20
	property real reach: Math.max(0, Math.min(1, level))
	Behavior on reach { NumberAnimation { duration: Theme.ms(160); easing.type: Easing.OutCubic } }
	Rectangle {
		anchors.centerIn: parent
		width: 18
		height: 18
		radius: 9
		color: Qt.alpha(root.color, 0.3)
	}
	Rectangle {
		anchors.centerIn: parent
		width: 7 + 8 * root.reach // a faint rim always stays: a glow, not a dot
		height: width
		radius: width / 2
		color: root.color
	}
}
