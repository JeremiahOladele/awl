//@ pragma AppId awl-settings
//@ pragma ShellId awl-settings
//@ pragma IconTheme breeze-dark
import Quickshell
import Quickshell.Io
import QtQuick

// The computer's settings, run as their own app: qs -p ~/.config/quickshell/awl/SettingsApp.qml
// (awl's own look and feel is in Config.qml). AWL_PAGE=wifi|hotspot|bluetooth|display|sound|printers|power|keyboard|time|storage|apps|about
// opens on one.
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		title: "Settings"
		color: "transparent"
		implicitWidth: 1000
		implicitHeight: 640
		onClosed: Qt.quit()
		SettingsView { id: view; onDone: Qt.quit() }
	}
	// The start menu's search, with Settings already open: qs -p …/SettingsApp.qml ipc call settings go apps "Web browser"
	IpcHandler {
		target: "settings"
		function go(page: string, card: string): void { view.show(page, card); }
	}
}
