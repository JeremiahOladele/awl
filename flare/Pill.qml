import QtQuick

// A text button. `primary` makes it orange.
Rectangle {
	id: root
	property string text
	property bool primary: false
	property bool on: false
	signal clicked
	implicitWidth: t.width + 28
	height: 34
	radius: 10
	color: primary ? (hit.containsMouse ? "#ff9d5c" : Fl.accent) : on ? Qt.alpha(Fl.accent, 0.16) : hit.containsMouse ? Qt.rgba(1, 1, 1, 0.06) : "transparent"
	border.width: primary ? 0 : 1
	border.color: on ? Fl.accent : Qt.rgba(1, 1, 1, 0.12)
	Text { id: t; anchors.centerIn: parent; text: root.text; color: root.primary ? Fl.accentInk : root.on ? "#ffb380" : Fl.text; font.pixelSize: 13; font.weight: root.primary || root.on ? Font.DemiBold : Font.Normal }
	MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.clicked() }
}
