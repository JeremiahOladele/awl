import QtQuick

// Asks for a password or a finger when a command needs to verify it's you.
// What is typed goes straight to the command: it is never shown, logged or kept.
Item {
	id: root
	property bool open: false
	property bool finger: false
	property string program: ""
	property string prompt: ""
	property string note: ""
	signal answered(secret: string)
	signal cancelled

	property real rise: open ? 1 : 0
	Behavior on rise { NumberAnimation { duration: Theme.ms(320); easing.type: Easing.OutCubic } }
	visible: rise > 0

	onOpenChanged: refocus()
	onFingerChanged: refocus()
	function refocus(): void {
		secret.clear();
		if (!open) return;
		if (finger) card.forceActiveFocus();
		else secret.forceActiveFocus();
	}

	Rectangle {
		anchors.fill: parent
		radius: Theme.rounding
		color: "#0a0814"
		opacity: 0.5 * root.rise
	}
	MouseArea { anchors.fill: parent; hoverEnabled: true }

	Rectangle {
		id: card
		anchors.horizontalCenter: parent.horizontalCenter
		y: (parent.height - height) / 2 + (1 - root.rise) * 80
		opacity: root.rise
		width: Math.min(380, parent.width - 40)
		height: body.height + 48
		radius: 28
		color: Qt.alpha(Theme.base, 0.96)
		border { width: 1; color: Qt.alpha(Theme.text, 0.2) }
		Keys.onPressed: e => {
			if (e.key === Qt.Key_Escape || (e.key === Qt.Key_C && e.modifiers & Qt.ControlModifier)) root.cancelled();
		}

		Column {
			id: body
			anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 24 }
			spacing: 14

			Rectangle {
				anchors.horizontalCenter: parent.horizontalCenter
				width: 72
				height: 72
				radius: 36
				color: Qt.alpha(Theme.text, 0.08)
				Icon {
					anchors.centerIn: parent
					name: root.finger ? "finger" : "lock"
					size: 34
					SequentialAnimation on opacity {
						running: root.finger && root.open
						loops: Animation.Infinite
						alwaysRunToEnd: true
						NumberAnimation { to: 0.35; duration: Theme.ms(800); easing.type: Easing.InOutSine }
						NumberAnimation { to: 1; duration: Theme.ms(800); easing.type: Easing.InOutSine }
					}
				}
			}
			Text {
				width: parent.width
				horizontalAlignment: Text.AlignHCenter
				text: root.finger ? "Touch the fingerprint reader" : "Verify it's you"
				color: Theme.text
				font { pixelSize: 18; weight: Font.DemiBold }
			}
			Text {
				width: parent.width
				horizontalAlignment: Text.AlignHCenter
				wrapMode: Text.Wrap
				textFormat: Text.PlainText
				text: (root.program ? root.program + " is asking: " : "") + root.prompt
				color: Theme.textDim
				font.pixelSize: 13
			}
			Text {
				width: parent.width
				visible: !root.finger && /sorry|incorrect|fail|wrong|denied|try again|no match/i.test(root.note)
				horizontalAlignment: Text.AlignHCenter
				wrapMode: Text.Wrap
				textFormat: Text.PlainText
				text: root.note
				color: Theme.danger
				font.pixelSize: 13
			}
			Rectangle {
				visible: !root.finger
				width: parent.width
				height: 42
				radius: 21
				color: Qt.alpha(Theme.text, 0.09)
				border { width: 1; color: Qt.alpha(Theme.text, secret.activeFocus ? 0.35 : 0.14) }
				TextInput {
					id: secret
					anchors { fill: parent; leftMargin: 18; rightMargin: 18 }
					verticalAlignment: TextInput.AlignVCenter
					echoMode: TextInput.Password
					inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
					color: Theme.text
					font.pixelSize: 16
					clip: true
					onAccepted: root.send()
					Keys.forwardTo: [card]
				}
			}
			Row {
				anchors.horizontalCenter: parent.horizontalCenter
				spacing: 10
				component Choice: Rectangle {
					id: choice
					property alias text: caption.text
					property bool strong: false
					signal clicked
					width: 120
					height: 38
					radius: 19
					color: Qt.alpha(Theme.text, (strong ? 0.2 : 0.08) + (tap.containsMouse ? 0.08 : 0))
					Text { id: caption; anchors.centerIn: parent; color: Theme.text; font.pixelSize: 14 }
					MouseArea { id: tap; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: choice.clicked() }
				}
				// Cancelling sudo's fingerprint check makes it ask for the password instead.
				Choice { text: root.finger && root.program === "sudo" ? "Use password" : "Cancel"; onClicked: root.cancelled() }
				Choice { text: "Continue"; strong: true; visible: !root.finger; onClicked: root.send() }
			}
		}
	}

	function send(): void {
		const value = secret.text;
		secret.clear();
		answered(value);
	}
}
