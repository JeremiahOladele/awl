//@ pragma AppId awl-store
//@ pragma ShellId awl-store
//@ pragma IconTheme breeze-dark
import Quickshell
import QtQuick

// Awl's installer, run as its own app: qs -p ~/.config/quickshell/awl/Store.qml
// Closing it does not stop an install that is running.
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		title: "Installer"
		color: "transparent"
		implicitWidth: 1000
		implicitHeight: 640
		onClosed: Qt.quit()
		StoreView { onDone: Qt.quit() }
	}
}
