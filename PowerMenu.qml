import Quickshell
import Quickshell.Wayland
import QtQuick

// Power cards that slide up into the middle of the screen. Hold one to run it.
PanelWindow {
	id: root
	property bool open: false
	property real holdTime: Theme.holdTime

	readonly property var actions: [
		{ name: "Lock", icon: "lock", command: ["lock"] },
		{ name: "Sleep", icon: "sleep", command: ["sleep"] }, // locks first (Lock.sleep)
		{ name: "Restart", icon: "restart", command: ["systemctl", "reboot"] },
		{ name: "Shut down", icon: "power", command: ["systemctl", "poweroff"] },
		{ name: "Log out", icon: "logout", command: ["sh", "-c", "command -v hyprshutdown >/dev/null 2>&1 && hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'"] }
	]

	function run(command: var): void {
		open = false;
		if (command[0] === "lock") Lock.lock();
		else if (command[0] === "sleep") Lock.sleep();
		else Quickshell.execDetached(command);
	}

	visible: open || leave.running
	onOpenChanged: if (!open) leave.restart()
	// Keeps the window up while the cards slide back down.
	Timer { id: leave; interval: Theme.ms(380) }

	color: "transparent"
	anchors { top: true; bottom: true; left: true; right: true }
	exclusionMode: ExclusionMode.Ignore
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "awl-power"
	WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

	Rectangle {
		anchors.fill: parent
		color: "#0a0814"
		opacity: root.open ? 0.45 : 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(260) } }
		focus: true
		Keys.onEscapePressed: root.open = false
	}
	MouseArea {
		anchors.fill: parent
		onClicked: root.open = false
	}

	Scaled {
		id: canvas
		Glass {
			anchors.fill: parent
			goo: 14
			rounding: 28
			boxes: Array.from(cards.children, c => c.glass).filter(g => g)
		}

		Row {
			id: cards
			anchors.centerIn: parent
			spacing: 22
			Repeater {
				model: root.actions
				Item {
					id: card
					required property var modelData
					required property int index
					property real hold: 0
					property real drop: 1 // 1 = below the screen, 0 = in place
					readonly property real shrink: 4 * hold
					readonly property rect glass: Qt.rect(cards.x + x + shrink, cards.y + body.y + shrink, width - shrink * 2, height - shrink * 2)

					width: 168
					height: 212

					states: State {
						when: root.open && root.backingWindowVisible
						PropertyChanges { card.drop: 0 }
					}
					transitions: [
						Transition {
							to: ""
							NumberAnimation { property: "drop"; duration: Theme.ms(300); easing.type: Easing.InCubic }
						},
						Transition {
							from: ""
							SequentialAnimation {
								PauseAnimation { duration: Theme.ms(card.index * 60) }
								NumberAnimation { property: "drop"; duration: Theme.ms(560); easing.type: Easing.OutBack; easing.overshoot: 0.9 }
							}
						}
					]

					Item {
						id: body
						width: parent.width
						height: parent.height
						y: card.drop * (canvas.height / 2 + height)
						scale: 1 - card.hold * 0.04

						Column {
							anchors.centerIn: parent
							spacing: 14

							Item {
								anchors.horizontalCenter: parent.horizontalCenter
								width: 92
								height: 92
								Rectangle {
									anchors.fill: parent
									anchors.margins: 3
									radius: width / 2
									color: Qt.alpha(Theme.text, touch.containsMouse ? 0.14 : 0.06)
									Behavior on color { ColorAnimation { duration: Theme.ms(150) } }
								}
								Ring { anchors.fill: parent; value: card.hold; color: Theme.power }
								Icon { anchors.centerIn: parent; name: card.modelData.icon; size: 36; color: Theme.power }
							}
							Text {
								anchors.horizontalCenter: parent.horizontalCenter
								text: card.modelData.name
								color: Theme.text
								font { pixelSize: 17; weight: Font.DemiBold }
							}
							Text {
								anchors.horizontalCenter: parent.horizontalCenter
								text: touch.holding ? "Keep holding" : "Hold"
								color: Theme.textDim
								font.pixelSize: 13
							}
						}

						MouseArea {
							id: touch
							// Letting go or sliding off the card cancels.
							readonly property bool holding: pressed && containsMouse && root.open
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onHoldingChanged: {
								fill.stop();
								drain.stop();
								(holding ? fill : drain).start();
							}
						}
						NumberAnimation {
							id: fill
							target: card
							property: "hold"
							from: 0
							to: 1
							duration: root.holdTime
							onFinished: root.run(card.modelData.command)
						}
						NumberAnimation {
							id: drain
							target: card
							property: "hold"
							to: 0
							duration: Theme.ms(200)
							easing.type: Easing.OutCubic
						}
					}
				}
			}
		}
	}
}
