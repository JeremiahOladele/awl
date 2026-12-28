import QtQuick

// A quick toggle in the status menu's grid: an icon and a short name, lit while on. A click
// switches it. What it does is behind the little ? in its corner (shown while the pointer is on the
// tile): hold the pointer on the ? for a second.
Rectangle {
	id: tile
	property string icon
	property string label
	property bool on: false
	property color lit: Theme.slider
	property string tip
	property bool clipperMark: false // Clipper's own mark in place of an icon
	property bool breathing: false
	signal clicked

	height: 64
	radius: 16
	color: on ? (hit.containsMouse ? Qt.lighter(lit, 1.12) : lit) : Qt.alpha(Theme.text, hit.containsMouse ? 0.11 : 0.065)
	Behavior on color { ColorAnimation { duration: Theme.ms(180) } }
	Column {
		anchors.centerIn: parent
		width: parent.width - 4
		spacing: 6
		Item {
			anchors.horizontalCenter: parent.horizontalCenter
			width: 22; height: 22
			Icon { visible: !tile.clipperMark; anchors.centerIn: parent; name: tile.icon; size: 20; solid: true; color: tile.on ? Theme.ink : Theme.text }
			ClipperMark { visible: tile.clipperMark; anchors.centerIn: parent; size: 24; color: tile.on ? Theme.ink : Theme.text; breathing: tile.breathing }
		}
		Text {
			width: parent.width
			horizontalAlignment: Text.AlignHCenter
			elide: Text.ElideRight
			text: tile.label
			color: tile.on ? Theme.ink : Theme.text
			font { pixelSize: 10; weight: Font.DemiBold; letterSpacing: -0.1 }
		}
	}
	MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: tile.clicked() }
	Rectangle {
		id: help
		visible: tile.tip !== "" && (hit.containsMouse || helpHit.containsMouse)
		anchors { top: parent.top; right: parent.right; margins: 5 }
		width: 16; height: 16; radius: 8
		color: helpHit.containsMouse ? Qt.alpha(tile.on ? Theme.ink : Theme.text, 0.3) : Qt.alpha(tile.on ? Theme.ink : Theme.text, 0.16)
		Text { anchors.centerIn: parent; text: "?"; color: tile.on ? Theme.ink : Theme.text; font { pixelSize: 10; weight: Font.Bold } }
		MouseArea { id: helpHit; anchors { fill: parent; margins: -3 } hoverEnabled: true; cursorShape: Qt.WhatsThisCursor } // a click here doesn't switch the tile
		Tip { visible: helpHit.containsMouse; delay: 1000; text: tile.tip }
	}
}
