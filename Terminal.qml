//@ pragma AppId awl-terminal
//@ pragma ShellId awl-terminal
//@ pragma IconTheme breeze-dark
import Quickshell
import QtQuick

// Awl's terminal, run as its own app: qs -p ~/.config/quickshell/awl/Terminal.qml
// Hyprland (see hyprland.lua) makes it fill the space inside the border.
ShellRoot {
	// Editing awl's files must not close terminals that are in use.
	Component.onCompleted: Quickshell.watchFiles = false

	FloatingWindow {
		id: window
		title: "Terminal"
		color: "transparent"
		implicitWidth: 1000
		implicitHeight: 640
		onClosed: Qt.quit()

		TerminalView {
			onDone: Qt.quit()
		}
	}
}
