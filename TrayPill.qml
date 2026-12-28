import Quickshell.Services.SystemTray
import QtQuick

// Background apps (the system tray). An arrow until clicked, then it grows upwards.
Rectangle {
	id: root
	property bool open: false
	property real maxHeight: 300
	// one of its apps' menus is out (the dock doesn't fold it away then)
	readonly property bool menuShown: { for (let i = 0; i < icons.count; i++) if (icons.itemAt(i)?.menuOpen) return true; return false; }
	readonly property real listHeight: open ? Math.min(list.height, maxHeight - arrow.height - 8) : 0

	width: 40
	height: arrow.height + (open ? listHeight + 8 : 0)
	radius: Math.min(width, height) / 2
	color: Qt.alpha(Theme.text, open ? 0.07 : touch.containsMouse ? 0.14 : 0)
	border { width: 1; color: Qt.alpha(Theme.text, open ? 0.10 : 0) }

	Behavior on height { NumberAnimation { duration: Theme.ms(320); easing.type: Easing.OutCubic } }
	Behavior on color { ColorAnimation { duration: Theme.ms(150) } }

	Flickable {
		id: view
		anchors { left: parent.left; right: parent.right; top: parent.top; bottom: arrow.top; margins: 3; topMargin: 5; bottomMargin: 0 }
		contentHeight: list.height
		clip: true
		interactive: contentHeight > height + 1
		boundsBehavior: Flickable.StopAtBounds
		enabled: root.open
		visible: opacity > 0
		opacity: root.open ? 1 : 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }

		Column {
			id: list
			width: parent.width
			spacing: 2
			Repeater {
				id: icons
				model: SystemTray.items
				TrayIcon {}
			}
			Text {
				visible: SystemTray.items.values.length === 0
				width: parent.width
				height: 28
				horizontalAlignment: Text.AlignHCenter
				verticalAlignment: Text.AlignVCenter
				text: "Empty"
				color: Theme.textDim
				font.pixelSize: 10
			}
		}
	}

	Item {
		id: arrow
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
		height: 28
		Icon {
			anchors.centerIn: parent
			name: "up"
			size: 18
			rotation: root.open ? 180 : 0
			Behavior on rotation { NumberAnimation { duration: Theme.ms(320); easing.type: Easing.OutCubic } }
		}
		MouseArea {
			id: touch
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: root.open = !root.open
		}
	}
}
