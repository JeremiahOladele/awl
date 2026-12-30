import Quickshell
import Quickshell.Wayland
import QtQuick

// The fireworks and the greeting on one screen (NewYear.qml says when), over a night sky the desktop
// shows through a little. It all fades out by itself after `lasts`.
PanelWindow {
	id: root
	property int year: 0
	property int lasts: 14500 // ms, before it fades
	anchors { top: true; bottom: true; left: true; right: true }
	exclusionMode: ExclusionMode.Ignore
	color: "transparent"
	mask: Region {} // everything goes through to what's below
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "awl-newyear"
	WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

	Item {
		id: all
		anchors.fill: parent
		opacity: 0
		SequentialAnimation on opacity {
			NumberAnimation { to: 1; duration: 500; easing.type: Easing.OutCubic }
			PauseAnimation { duration: root.lasts - 500 }
			NumberAnimation { to: 0; duration: 1300; easing.type: Easing.InOutQuad }
		}
		readonly property real unit: Math.min(width, height) / 720 // what it was drawn for

		NightSky { anchors.fill: parent; opacity: 0.84 }
		Fireworks { id: sky; anchors.fill: parent; unit: all.unit }
		Timer {
			interval: 340
			repeat: true
			triggeredOnStart: true
			running: root.visible && all.width > 100 && sky.launched * interval < root.lasts - 1500
			onTriggered: sky.surprise()
		}

		Column {
			id: words
			anchors.centerIn: parent
			anchors.verticalCenterOffset: 40 * all.unit
			spacing: -14 * all.unit
			FestiveText { anchors.horizontalCenter: parent.horizontalCenter; text: "Happy New Year"; size: 92 * all.unit; wait: 350 }
			FestiveText { anchors.horizontalCenter: parent.horizontalCenter; text: root.year; size: 150 * all.unit; wait: 1000 }
			NumberAnimation on scale { from: 1; to: 1.06; duration: root.lasts; easing.type: Easing.InOutSine }
		}
	}
}
