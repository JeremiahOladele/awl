import Quickshell
import Quickshell.Wayland
import QtQuick

// The tour (Tutor.qml), on the first screen: a card beside what it's about, and a pulsing ring at
// the edge to go to. The ring lets the cursor through, so the edge under it still works.
Scope {
	id: root
	readonly property var step: Tutor.current
	readonly property real s: Theme.scale

	PanelWindow {
		id: card
		visible: Tutor.on
		screen: Quickshell.screens[0] ?? null
		color: "transparent"
		WlrLayershell.layer: WlrLayer.Overlay
		WlrLayershell.namespace: "awl-tutorial"
		WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
		exclusionMode: ExclusionMode.Ignore
		readonly property string where: root.step?.where ?? "c"
		anchors {
			left: where === "l" || where === "lb"
			right: where === "b"
			bottom: where === "t" || where === "lb"
		}
		margins {
			left: Math.round(440 * root.s)
			right: Math.round(70 * root.s)
			bottom: Math.round((where === "lb" ? 70 : 150) * root.s)
		}
		implicitWidth: Math.ceil(box.width * root.s)
		implicitHeight: Math.ceil(box.height * root.s)

		Item {
			width: box.width
			height: box.height
			scale: root.s
			transformOrigin: Item.TopLeft

			Rectangle {
				id: box
				width: 380
				height: inner.implicitHeight + 40
				radius: 24
				color: Theme.shade
				border { width: 1; color: Qt.alpha(Theme.text, 0.16) }
				Behavior on height { NumberAnimation { duration: Theme.ms(200); easing.type: Easing.OutCubic } }

				Column {
					id: inner
					x: 22; y: 20
					width: parent.width - 44
					spacing: 12
					Row {
						width: parent.width
						Text {
							width: parent.width - skip.width
							text: Tutor.step === 0 ? "Tour of awl" : "Step " + Tutor.step + " of " + (Tutor.steps.length - 2)
							color: Theme.textDim
							font.pixelSize: 12
						}
						Text {
							id: skip
							visible: Tutor.step < Tutor.steps.length - 1
							text: "Leave the tour"
							color: skipHit.containsMouse ? Theme.text : Theme.textDim
							font { pixelSize: 12; underline: skipHit.containsMouse }
							MouseArea { id: skipHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Tutor.stop() }
						}
					}
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						text: root.step?.title ?? ""
						color: Theme.text
						font { pixelSize: 20; weight: Font.DemiBold }
					}
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						text: root.step?.text ?? ""
						color: Theme.text
						font.pixelSize: 14
						lineHeight: 1.15
					}
					// a step you do: it says it saw it, then moves on
					Row {
						visible: Tutor.waits
						spacing: 8
						Rectangle {
							width: 10; height: 10; radius: 5
							anchors.verticalCenter: parent.verticalCenter
							color: Tutor.doneNow ? Theme.good : Theme.slider
							SequentialAnimation on opacity {
								running: Tutor.on && Tutor.waits && !Tutor.doneNow
								loops: Animation.Infinite
								NumberAnimation { to: 0.3; duration: 700 }
								NumberAnimation { to: 1; duration: 700 }
							}
						}
						Text {
							text: Tutor.doneNow ? "Done!" : "Waiting for you to do it…"
							color: Tutor.doneNow ? Theme.good : Theme.textDim
							font.pixelSize: 12
						}
					}
					Row {
						spacing: 8
						PillButton {
							visible: Tutor.step > 0 && Tutor.step < Tutor.steps.length - 1
							height: 34
							text: "Back"
							onClicked: Tutor.back()
						}
						PillButton {
							height: 34
							strong: !Tutor.waits
							icon: Tutor.step === Tutor.steps.length - 1 ? "check" : ""
							text: Tutor.waits ? "Skip this step" : (root.step?.next ?? "Next")
							onClicked: Tutor.next()
						}
					}
				}
			}
		}
	}

	PanelWindow {
		id: ring
		readonly property string spot: root.step?.spot ?? ""
		visible: Tutor.on && spot !== "" && !Tutor.doneNow
		screen: Quickshell.screens[0] ?? null
		color: "transparent"
		WlrLayershell.layer: WlrLayer.Overlay
		WlrLayershell.namespace: "awl-tutorial-ring"
		WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
		exclusionMode: ExclusionMode.Ignore
		mask: Region {} // the cursor goes through it, to the edge beneath
		anchors {
			top: spot === "t" || spot === "l"
			bottom: spot === "b" || spot === "lb"
			left: spot === "l" || spot === "lb"
			right: spot === "r"
		}
		margins {
			top: spot === "l" ? Math.round(60 * root.s) : 0
			bottom: spot === "lb" ? Math.round(110 * root.s) : 0
		}
		implicitWidth: Math.ceil(84 * root.s)
		implicitHeight: Math.ceil(84 * root.s)
		Repeater {
			model: 2
			Rectangle {
				required property int index
				anchors.centerIn: parent
				width: parent.width * 0.4
				height: width
				radius: width / 2
				color: "transparent"
				border { width: 3 * root.s; color: Theme.slider }
				SequentialAnimation on scale {
					running: ring.visible
					loops: Animation.Infinite
					PauseAnimation { duration: index * 600 }
					NumberAnimation { from: 0.6; to: 2.3; duration: 1200; easing.type: Easing.OutCubic }
				}
				SequentialAnimation on opacity {
					running: ring.visible
					loops: Animation.Infinite
					PauseAnimation { duration: index * 600 }
					NumberAnimation { from: 1; to: 0; duration: 1200; easing.type: Easing.OutCubic }
				}
			}
		}
	}
}
