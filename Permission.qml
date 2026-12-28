import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Polkit
import QtQuick

// Asks for your password when an app needs to change the system, in awl's own card. Any app can
// trigger it, the installer among them. What is typed goes only to the system's own check.
PanelWindow {
	id: root
	readonly property var flow: agent.flow
	readonly property bool asking: agent.isActive && flow !== null

	PolkitAgent { id: agent }

	visible: asking || card.rise > 0
	color: "transparent"
	anchors { top: true; bottom: true; left: true; right: true }
	exclusionMode: ExclusionMode.Ignore
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "awl-power" // blurred like the power cards
	WlrLayershell.keyboardFocus: asking ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

	Scaled {
		VerifyCard {
			id: card
			anchors.fill: parent
			open: root.asking
			finger: root.asking && !root.flow.isResponseRequired && /finger/i.test(root.flow.supplementaryMessage)
			prompt: root.flow?.message ?? ""
			note: root.flow?.failed ? "That didn't work, try again." : ""
			onAnswered: secret => { if (root.flow?.isResponseRequired) root.flow.submit(secret); }
			onCancelled: root.flow?.cancelAuthenticationRequest()
		}
	}
}
