//@ pragma AppId awl-config
//@ pragma ShellId awl-config
//@ pragma IconTheme breeze-dark
import Quickshell
import Quickshell.Io
import QtQuick

// Awl's settings, run as their own app: qs -p ~/.config/quickshell/awl/Config.qml
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		title: "Config"
		color: "transparent"
		implicitWidth: 1000
		implicitHeight: 640
		onClosed: Qt.quit()
		ConfigView { id: view; onDone: Qt.quit() }
	}
	// The start menu's search, with Config already open: qs -p …/Config.qml ipc call config go Lock
	IpcHandler {
		target: "config"
		function go(tab: string): void { view.showTab(tab); }
	}
}
