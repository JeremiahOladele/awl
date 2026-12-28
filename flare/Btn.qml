import QtQuick

// A round-cornered icon button. `on` tints the icon (and the plate, with `plate`).
Rectangle {
	id: root
	property string icon
	property string path: Fl.icons[icon] || ""
	property string tip
	property bool on: false
	property bool plate: false
	property bool filled: false
	property color tint: on ? Fl.accent : Fl.text
	property real iconSize: 18
	property alias hovered: hit.containsMouse
	signal clicked
	signal rightClicked
	signal held // pressed and held (the maximize button: split screen)
	property bool holdable: false
	width: 36
	height: 36
	radius: 10
	color: (on && plate) ? Qt.rgba(1, 1, 1, 0.1) : hit.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : "transparent"
	Ico { anchors.centerIn: parent; d: root.path; color: root.tint; size: root.iconSize; filled: root.filled }
	// held: a ring fills while it is held
	Rectangle {
		anchors.centerIn: parent
		visible: root.holdable
		width: parent.width - 6; height: width; radius: width / 2
		color: "transparent"
		border { width: 2; color: Fl.accent }
		opacity: hit.pressed ? 0.8 : 0
		scale: hit.pressed ? 1 : 0.4
		Behavior on scale { NumberAnimation { duration: hit.pressed ? 450 : 120 } }
		Behavior on opacity { NumberAnimation { duration: 120 } }
	}
	MouseArea {
		id: hit
		anchors.fill: parent
		hoverEnabled: true
		acceptedButtons: Qt.LeftButton | Qt.RightButton
		cursorShape: Qt.PointingHandCursor
		pressAndHoldInterval: 450
		onClicked: m => m.button === Qt.RightButton ? root.rightClicked() : root.clicked()
		onPressAndHold: m => { if (root.holdable && m.button === Qt.LeftButton) root.held(); else m.accepted = false; }
	}
	Tip { visible: root.tip !== "" && hit.containsMouse; text: root.tip }
}
