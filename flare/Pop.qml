import QtQuick

// A floating panel. Clicking anywhere outside closes it.
Item {
	id: root
	property bool open: false
	property alias box: box
	default property alias content: col.data
	property real boxWidth: 340
	anchors.fill: parent
	visible: open
	z: 50
	MouseArea { anchors.fill: parent; onClicked: root.open = false; onWheel: {} }
	Rectangle {
		id: box
		width: root.boxWidth
		height: col.height + 32
		radius: 16
		color: Fl.panel
		border.width: 1
		border.color: Qt.rgba(1, 1, 1, 0.1)
		MouseArea { anchors.fill: parent }
		Column {
			id: col
			x: 16; y: 16
			width: parent.width - 32
			spacing: 14
		}
	}
}
