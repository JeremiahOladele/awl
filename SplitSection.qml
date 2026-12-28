import Quickshell
import Quickshell.Widgets
import QtQuick

// The dock's split screen pill: there while you have a split. Unfolded, each split is a small
// square of its apps' icons in their places; clicking one brings that split to the front, a
// right-click ends it (its apps go back to what they were). Splits.qml has the state.
Rectangle {
	id: root
	property bool open: true
	visible: Splits.list.length > 0
	width: parent.width
	height: visible ? width + (open ? list.height + 6 : 0) : 0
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
			name: "split"
			size: 19
			opacity: root.open || header.containsMouse ? 1 : 0.75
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

		Repeater {
			model: ScriptModel { values: Splits.list }
			Item {
				id: entry
				required property var modelData
				required property int index
				width: list.width
				height: width
				function tell(): void {
					Ui.showApp(entry, {
						title: "Split " + (index + 1),
						detail: modelData.apps.map(a => Splits.name(a.class)).join(", ") + " · right-click to end it",
						windows: []
					});
				}
				Component.onDestruction: Ui.hideApp(entry)

				Rectangle {
					anchors.centerIn: parent
					width: 30; height: 30; radius: 9
					scale: touch.pressed ? 0.92 : touch.containsMouse ? 1.12 : 1
					Behavior on scale { NumberAnimation { duration: Theme.ms(140); easing.type: Easing.OutCubic } }
					color: Qt.alpha(Theme.text, entry.modelData.shown ? 0.16 : 0.06)
					border { width: 1; color: Qt.alpha(Theme.text, entry.modelData.shown ? 0.45 : 0.18) }
					Item {
						id: tiles
						anchors { fill: parent; margins: 3 }
						readonly property var spots: Splits.places(Math.max(1, entry.modelData.apps.length), width, height, 2)
						Repeater {
							model: entry.modelData.apps
							Item {
								required property var modelData
								required property int index
								readonly property rect r: tiles.spots[index] ?? Qt.rect(0, 0, 0, 0)
								readonly property string image: Apps.iconOf(modelData.class)
								x: r.x; y: r.y; width: r.width; height: r.height
								IconImage {
									anchors.centerIn: parent
									implicitSize: Math.max(8, Math.min(14, Math.min(parent.width, parent.height)))
									source: parent.image
									visible: parent.image !== ""
								}
								Rectangle {
									visible: parent.image === ""
									anchors { fill: parent; margins: 1 }
									radius: 3
									color: Qt.alpha(Theme.text, 0.3)
								}
							}
						}
					}
				}
				MouseArea {
					id: touch
					anchors.fill: parent
					hoverEnabled: true
					acceptedButtons: Qt.LeftButton | Qt.RightButton
					cursorShape: Qt.PointingHandCursor
					onEntered: entry.tell()
					onExited: Ui.hideApp(entry)
					onClicked: e => {
						if (e.button === Qt.RightButton) Splits.end(entry.modelData.id);
						else Splits.show(entry.modelData.id);
					}
				}
			}
		}
	}
}
