import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Pam
import QtQuick

// The shell's own card for Accounts (Accounts.qml): "Modrinth wants to sign you in with Microsoft".
// Drawn by awl over everything, so no app can fake it. A finger on the reader says yes (pam/awl-finger);
// "Use my password" asks for your login password instead (the system's own login check). What you
// type goes to PAM once and is forgotten. Don't allow, Escape, or a minute and a half says no.
PanelWindow {
	id: root
	readonly property var ask: Accounts.current
	readonly property bool asking: ask !== null
	property bool byPassword: false
	property bool fingerFailed: false
	property string note: ""
	property string typed: ""

	visible: asking || card.rise > 0
	color: "transparent"
	anchors { top: true; bottom: true; left: true; right: true }
	exclusionMode: ExclusionMode.Ignore
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "awl-power" // blurred like the power cards
	WlrLayershell.keyboardFocus: asking ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

	// A new question: start over, listening for a finger
	onAskChanged: {
		finger.abort();
		pass.abort();
		byPassword = false;
		fingerFailed = false;
		note = "";
		secret.clear();
		if (ask !== null) {
			card.shown = ask;
			card.forceActiveFocus(); // not `asking`: it may not have caught up yet
			// no reader, or no finger added (Finger.qml): the password at once
			if (Finger.known && !Finger.ready) { Finger.look(); usePassword(); }
			else fingerSoon.restart();
		}
	}
	Timer { id: fingerSoon; interval: 250; onTriggered: if (root.asking && !root.byPassword) finger.start() }
	function allow(): void { if (asking) Accounts.answer(ask.req, true); }
	function deny(): void { if (asking) Accounts.answer(ask.req, false); }
	function usePassword(): void {
		finger.abort();
		byPassword = true;
		note = "";
		secret.forceActiveFocus();
	}
	function send(): void {
		if (!secret.text || pass.active) return;
		typed = secret.text;
		secret.clear();
		pass.start();
	}

	PamContext {
		id: finger
		configDirectory: Quickshell.shellPath("pam")
		config: "awl-finger"
		onPamMessage: { if (responseRequired) respond(""); }
		onCompleted: result => {
			if (result === PamResult.Success) { root.allow(); return; }
			if (!root.asking || root.byPassword) return;
			// No reader, no finger added, or the 30 s it listens ran out: listen again, once, then the password
			if (!root.fingerFailed) { root.fingerFailed = true; fingerSoon.restart(); }
			else root.usePassword();
		}
	}
	PamContext {
		id: pass
		config: "login" // the system's own login rules (see Lock.qml for why not a file in awl's pam folder)
		onPamMessage: {
			if (responseRequired) { respond(root.typed); root.typed = ""; return; }
		}
		onCompleted: result => {
			root.typed = "";
			if (result === PamResult.Success) root.allow();
			else { root.note = "That isn't your password. Try again."; secret.forceActiveFocus(); }
		}
	}

	Scaled {
		Rectangle {
			anchors.fill: parent
			color: "#0a0814"
			opacity: 0.5 * card.rise
		}
		MouseArea { anchors.fill: parent; hoverEnabled: true }

		Rectangle {
			id: card
			property real rise: root.asking ? 1 : 0
			Behavior on rise { NumberAnimation { duration: Theme.ms(320); easing.type: Easing.OutCubic } }
			property var shown: null // keeps its words while it goes away
			anchors.horizontalCenter: parent.horizontalCenter
			y: (parent.height - height) / 2 + (1 - rise) * 80
			opacity: rise
			width: Math.min(400, parent.width - 40)
			height: body.height + 48
			radius: 28
			color: Qt.alpha(Theme.base, 0.97)
			border { width: 1; color: Qt.alpha(Theme.text, 0.2) }
			Keys.onPressed: e => { if (e.key === Qt.Key_Escape) root.deny(); }

			Column {
				id: body
				anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 24 }
				spacing: 14

				// The service's mark, with the finger on it while it listens
				Item {
					anchors.horizontalCenter: parent.horizontalCenter
					width: 72; height: 72
					Rectangle {
						anchors.fill: parent
						radius: 36
						color: Qt.alpha(card.shown?.color ?? Theme.text, 0.18)
						border { width: 1; color: Qt.alpha(card.shown?.color ?? Theme.text, 0.5) }
						Text {
							anchors.centerIn: parent
							text: card.shown?.letter ?? ""
							color: card.shown?.color ?? Theme.text
							font { pixelSize: 30; weight: Font.Bold }
						}
					}
					Rectangle {
						anchors { right: parent.right; bottom: parent.bottom; margins: -4 }
						width: 30; height: 30; radius: 15
						color: Theme.base
						border { width: 1; color: Qt.alpha(Theme.text, 0.25) }
						Icon {
							anchors.centerIn: parent
							name: root.byPassword ? "lock" : "finger"
							size: 18
							SequentialAnimation on opacity {
								running: root.asking && !root.byPassword
								loops: Animation.Infinite
								alwaysRunToEnd: true
								NumberAnimation { to: 0.35; duration: Theme.ms(800); easing.type: Easing.InOutSine }
								NumberAnimation { to: 1; duration: Theme.ms(800); easing.type: Easing.InOutSine }
							}
						}
					}
				}
				Text {
					width: parent.width
					horizontalAlignment: Text.AlignHCenter
					wrapMode: Text.Wrap
					textFormat: Text.PlainText
					text: card.shown?.kind === "device" ? `Link a device to ${card.shown?.name ?? ""}?` : `Sign in with ${card.shown?.name ?? ""}?`
					color: Theme.text
					font { pixelSize: 18; weight: Font.DemiBold }
				}
				Text {
					width: parent.width
					horizontalAlignment: Text.AlignHCenter
					wrapMode: Text.Wrap
					textFormat: Text.PlainText
					text: card.shown?.kind === "device"
						? `${card.shown?.app ?? "An app"} showed a code to link to your ${card.shown?.name ?? ""} account, ${card.shown?.who ?? ""}.`
						: `${card.shown?.app ?? "An app"} wants to sign you in as ${card.shown?.who ?? ""}.`
					color: Theme.text
					font.pixelSize: 13
				}
				// Where it really goes, so a look-alike shows itself
				Text {
					width: parent.width
					horizontalAlignment: Text.AlignHCenter
					elide: Text.ElideMiddle
					textFormat: Text.PlainText
					text: "On " + (card.shown?.host ?? "")
					color: Theme.textDim
					font.pixelSize: 12
				}
				Text {
					width: parent.width
					visible: !root.byPassword
					horizontalAlignment: Text.AlignHCenter
					text: "Touch the fingerprint reader to allow it"
					color: Theme.textDim
					font.pixelSize: 13
				}
				Text {
					width: parent.width
					visible: root.note !== ""
					horizontalAlignment: Text.AlignHCenter
					wrapMode: Text.Wrap
					textFormat: Text.PlainText
					text: root.note
					color: Theme.danger
					font.pixelSize: 13
				}
				Rectangle {
					visible: root.byPassword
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
						enabled: !pass.active
						onAccepted: root.send()
						Keys.forwardTo: [card]
						Text {
							visible: !secret.text
							anchors.verticalCenter: parent.verticalCenter
							text: "Your password"
							color: Theme.textDim
							font.pixelSize: 14
						}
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
						width: Math.max(120, caption.implicitWidth + 32)
						height: 38
						radius: 19
						color: Qt.alpha(Theme.text, (strong ? 0.2 : 0.08) + (tap.containsMouse ? 0.08 : 0))
						Text { id: caption; anchors.centerIn: parent; color: Theme.text; font.pixelSize: 14 }
						MouseArea { id: tap; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: choice.clicked() }
					}
					Choice { text: "Don't allow"; onClicked: root.deny() }
					Choice { text: "Use my password"; visible: !root.byPassword; onClicked: root.usePassword() }
					Choice { text: "Allow"; strong: true; visible: root.byPassword; onClicked: root.send() }
				}
			}
		}
	}
}
