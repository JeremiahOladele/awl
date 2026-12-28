import QtQuick

// A small "?" that explains something when the cursor is on it, so the explanation needn't sit on screen.
Rectangle {
	id: root
	property string text
	width: 20; height: 20; radius: 10
	color: Qt.alpha(Theme.text, hit.containsMouse ? 0.22 : 0.1)
	Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
	Text { anchors.centerIn: parent; text: "?"; color: Theme.textDim; font { pixelSize: 12; weight: Font.Bold } }
	MouseArea { id: hit; anchors { fill: parent; margins: -4 } hoverEnabled: true }
	Tip { visible: hit.containsMouse && root.visible; text: root.text }
}
