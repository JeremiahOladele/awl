import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pam
import QtQuick

// "Open your wallet": after a login with your fingerprint, KDE Wallet (saved passwords, Wi-Fi keys, app
// logins) is still locked, since a finger gives it no password. Shortly after awl starts, this asks in
// awl's look instead of KDE's box popping up later: your password is checked with the system's login
// rules, then scripts/wallet.py opens the wallet with it, as the login screen does after a password
// login. What you type is passed on once and forgotten. "Not now" (or Escape) leaves it locked for this
// login; KDE's own box still asks when an app needs it. `qs ipc call wallet ask` shows it again.
PanelWindow {
	id: root
	property bool asking: false
	property bool busy: pass.active || opener.running
	property string note: ""
	property string typed: ""
	readonly property string skipFile: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-wallet-not-now"

	visible: asking || card.rise > 0
	color: "transparent"
	anchors { top: true; bottom: true; left: true; right: true }
	exclusionMode: ExclusionMode.Ignore
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "awl-power" // blurred like the power cards
	WlrLayershell.keyboardFocus: asking ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

	function ask(): void {
		note = "";
		secret.clear();
		asking = true;
		focusSoon.restart();
	}
	Timer { id: focusSoon; interval: 50; onTriggered: secret.forceActiveFocus() }
	function notNow(): void {
		if (busy) return;
		asking = false;
		secret.clear();
		skip.setText("1"); // not again until the next login
	}
	function send(): void {
		if (!secret.text || busy) return;
		typed = secret.text;
		secret.clear();
		note = "";
		pass.start();
	}

	// Shortly after the shell starts (a login, or a reload): is the wallet locked, and not put off?
	Timer {
		running: true
		interval: 4000
		onTriggered: if (!skip.loaded) look.running = true
	}
	FileView {
		id: skip
		path: root.skipFile
		printErrors: false
		property bool loaded: false
		onLoaded: loaded = true
	}
	Process {
		id: look
		command: ["python3", Quickshell.shellPath("scripts/wallet.py"), "status"]
		stdout: StdioCollector {
			onStreamFinished: {
				try {
					if (JSON.parse(text).locked === true) root.ask();
				} catch (e) {}
			}
		}
	}
	IpcHandler {
		target: "wallet"
		function ask(): void { root.ask(); }
		function state(): string { return JSON.stringify({ asking: root.asking, busy: root.busy, note: root.note }); }
	}

	PamContext {
		id: pass
		config: "login" // the system's own login rules (see Lock.qml for why not a file in awl's pam folder)
		onPamMessage: {
			if (responseRequired) respond(root.typed);
		}
		onCompleted: result => {
			if (result === PamResult.Success) {
				opener.running = true; // the password (kept only until now) goes to it once it has started
			} else {
				root.typed = "";
				root.note = "That isn't your password. Try again.";
				focusSoon.restart();
			}
		}
	}
	Process {
		id: opener
		command: ["python3", Quickshell.shellPath("scripts/wallet.py"), "open"]
		stdinEnabled: true
		onStarted: {
			write(root.typed + "\n");
			root.typed = "";
		}
		stdout: StdioCollector {
			onStreamFinished: {
				root.typed = "";
				let got = {};
				try { got = JSON.parse(text); } catch (e) {}
				if (got.ok) {
					root.asking = false;
					return;
				}
				root.note = got.error || "The wallet didn't open.";
				focusSoon.restart();
			}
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
			anchors.horizontalCenter: parent.horizontalCenter
			y: (parent.height - height) / 2 + (1 - rise) * 80
			opacity: rise
			width: Math.min(400, parent.width - 40)
			height: body.height + 48
			radius: 28
			color: Qt.alpha(Theme.base, 0.97)
			border { width: 1; color: Qt.alpha(Theme.text, 0.2) }
			Keys.onPressed: e => { if (e.key === Qt.Key_Escape) root.notNow(); }
			Column {
				id: body
				anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 24 }
				spacing: 14
				Rectangle {
					anchors.horizontalCenter: parent.horizontalCenter
					width: 72; height: 72; radius: 36
					color: Qt.alpha(Theme.text, 0.12)
					border { width: 1; color: Qt.alpha(Theme.text, 0.3) }
					Icon {
						anchors.centerIn: parent
						name: "key"
						size: 32
						SequentialAnimation on opacity {
							running: root.busy
							loops: Animation.Infinite
							alwaysRunToEnd: true
							NumberAnimation { to: 0.35; duration: Theme.ms(700); easing.type: Easing.InOutSine }
							NumberAnimation { to: 1; duration: Theme.ms(700); easing.type: Easing.InOutSine }
						}
					}
				}
				Text {
					width: parent.width
					horizontalAlignment: Text.AlignHCenter
					text: "Open your wallet"
					color: Theme.text
					font { pixelSize: 18; weight: Font.DemiBold }
				}
				Text {
					width: parent.width
					horizontalAlignment: Text.AlignHCenter
					wrapMode: Text.Wrap
					text: "You signed in with your fingerprint, so your saved passwords, Wi-Fi keys and app logins are still locked. Type your password to open them."
					color: Theme.textDim
					font.pixelSize: 13
					lineHeight: 1.15
				}
				Text {
					width: parent.width
					visible: root.note !== "" || root.busy
					horizontalAlignment: Text.AlignHCenter
					wrapMode: Text.Wrap
					textFormat: Text.PlainText
					text: root.busy ? (opener.running ? "Opening your wallet…" : "Checking…") : root.note
					color: root.busy ? Theme.textDim : Theme.danger
					font.pixelSize: 13
				}
				Rectangle {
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
						enabled: !root.busy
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
					PillButton { text: "Not now"; height: 38; width: 130; onClicked: root.notNow() }
					PillButton { text: "Open"; strong: true; height: 38; width: 130; onClicked: root.send() }
				}
			}
		}
	}
}
