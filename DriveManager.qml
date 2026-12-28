//@ pragma AppId awl-drives
//@ pragma ShellId awl-drives
//@ pragma IconTheme breeze-dark
import Quickshell
import QtQuick

// Drive Manager, run as its own app: qs -p ~/.config/quickshell/awl/DriveManager.qml
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		title: "Drive Manager"
		color: "transparent"
		implicitWidth: 960
		implicitHeight: 680
		onClosed: Qt.quit()
		DriveManagerView { onDone: Qt.quit() }
	}
}
