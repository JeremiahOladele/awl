import Quickshell
import QtQuick

// Vertical clock. Each line rolls over on its own.
Column {
	id: root
	SystemClock { id: clock; precision: SystemClock.Minutes }
	readonly property var time: Qt.formatDateTime(clock.date, Settings.clock24 ? "HH mm" : "hh mm ap").split(" ")

	spacing: 8

	Roller {
		anchors.horizontalCenter: parent.horizontalCenter
		text: Qt.formatDateTime(clock.date, "ddd")
		font { pixelSize: 15; weight: Font.Medium }
	}
	Roller {
		anchors.horizontalCenter: parent.horizontalCenter
		text: Qt.formatDateTime(clock.date, "d")
		font { pixelSize: 22; weight: Font.Medium }
	}
	Rectangle {
		anchors.horizontalCenter: parent.horizontalCenter
		width: 36
		height: 1
		color: Theme.text
		opacity: 0.25
	}
	Column {
		anchors.horizontalCenter: parent.horizontalCenter
		spacing: -3
		Roller {
			anchors.horizontalCenter: parent.horizontalCenter
			text: root.time[0]
			font { pixelSize: 22; weight: Font.Medium }
		}
		Roller {
			anchors.horizontalCenter: parent.horizontalCenter
			text: root.time[1]
			font { pixelSize: 22; weight: Font.Medium }
		}
		Roller {
			visible: !Settings.clock24
			anchors.horizontalCenter: parent.horizontalCenter
			text: root.time[2] ?? ""
			font { pixelSize: 15; weight: Font.Medium }
		}
	}
}
