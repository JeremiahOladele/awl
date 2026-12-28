import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes

// One screen of the lock screen (LockScreen.qml, Lock.qml). At rest: the wallpaper, softly blurred,
// and the time. A key or a click brings up the card with your name and the password field, and
// what you type goes straight into it. The desktop shows through only while it fades in and out
// (misc:session_lock_xray); once it is up, the dark layer under the picture covers all of it.
WlSessionLockSurface {
	id: root
	color: "transparent"

	// Light writing on the darkened picture, whatever the glass is set to
	readonly property color ink: "#f6f4fb"
	readonly property color inkDim: Qt.alpha(ink, 0.74)
	property bool ready: false
	readonly property bool shown: ready && Lock.locked && !Lock.leaving
	readonly property bool asking: Lock.asking
	Component.onCompleted: { ready = true; input.forceActiveFocus(); }

	SystemClock { id: clock; precision: SystemClock.Minutes }

	function submit(): void {
		if (!input.text) { Lock.poke(); return; }
		Lock.tryPassword(input.text);
	}
	Connections {
		target: Lock
		function onFailed() { input.text = ""; shake.restart(); }
		function onAskingChanged() { if (!Lock.asking) input.text = ""; input.forceActiveFocus(); }
	}

	Item {
		id: all
		anchors.fill: parent
		opacity: root.shown ? 1 : 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(Lock.leaving ? 380 : 320); easing.type: Easing.OutCubic } }

		// Under the picture: nothing behind the lock screen shows once it is up
		Rectangle { anchors.fill: parent; color: "#0c0b12" }
		Image {
			id: wall
			anchors.fill: parent
			source: Lock.picture ? "file://" + Lock.picture : ""
			sourceSize: Qt.size(root.width, root.height)
			fillMode: Image.PreserveAspectCrop
			asynchronous: true
			visible: false
		}
		MultiEffect {
			anchors.fill: parent
			source: wall
			visible: wall.status === Image.Ready
			autoPaddingEnabled: false
			blurEnabled: true
			blurMax: 64
			blur: root.asking ? 1 : 0.55
			Behavior on blur { NumberAnimation { duration: Theme.ms(450); easing.type: Easing.OutCubic } }
			// a touch bigger, so the soft edge of the blur stays off the screen
			scale: root.shown ? 1.06 : 1.12
			Behavior on scale { NumberAnimation { duration: Theme.ms(700); easing.type: Easing.OutCubic } }
		}
		Rectangle {
			anchors.fill: parent
			color: "#07060c"
			opacity: root.asking ? 0.42 : 0.2
			Behavior on opacity { NumberAnimation { duration: Theme.ms(450) } }
		}

		// Moving the mouse keeps the card up; a click brings it up
		MouseArea {
			anchors.fill: parent
			hoverEnabled: true
			onPositionChanged: if (root.asking) Lock.poke()
			onPressed: { Lock.poke(); input.forceActiveFocus(); }
		}

		Scaled {
			id: canvas

			// The time and the date: big in the middle at rest, small at the top over the card
			Column {
				id: time
				anchors.horizontalCenter: parent.horizontalCenter
				y: root.asking ? canvas.height * 0.08 : canvas.height * 0.37 - height / 2
				scale: root.asking ? 0.52 : 1
				transformOrigin: Item.Top
				spacing: 0
				Behavior on y { NumberAnimation { duration: Theme.ms(480); easing.type: Easing.OutCubic } }
				Behavior on scale { NumberAnimation { duration: Theme.ms(480); easing.type: Easing.OutCubic } }
				layer.enabled: true
				layer.effect: MultiEffect { shadowEnabled: true; shadowColor: "#000000"; shadowOpacity: 0.3; shadowBlur: 0.9; shadowVerticalOffset: 2 }
				Text {
					anchors.horizontalCenter: parent.horizontalCenter
					text: Qt.formatDateTime(clock.date, "dddd, d MMMM")
					color: root.inkDim
					font.pixelSize: 26
					font.weight: Font.Medium
				}
				Text {
					anchors.horizontalCenter: parent.horizontalCenter
					text: Qt.formatDateTime(clock.date, Settings.clock24 ? "H:mm" : "h:mm")
					color: root.ink
					font.pixelSize: 176
					font.weight: Font.DemiBold
					font.letterSpacing: -4
				}
			}

			// The card: who you are, and the password
			Rectangle {
				id: card
				anchors.horizontalCenter: parent.horizontalCenter
				y: canvas.height * 0.53 - height / 2 + (root.asking ? 0 : 48)
				width: 404
				height: inner.height + 60
				radius: 36
				color: Qt.alpha(root.ink, 0.08)
				border { width: 1; color: Qt.alpha(root.ink, 0.16) }
				opacity: root.asking ? 1 : 0
				Behavior on opacity { NumberAnimation { duration: Theme.ms(320); easing.type: Easing.OutCubic } }
				Behavior on y { NumberAnimation { duration: Theme.ms(480); easing.type: Easing.OutCubic } }

				Column {
					id: inner
					anchors.centerIn: parent
					width: parent.width - 60
					spacing: 14

					// Your picture (~/.face, or the one the system keeps), or your first letter
					Item {
						anchors.horizontalCenter: parent.horizontalCenter
						width: 108
						height: 108
						Rectangle {
							anchors.fill: parent
							radius: width / 2
							color: Theme.slider
							visible: face.status !== Image.Ready
							Text {
								anchors.centerIn: parent
								text: (Lock.name.charAt(0) || "?").toUpperCase()
								color: "#14161d"
								font.pixelSize: 46
								font.weight: Font.DemiBold
							}
						}
						ClippingRectangle {
							anchors.fill: parent
							radius: width / 2
							color: "transparent"
							visible: face.status === Image.Ready
							Image {
								id: face
								anchors.fill: parent
								source: Lock.face ? "file://" + Lock.face : ""
								sourceSize: Qt.size(216, 216)
								fillMode: Image.PreserveAspectCrop
								asynchronous: true
							}
						}
						Rectangle { anchors.fill: parent; radius: width / 2; color: "transparent"; border { width: 1; color: Qt.alpha(root.ink, 0.25) } }
					}
					Text {
						anchors.horizontalCenter: parent.horizontalCenter
						text: Lock.name
						color: root.ink
						font.pixelSize: 24
						font.weight: Font.DemiBold
					}

					Item { width: 1; height: 2 }

					// The password field
					Rectangle {
						id: field
						width: parent.width
						height: 54
						radius: height / 2
						color: Qt.alpha(root.ink, input.activeFocus ? 0.14 : 0.1)
						border { width: 1; color: Lock.error ? Qt.alpha(Theme.danger, 0.85) : Qt.alpha(root.ink, input.activeFocus ? 0.3 : 0.18) }
						Behavior on border.color { ColorAnimation { duration: Theme.ms(200) } }
						transform: Translate { id: nudge }

						TextInput {
							id: input
							anchors { left: parent.left; leftMargin: 24; right: go.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
							echoMode: TextInput.Password
							passwordCharacter: "●"
							passwordMaskDelay: 0
							color: root.ink
							selectionColor: Qt.alpha(root.ink, 0.3)
							font.pixelSize: 17
							font.letterSpacing: 3
							focus: true
							readOnly: Lock.checking || Lock.leaving
							clip: true
							onTextChanged: if (text) Lock.poke()
							onAccepted: root.submit()
							Keys.onPressed: event => {
								if (event.key === Qt.Key_CapsLock) capsLater.restart();
								// At rest, Space and Enter only bring up the card: they aren't typed or sent
								if (!Lock.asking && [Qt.Key_Space, Qt.Key_Return, Qt.Key_Enter].includes(event.key)) {
									Lock.poke();
									event.accepted = true;
									return;
								}
								if (event.key === Qt.Key_Escape) {
									text = "";
									Lock.asking = false;
									event.accepted = true;
									return;
								}
								Lock.poke();
							}
						}
						Text {
							anchors { left: input.left; verticalCenter: parent.verticalCenter }
							visible: !input.text
							text: Lock.checking ? "Checking…" : "Password"
							color: Qt.alpha(root.ink, 0.5)
							font.pixelSize: 16
						}
						// Unlock: an arrow, turning while it is checked
						Rectangle {
							id: go
							anchors { right: parent.right; rightMargin: 7; verticalCenter: parent.verticalCenter }
							width: 40
							height: 40
							radius: 20
							readonly property bool lit: input.text !== "" && !Lock.checking
							color: lit ? root.ink : Qt.alpha(root.ink, goPress.containsMouse ? 0.2 : 0.12)
							Behavior on color { ColorAnimation { duration: Theme.ms(160) } }
							Icon {
								anchors.centerIn: parent
								visible: !Lock.checking
								name: "right"
								size: 20
								stroke: 2.2
								color: go.lit ? "#15131f" : root.ink
							}
							Shape {
								anchors.centerIn: parent
								width: 20
								height: 20
								visible: Lock.checking
								preferredRendererType: Shape.CurveRenderer
								RotationAnimation on rotation { running: Lock.checking; loops: Animation.Infinite; from: 0; to: 360; duration: 900 }
								ShapePath {
									strokeColor: root.ink
									strokeWidth: 2.4
									fillColor: "transparent"
									capStyle: ShapePath.RoundCap
									PathAngleArc { centerX: 10; centerY: 10; radiusX: 8; radiusY: 8; startAngle: 0; sweepAngle: 270 }
								}
							}
							MouseArea {
								id: goPress
								anchors.fill: parent
								enabled: root.asking
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onClicked: root.submit()
							}
						}
					}

					// What happened, or what can be done
					Row {
						id: status
						anchors.horizontalCenter: parent.horizontalCenter
						spacing: 7
						readonly property bool finger: !Lock.error && !Lock.note && !Lock.caps && (Lock.fingerReady || Lock.fingerMissed)
						readonly property string words: Lock.error ? Lock.error + (Lock.note ? ". " + Lock.note : "")
							: Lock.note ? Lock.note
							: Lock.caps ? "Caps Lock is on"
							: Lock.fingerMissed ? "That finger wasn't recognized"
							: Lock.fingerReady ? "Or touch the fingerprint reader"
							: ""
						height: Math.max(20, says.implicitHeight)
						Icon {
							visible: status.finger || Lock.caps && !Lock.error && !Lock.note
							anchors.verticalCenter: parent.verticalCenter
							name: status.finger ? "finger" : "up"
							size: 17
							color: Lock.fingerMissed ? Theme.danger : root.inkDim
						}
						Text {
							id: says
							anchors.verticalCenter: parent.verticalCenter
							width: Math.min(implicitWidth, inner.width)
							text: status.words
							wrapMode: Text.Wrap
							horizontalAlignment: Text.AlignHCenter
							color: Lock.error || Lock.fingerMissed ? "#ffb3bd" : root.inkDim
							font.pixelSize: 14
						}
					}
				}
			}
			SequentialAnimation {
				id: shake
				NumberAnimation { target: nudge; property: "x"; to: -14; duration: 55; easing.type: Easing.OutQuad }
				NumberAnimation { target: nudge; property: "x"; to: 12; duration: 80; easing.type: Easing.InOutQuad }
				NumberAnimation { target: nudge; property: "x"; to: -8; duration: 70; easing.type: Easing.InOutQuad }
				NumberAnimation { target: nudge; property: "x"; to: 5; duration: 60; easing.type: Easing.InOutQuad }
				NumberAnimation { target: nudge; property: "x"; to: 0; duration: 50; easing.type: Easing.OutQuad }
			}
			Timer { id: capsLater; interval: 150; onTriggered: Lock.checkCaps() }

			// At rest: how to unlock
			Row {
				anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 44 }
				spacing: 10
				opacity: root.asking ? 0 : 0.9
				Behavior on opacity { NumberAnimation { duration: Theme.ms(250) } }
				Icon { anchors.verticalCenter: parent.verticalCenter; name: Lock.fingerReady ? "finger" : "lock"; size: 19; color: root.ink }
				Text {
					anchors.verticalCenter: parent.verticalCenter
					text: (Lock.fingerReady ? "Touch the fingerprint reader, or type to unlock" : "Type or click to unlock") + (Settings.lockKey ? ", or plug in your key drive" : "")
					color: root.ink
					font.pixelSize: 16
				}
			}

			// What's playing, with its buttons
			Rectangle {
				id: media
				readonly property var p: Settings.lockMedia ? Media.current : null
				visible: !!p && !!p.trackTitle
				anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: root.asking ? 40 : 92 }
				Behavior on anchors.bottomMargin { NumberAnimation { duration: Theme.ms(420); easing.type: Easing.OutCubic } }
				width: 400
				height: 76
				radius: 26
				color: Qt.alpha(root.ink, 0.08)
				border { width: 1; color: Qt.alpha(root.ink, 0.14) }
				Row {
					anchors { fill: parent; margins: 12 }
					spacing: 12
					ClippingRectangle {
						width: 52
						height: 52
						radius: 14
						color: Qt.alpha(root.ink, 0.1)
						Icon { anchors.centerIn: parent; visible: art.status !== Image.Ready; name: "music"; size: 24; color: root.inkDim }
						Image {
							id: art
							anchors.fill: parent
							source: media.p?.trackArtUrl ?? ""
							sourceSize: Qt.size(104, 104)
							fillMode: Image.PreserveAspectCrop
							asynchronous: true
						}
					}
					Column {
						anchors.verticalCenter: parent.verticalCenter
						width: parent.width - 52 - buttons.width - 24
						spacing: 2
						Text { width: parent.width; text: media.p?.trackTitle ?? ""; elide: Text.ElideRight; color: root.ink; font.pixelSize: 15; font.weight: Font.DemiBold }
						Text { width: parent.width; text: media.p?.trackArtist ?? ""; elide: Text.ElideRight; color: root.inkDim; font.pixelSize: 13 }
					}
					Row {
						id: buttons
						anchors.verticalCenter: parent.verticalCenter
						spacing: 2
						Repeater {
							model: ["prev", "play", "next"]
							Rectangle {
								id: mediaButton
								required property string modelData
								width: 38
								height: 38
								radius: 19
								color: Qt.alpha(root.ink, mediaPress.containsMouse ? 0.14 : 0)
								Icon {
									anchors.centerIn: parent
									name: mediaButton.modelData === "play" ? (media.p?.isPlaying ? "pause" : "play") : mediaButton.modelData
									size: 20
									color: root.ink
									fill: name === "pause" ? "transparent" : root.ink
								}
								MouseArea {
									id: mediaPress
									anchors.fill: parent
									hoverEnabled: true
									onClicked: {
										const p = media.p;
										if (!p) return;
										if (mediaButton.modelData === "prev") p.previous();
										else if (mediaButton.modelData === "next") p.next();
										else p.togglePlaying();
									}
								}
							}
						}
					}
				}
			}

			// The battery, bottom left
			Row {
				visible: !!SystemState.battery
				anchors { left: parent.left; bottom: parent.bottom; margins: 34 }
				spacing: 7
				Icon { anchors.verticalCenter: parent.verticalCenter; name: SystemState.battery?.kind === "charging" ? "bolt" : "battery"; size: 19; color: root.ink }
				Text { anchors.verticalCenter: parent.verticalCenter; text: SystemState.battery?.title ?? ""; color: root.ink; font.pixelSize: 15; font.weight: Font.Medium }
			}

			// Sleep, restart and shut down, bottom right: held down, like the power menu
			Column {
				anchors { right: parent.right; bottom: parent.bottom; margins: 30 }
				spacing: 8
				opacity: root.asking ? 1 : 0
				visible: opacity > 0
				Behavior on opacity { NumberAnimation { duration: Theme.ms(250) } }
				Text {
					anchors.right: parent.right
					text: powerRow.tip
					color: root.inkDim
					font.pixelSize: 13
				}
				Row {
					id: powerRow
					property string tip: ""
					spacing: 12
					Repeater {
						model: [
							{ id: "sleep", icon: "sleep", tip: "Hold to sleep" },
							{ id: "restart", icon: "restart", tip: "Hold to restart" },
							{ id: "off", icon: "power", tip: "Hold to shut down" }
						]
						Item {
							id: powerButton
							required property var modelData
							property real hold: 0
							width: 48
							height: 48
							Rectangle {
								anchors.fill: parent
								radius: width / 2
								color: Qt.alpha(root.ink, powerPress.containsMouse ? 0.18 : 0.1)
								border { width: 1; color: Qt.alpha(root.ink, 0.16) }
							}
							Shape {
								anchors.fill: parent
								visible: powerButton.hold > 0
								preferredRendererType: Shape.CurveRenderer
								ShapePath {
									strokeColor: root.ink
									strokeWidth: 2.5
									fillColor: "transparent"
									capStyle: ShapePath.RoundCap
									PathAngleArc { centerX: 24; centerY: 24; radiusX: 22.5; radiusY: 22.5; startAngle: -90; sweepAngle: 360 * powerButton.hold }
								}
							}
							Icon { anchors.centerIn: parent; name: powerButton.modelData.icon; size: 21; color: root.ink }
							NumberAnimation {
								id: holding
								target: powerButton
								property: "hold"
								to: 1
								duration: Theme.holdTime
								onFinished: if (powerButton.hold >= 0.999) { powerButton.hold = 0; Lock.power(powerButton.modelData.id); }
							}
							NumberAnimation { id: letGo; target: powerButton; property: "hold"; to: 0; duration: Theme.ms(200) }
							MouseArea {
								id: powerPress
								anchors.fill: parent
								hoverEnabled: true
								onContainsMouseChanged: powerRow.tip = containsMouse ? powerButton.modelData.tip : ""
								onPressed: { Lock.poke(); letGo.stop(); holding.restart(); }
								onReleased: { holding.stop(); letGo.restart(); }
								onCanceled: { holding.stop(); letGo.restart(); }
							}
						}
					}
				}
			}
		}
	}
}
