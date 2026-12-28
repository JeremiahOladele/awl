//@ pragma AppId awl-tasks
//@ pragma ShellId awl-tasks
//@ pragma IconTheme breeze-dark
import Quickshell
import QtQuick

// Task Manager, run as its own app: qs -p ~/.config/quickshell/awl/TaskManager.qml (Ctrl+Shift+Esc)
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		title: "Task Manager"
		color: "transparent"
		implicitWidth: 1000
		implicitHeight: 660
		onClosed: Qt.quit()
		TaskManagerView { onDone: Qt.quit() }
	}
}
