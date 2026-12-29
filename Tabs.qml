import QtQuick

// Row of tabs with a line underneath that slides to the current one. `tabs` is a list of { name, icon }.
Item {
	id: root
	property var tabs: []
	property int current: 0
	property bool shown: true // draws the line in
	function button(i: int): Item { return buttons.itemAt(i); } // the tour points at one
	readonly property real tabW: Math.min(120, Math.max(60, width / Math.max(1, tabs.length))) // narrower when they wouldn't fit
	implicitHeight: 57

	Row {
		id: bar
		anchors.horizontalCenter: parent.horizontalCenter
		y: 2
		Repeater {
			id: buttons
			model: root.tabs
			Item {
				id: button
				required property var modelData
				required property int index
				readonly property bool current: index === root.current
				width: root.tabW
				height: 54
				Rectangle {
					anchors { fill: parent; bottomMargin: 4 }
					radius: 14
					color: Qt.alpha(Theme.text, press.containsMouse ? 0.08 : 0)
					Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
				}
				Column {
					anchors.centerIn: parent
					spacing: 3
					opacity: button.current ? 1 : 0.65
					Icon { anchors.horizontalCenter: parent.horizontalCenter; name: button.modelData.icon; size: 20 }
					Text {
						text: button.modelData.name
						color: Theme.text
						font { pixelSize: 13; weight: button.current ? Font.DemiBold : Font.Normal }
					}
				}
				MouseArea {
					id: press
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: root.current = button.index
				}
			}
		}
	}
	Rectangle {
		id: line
		anchors { left: parent.left; right: parent.right; leftMargin: 18; rightMargin: 18; top: bar.bottom }
		height: 1
		color: Qt.alpha(Theme.text, 0.14)
	}
	Rectangle { // under the current tab
		y: line.y - 2
		x: bar.x + root.current * root.tabW + (root.tabW - width) / 2
		width: root.shown ? 84 : 0
		height: 3
		radius: 1.5
		color: Theme.text
		Behavior on x { NumberAnimation { duration: Theme.ms(260); easing.type: Easing.OutCubic } }
		Behavior on width { NumberAnimation { duration: Theme.ms(600); easing.type: Easing.OutCubic } }
	}
}
