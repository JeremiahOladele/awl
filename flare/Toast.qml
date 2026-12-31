import QtQuick

// A short message at the bottom of a window, with an optional button.
Rectangle {
	id: toast
	property var action: null
	property string actionText
	function say(text: string, button: string, does: var): void {
		toastText.text = text;
		actionText = button;
		action = does;
		opacity = 1;
		toastTimer.restart();
	}
	visible: opacity > 0
	opacity: 0
	Behavior on opacity { NumberAnimation { duration: 150 } }
	width: toastRow.width + 28
	height: 42
	radius: 14
	color: Fl.raised
	border.width: 1
	border.color: Qt.rgba(1, 1, 1, 0.1)
	z: 60
	Row {
		id: toastRow
		anchors.centerIn: parent
		spacing: 12
		Text { id: toastText; anchors.verticalCenter: parent.verticalCenter; color: Fl.text; font.pixelSize: 13 }
		Text {
			visible: toast.action !== null
			anchors.verticalCenter: parent.verticalCenter
			text: toast.actionText
			color: "#ffb380"
			font.pixelSize: 13
			font.weight: Font.DemiBold
			MouseArea { anchors { fill: parent; margins: -8 } cursorShape: Qt.PointingHandCursor; onClicked: { if (toast.action) toast.action(); toast.opacity = 0; } }
		}
	}
	Timer { id: toastTimer; interval: 4500; onTriggered: toast.opacity = 0 }
}
