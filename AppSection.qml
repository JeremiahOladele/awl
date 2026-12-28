import Quickshell
import QtQuick

// One category pill: just its icon until clicked, then it unfolds to show its apps.
Rectangle {
	id: root
	required property string icon
	// App ids to show.
	property var apps: []
	property bool open: false
	property string selected: "" // app id to point out, as it has just opened
	// Where that app's icon is, in this section's own coordinates, or -1
	function place(appId: string): real {
		const at = apps.indexOf(appId);
		return at < 0 ? -1 : list.y + at * (width + list.spacing);
	}

	width: parent.width
	height: width + (open ? list.height + 6 : 0)
	radius: width / 2
	color: Qt.alpha(Theme.text, open ? 0.12 : header.containsMouse ? 0.14 : 0.06)
	clip: true

	Behavior on height { NumberAnimation { duration: Theme.ms(320); easing.type: Easing.OutCubic } }
	Behavior on color { ColorAnimation { duration: Theme.ms(150) } }

	Item {
		id: button
		width: parent.width
		height: width
		Icon {
			anchors.centerIn: parent
			name: root.icon
			size: 19
			solid: true
			opacity: root.open || header.containsMouse ? 1 : 0.75
			Behavior on opacity { NumberAnimation { duration: Theme.ms(150) } }
		}
		MouseArea {
			id: header
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: root.open = !root.open
		}
	}

	Column {
		id: list
		y: button.height
		width: parent.width
		spacing: 2
		enabled: root.open
		visible: opacity > 0
		opacity: root.open ? 1 : 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }

		move: Transition { NumberAnimation { property: "y"; duration: Theme.ms(220); easing.type: Easing.OutCubic } }

		Repeater {
			model: ScriptModel { values: root.apps }
			AppIcon {
				required property string modelData
				appId: modelData
				selected: root.selected === modelData
			}
		}

		Text {
			visible: root.apps.length === 0
			width: parent.width
			height: 24
			horizontalAlignment: Text.AlignHCenter
			verticalAlignment: Text.AlignVCenter
			text: "Empty"
			color: Theme.textDim
			font.pixelSize: 10
		}
	}
}
