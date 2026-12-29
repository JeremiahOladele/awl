import QtQuick

// The left border: taskbar for the whole shell. Apps at the top, clock and power at the bottom.
Item {
	id: root
	signal powerClicked
	signal systemAsked(string what) // the small system pill wants the side panel, at this
	// What the name plate beside the dock should say, with y in dock coordinates; or null
	readonly property var hint: system.hint ? Object.assign({}, system.hint, { y: bottom.y + system.y + system.hint.y })
		: duck.hint ? Object.assign({}, duck.hint, { y: bottom.y + duck.y + duck.height / 2 }) : null

	// Moving away from the dock folds pinned, favourites, recent and background apps a moment later.
	// Home and split screen stay open. `keep`: the pointer is on something of the dock's beside it
	// (the name plate), so it hasn't left.
	property bool keep: false
	HoverHandler { id: inside }
	Timer {
		interval: 1200
		running: !inside.hovered && !root.keep && !tray.menuShown
		onTriggered: { apps.fold(); tray.open = false; }
	}

	AppPill {
		id: apps
		anchors { top: parent.top; topMargin: 10; horizontalCenter: parent.horizontalCenter }
		maxHeight: bottom.y - 10 - 20
	}

	Column {
		id: bottom
		anchors { bottom: parent.bottom; bottomMargin: 14; horizontalCenter: parent.horizontalCenter }
		spacing: 14

		TrayPill {
			id: tray
			anchors.horizontalCenter: parent.horizontalCenter
			// Leaves the app pill room for its three icons.
			maxHeight: root.height - 14 - power.height - system.height - clock.height - (duck.visible ? duck.height + bottom.spacing : 0) - 3 * bottom.spacing - 20 - 144 - 10
		}

		DuckPill { id: duck; anchors.horizontalCenter: parent.horizontalCenter }

		DockClock { id: clock; anchors.horizontalCenter: parent.horizontalCenter }

		SystemPill { id: system; anchors.horizontalCenter: parent.horizontalCenter; onAsked: what => root.systemAsked(what) }

		Rectangle {
			id: power
			anchors.horizontalCenter: parent.horizontalCenter
			width: 40
			height: 40
			radius: 14
			color: Qt.alpha(Theme.power, press.pressed ? 0.24 : press.containsMouse ? 0.14 : 0)
			Behavior on color { ColorAnimation { duration: Theme.ms(120) } }

			Icon { anchors.centerIn: parent; name: "power"; size: 22; color: Theme.power; solid: true }
			MouseArea {
				id: press
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: root.powerClicked()
			}
		}
	}
}
