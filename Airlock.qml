//@ pragma AppId awl-airlock
//@ pragma ShellId awl-airlock
//@ pragma IconTheme breeze-dark
import Quickshell
import QtQuick

// Airlock: opens a link you don't trust in a mini OS that is thrown away afterwards, and shows what
// came of it. Started by scripts/airlock.py (one at a time), which also does the work.
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		title: "Airlock"
		color: "transparent"
		implicitWidth: 1120
		implicitHeight: 760
		onClosed: Qt.quit()
		AirlockView { onDone: Qt.quit() } // fills the window itself, at awl's size (Scaled.qml)
	}
}
