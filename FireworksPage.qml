import Quickshell.Widgets
import QtQuick

// The side panel's page around New Year (Party.qml), in place of the net: a night sky. Click anywhere
// and a firework goes up to there. Used in PanelPlay.qml.
ClippingRectangle {
	id: root
	property bool active: true // on screen
	signal games()
	radius: 18
	color: "transparent"

	NightSky { anchors.fill: parent }
	Repeater { // stars
		model: 46
		Rectangle {
			required property int index
			readonly property real a: (index * 0.61803) % 1
			readonly property real b: (index * 0.75488) % 1
			x: a * root.width; y: b * b * root.height * 0.75
			width: 1 + index % 3 * 0.6; height: width; radius: width / 2
			color: "white"
			opacity: 0.25 + 0.5 * ((index * 0.3819) % 1)
		}
	}
	Fireworks {
		id: sky
		anchors.fill: parent
		unit: 0.72
	}
	MouseArea {
		anchors.fill: parent
		cursorShape: Qt.PointingHandCursor
		onPressed: mouse => sky.launch(mouse.x, Math.min(mouse.y, height * 0.85))
	}
	Column {
		anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: parent.height * 0.34 }
		spacing: 2
		FestiveText {
			anchors.horizontalCenter: parent.horizontalCenter
			text: Party.eve ? "Almost" : "Happy New Year"
			size: 38
			moving: root.active
		}
		FestiveText {
			anchors.horizontalCenter: parent.horizontalCenter
			text: Party.year
			size: 64
			moving: root.active
		}
		Text {
			anchors.horizontalCenter: parent.horizontalCenter
			text: "Click to send up a firework"
			color: "white"
			font.pixelSize: 13
			opacity: sky.launched > 2 ? 0 : 0.8 // you know by now
			Behavior on opacity { NumberAnimation { duration: 500 } }
		}
	}
	Rectangle {
		anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 18 }
		width: label.width + 44; height: 34; radius: 17
		color: Qt.rgba(1, 1, 1, hit.containsMouse ? 0.3 : 0.18)
		Row {
			id: label
			anchors.centerIn: parent
			spacing: 8
			Icon { anchors.verticalCenter: parent.verticalCenter; name: "gamepad"; size: 15; color: "white" }
			Text { anchors.verticalCenter: parent.verticalCenter; text: "Games"; color: "white"; font.pixelSize: 13 }
		}
		MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.games() }
	}
}
