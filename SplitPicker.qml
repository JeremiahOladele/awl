import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick

// The split screen picker, for the app in front: comes up when its maximize button is held (awl's
// own apps) or with Super+Alt+F. Shows each split you have, drawn small with the app's place in it,
// and a new one; clicking one puts the app there. If the app is in a split already, it can leave it.
// Escape or a click outside closes it. Splits.qml has the state; hyprland.lua does the placing.
PanelWindow {
	id: root
	readonly property bool open: Splits.picking
	readonly property var current: open ? Splits.of(Splits.target) : null

	screen: Quickshell.screens.find(s => s.name === Splits.screen) ?? null
	visible: open || card.opacity > 0
	color: "transparent"
	anchors { top: true; bottom: true; left: true; right: true }
	exclusionMode: ExclusionMode.Ignore
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "awl-power" // blurred like the power cards
	WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

	Scaled {
		id: page
		Rectangle {
			anchors.fill: parent
			color: "#0a0814"
			opacity: root.open ? 0.35 : 0
			Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
		}
		MouseArea { anchors.fill: parent; onClicked: Splits.close() }

		FocusScope {
			id: keys
			anchors.fill: parent
			focus: root.open
			Keys.onEscapePressed: Splits.close()
		}

		Rectangle {
			id: card
			anchors.horizontalCenter: parent.horizontalCenter
			y: (parent.height - height) / 2 + (root.open ? 0 : 50)
			Behavior on y { NumberAnimation { duration: Theme.ms(280); easing.type: Easing.OutCubic } }
			opacity: root.open ? 1 : 0
			Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
			width: Math.min(parent.width - 60, Math.max(380, choices.implicitWidth + 48))
			height: body.height + 44
			radius: 28
			color: Qt.alpha(Theme.base, 0.94)
			border { width: 1; color: Qt.alpha(Theme.text, 0.18) }
			MouseArea { anchors.fill: parent } // clicks on the card don't close it

			Column {
				id: body
				anchors { left: parent.left; right: parent.right; top: parent.top; margins: 22 }
				spacing: 16

				Row {
					spacing: 12
					Rectangle {
						width: 40; height: 40; radius: 13
						color: Qt.alpha(Theme.text, 0.08)
						Icon { anchors.centerIn: parent; name: "split"; size: 20 }
					}
					Column {
						anchors.verticalCenter: parent.verticalCenter
						spacing: 2
						Text { text: "Split screen"; color: Theme.text; font { pixelSize: 17; weight: Font.DemiBold } }
						Text {
							text: root.current ? Splits.name(Splits.targetApp) + " is in a split. Move it, or take it out."
								: "Where should " + Splits.name(Splits.targetApp) + " go?"
							color: Theme.textDim
							font.pixelSize: 13
						}
					}
				}

				Flickable {
					width: parent.width
					height: choices.height
					contentWidth: choices.implicitWidth
					clip: contentWidth > width
					interactive: contentWidth > width
					boundsBehavior: Flickable.StopAtBounds
					Row {
						id: choices
						spacing: 12
						Repeater {
							model: ScriptModel { values: root.open ? Splits.list : [] }
							Choice {
								required property var modelData
								required property int index
								readonly property bool here: root.current?.id === modelData.id
								readonly property bool full: modelData.apps.length >= Splits.most
								label: "Split " + (index + 1)
								detail: here ? "It's in this one" : full ? "Full: four apps" : modelData.apps.map(a => Splits.name(a.class)).join(", ")
								apps: modelData.apps.map(a => a.class)
								adding: here || full ? "" : Splits.targetApp
								mine: here ? modelData.apps.findIndex(a => Splits.bare(a.address) === Splits.target) : -1
								enabled: !full || here
								onPicked: { if (here) { Splits.show(modelData.id); Splits.close(); } else Splits.join(modelData.id); }
							}
						}
						Choice {
							label: "New split"
							detail: "The other side waits for an app"
							apps: []
							adding: Splits.targetApp
							onPicked: Splits.join(0)
						}
					}
				}

				PillButton {
					visible: root.current !== null
					anchors.horizontalCenter: parent.horizontalCenter
					height: 34
					text: "Take it out of the split"
					icon: "close"
					onClicked: Splits.join(-1)
				}
			}
		}
	}

	// One split, drawn small: its apps in their places, and where this app would go
	component Choice: Rectangle {
		id: choice
		property string label
		property string detail
		property var apps: []
		property string adding: "" // this app, shown where it would go
		property int mine: -1 // or its place, if it is in this split
		signal picked
		readonly property var drawn: adding !== "" ? apps.concat([adding]) : apps
		width: 196
		height: 176
		radius: 20
		opacity: enabled ? 1 : 0.45
		color: Qt.alpha(Theme.text, hit.containsMouse && enabled ? 0.13 : 0.06)
		border { width: 1; color: Qt.alpha(Theme.text, hit.containsMouse && enabled ? 0.3 : 0.1) }
		Behavior on color { ColorAnimation { duration: Theme.ms(120) } }

		// the screen, small
		Rectangle {
			id: screenBox
			anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 14 }
			width: 168; height: 94; radius: 10
			color: Qt.alpha(Theme.text, 0.05)
			border { width: 1; color: Qt.alpha(Theme.text, 0.12) }
			Item {
				id: inside
				anchors { fill: parent; margins: 6 }
				readonly property var spots: Splits.places(Math.max(1, choice.drawn.length), width, height, 4)
				Repeater {
					model: choice.drawn.length
					Rectangle {
						id: spot
						required property int index
						readonly property rect r: inside.spots[index] ?? Qt.rect(0, 0, 0, 0)
						readonly property bool isNew: choice.adding !== "" && index === choice.drawn.length - 1
						readonly property bool isMine: index === choice.mine
						readonly property string image: Apps.iconOf(choice.drawn[index])
						x: r.x; y: r.y; width: r.width; height: r.height
						radius: 6
						color: isNew || isMine ? Qt.alpha(Theme.slider, 0.3) : Qt.alpha(Theme.text, 0.1)
						border { width: isNew || isMine ? 1.5 : 1; color: isNew || isMine ? Theme.slider : Qt.alpha(Theme.text, 0.16) }
						IconImage {
							anchors.centerIn: parent
							implicitSize: Math.min(22, Math.min(parent.width, parent.height) - 8)
							source: spot.image
							visible: spot.image !== ""
						}
						Text {
							visible: spot.image === ""
							anchors.centerIn: parent
							text: Splits.name(choice.drawn[spot.index]).slice(0, 1).toUpperCase()
							color: Theme.text
							font { pixelSize: 12; weight: Font.DemiBold }
						}
					}
				}
				// a new split: the side that waits
				Rectangle {
					visible: choice.drawn.length === 1
					readonly property real g: 4
					x: (inside.width - g) / 2 + g; y: 0
					width: inside.width - x; height: inside.height
					radius: 6
					color: "transparent"
					border { width: 1; color: Qt.alpha(Theme.text, 0.2) }
					Icon { anchors.centerIn: parent; name: "plus"; size: 14; color: Theme.textDim }
				}
			}
		}
		Column {
			anchors { left: parent.left; right: parent.right; top: screenBox.bottom; topMargin: 10; leftMargin: 14; rightMargin: 14 }
			spacing: 2
			Text { width: parent.width; elide: Text.ElideRight; text: choice.label; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
			Text { width: parent.width; elide: Text.ElideRight; text: choice.detail; color: Theme.textDim; font.pixelSize: 12 }
		}
		MouseArea {
			id: hit
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: choice.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
			onClicked: if (choice.enabled) choice.picked()
		}
	}
}
