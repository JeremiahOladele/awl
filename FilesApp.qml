//@ pragma AppId awl-files
//@ pragma ShellId awl-files
//@ pragma IconTheme breeze-dark
import Quickshell
import QtQuick

// Files Plus, awl's file manager, run as its own app: qs -p ~/.config/quickshell/awl/FilesApp.qml
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		title: "Files Plus"
		color: "transparent"
		implicitWidth: 1240
		implicitHeight: 780
		onClosed: Qt.quit()
		FilesView { onDone: Qt.quit() }
	}
}
