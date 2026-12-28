//@ pragma AppId awl-clipper
//@ pragma ShellId awl-clipper-app
//@ pragma IconTheme breeze-dark
import Quickshell
import QtQuick

// Clipper as an app: scripts/clipper.py app (the app search and the dock start it this way).
// Print still opens the quick bar in the border; this window does all the bar does, plus the
// camera: watch it live, take a photo, or record it with your voice. Only one runs at a time.
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		title: "Clipper"
		color: "transparent"
		implicitWidth: 1100
		implicitHeight: 740
		visible: !view.away // out of the way while the screen is being taken
		onClosed: Qt.quit()
		ClipperAppView { id: view; onDone: Qt.quit() } // fills the window itself, at awl's size (Scaled.qml)
	}
}
